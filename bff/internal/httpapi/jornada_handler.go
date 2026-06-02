package httpapi

import (
	"encoding/json"
	"errors"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/bydaronet/upico-flow/bff/internal/store"
)

// jornadaDTO is the camelCase shift returned to the app.
type jornadaDTO struct {
	ID        string `json:"id"`
	StartedAt string `json:"startedAt"`
	EndedAt   string `json:"endedAt"`
	Consent   bool   `json:"consent"`
	Status    string `json:"status"` // open | closed
}

func jornadaToDTO(j *store.Jornada) jornadaDTO {
	d := jornadaDTO{
		ID:        j.ID,
		StartedAt: j.StartedAt.Format(time.RFC3339),
		Consent:   j.Consent,
		Status:    "open",
	}
	if j.EndedAt != nil {
		d.EndedAt = j.EndedAt.Format(time.RFC3339)
		d.Status = "closed"
	}
	return d
}

type openJornadaRequest struct {
	Consent bool `json:"consent"`
}

// handleOpenJornada starts a shift. Consent is mandatory (geo only runs with an
// open jornada AND explicit consent). Idempotent: re-opening returns the
// already-open shift.
func (s *Server) handleOpenJornada(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := userIDFromCtx(ctx)
	tenant := tenantFromCtx(ctx)

	var req openJornadaRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "malformed JSON body")
		return
	}
	if !req.Consent {
		writeError(w, http.StatusBadRequest, "consent_required", "se requiere consentimiento para abrir jornada")
		return
	}

	key := r.Header.Get(idempotencyHeader)
	if s.replayMutation(w, r, userID, key) {
		return
	}

	j, err := s.deps.Store.Jornadas.Open(ctx, tenant, userID, req.Consent)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not open jornada")
		return
	}
	s.finishMutation(w, r, userID, key, http.StatusCreated, jornadaToDTO(j))
}

// handleCurrentJornada returns the user's open shift (or null).
func (s *Server) handleCurrentJornada(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := userIDFromCtx(ctx)

	j, err := s.deps.Store.Jornadas.GetCurrent(ctx, userID)
	if errors.Is(err, store.ErrNotFound) {
		writeJSON(w, http.StatusOK, map[string]any{"jornada": nil})
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not load jornada")
		return
	}
	dto := jornadaToDTO(j)
	writeJSON(w, http.StatusOK, map[string]any{"jornada": dto})
}

// handleCloseJornada ends a shift the user owns.
func (s *Server) handleCloseJornada(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := userIDFromCtx(ctx)
	id := chi.URLParam(r, "id")

	key := r.Header.Get(idempotencyHeader)
	if s.replayMutation(w, r, userID, key) {
		return
	}

	j, err := s.deps.Store.Jornadas.Close(ctx, userID, id)
	if errors.Is(err, store.ErrNotFound) {
		// Already closed or not owned: treat as not found.
		writeError(w, http.StatusNotFound, "not_found", "jornada abierta no encontrada")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not close jornada")
		return
	}
	s.finishMutation(w, r, userID, key, http.StatusOK, jornadaToDTO(j))
}

type geoPingDTO struct {
	Lat        float64  `json:"lat"`
	Lng        float64  `json:"lng"`
	Accuracy   *float64 `json:"accuracy"`
	CapturedAt string   `json:"capturedAt"`
}

type locationsRequest struct {
	Pings []geoPingDTO `json:"pings"`
}

// handlePostLocations stores geo pings for a jornada. ENFORCES CLAUDE.md rule 6:
// pings are accepted ONLY for an OPEN jornada owned by the caller. A closed or
// foreign jornada is rejected — the BFF never records location outside a shift.
func (s *Server) handlePostLocations(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := userIDFromCtx(ctx)
	tenant := tenantFromCtx(ctx)
	id := chi.URLParam(r, "id")

	var req locationsRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "malformed JSON body")
		return
	}
	if len(req.Pings) == 0 {
		writeError(w, http.StatusBadRequest, "invalid_request", "no pings provided")
		return
	}

	key := r.Header.Get(idempotencyHeader)
	if s.replayMutation(w, r, userID, key) {
		return
	}

	// The jornada must exist, belong to the user, and be OPEN.
	j, err := s.deps.Store.Jornadas.GetByID(ctx, tenant, id)
	if errors.Is(err, store.ErrNotFound) || (err == nil && j.UserID != userID) {
		writeError(w, http.StatusNotFound, "not_found", "jornada no encontrada")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not load jornada")
		return
	}
	if !j.Open() {
		writeError(w, http.StatusConflict, "jornada_closed", "la jornada está cerrada; no se aceptan ubicaciones")
		return
	}

	pings := make([]store.GeoPing, 0, len(req.Pings))
	for _, p := range req.Pings {
		captured, perr := time.Parse(time.RFC3339, p.CapturedAt)
		if perr != nil {
			captured = time.Now()
		}
		pings = append(pings, store.GeoPing{
			Lat:        p.Lat,
			Lng:        p.Lng,
			Accuracy:   p.Accuracy,
			CapturedAt: captured,
		})
	}

	n, err := s.deps.Store.Geo.InsertBatch(ctx, id, tenant, userID, pings)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not store locations")
		return
	}
	s.finishMutation(w, r, userID, key, http.StatusCreated, map[string]any{"accepted": n})
}
