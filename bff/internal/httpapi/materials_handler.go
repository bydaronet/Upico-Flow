package httpapi

import (
	"encoding/json"
	"net/http"
	"strings"

	"github.com/go-chi/chi/v5"

	"github.com/bydaronet/upico-flow/bff/internal/store"
)

// materialDTO is the camelCase material returned to the app.
type materialDTO struct {
	ID        string  `json:"id"`
	TicketID  string  `json:"ticketId"`
	SKU       string  `json:"sku"`
	Name      string  `json:"name"`
	Quantity  float64 `json:"quantity"`
	Unit      string  `json:"unit"`
	CreatedAt string  `json:"createdAt"`
}

type addMaterialRequest struct {
	SKU      string   `json:"sku"`
	Name     string   `json:"name"`
	Quantity *float64 `json:"quantity"`
	Unit     string   `json:"unit"`
}

// handleAddMaterial records an insumo used on a visit. Lives in the BFF (v4 has
// no concept of it), linked to the ticket by id. Idempotency-Key safe.
func (s *Server) handleAddMaterial(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := userIDFromCtx(ctx)
	tenant := tenantFromCtx(ctx)
	ticketID := chi.URLParam(r, "id")
	if ticketID == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "missing ticket id")
		return
	}

	var req addMaterialRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "malformed JSON body")
		return
	}
	req.Name = strings.TrimSpace(req.Name)
	if req.Name == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "material name is required")
		return
	}
	qty := 1.0
	if req.Quantity != nil {
		qty = *req.Quantity
	}
	if qty <= 0 {
		writeError(w, http.StatusBadRequest, "invalid_request", "quantity must be > 0")
		return
	}

	key := r.Header.Get(idempotencyHeader)
	if s.replayMutation(w, r, userID, key) {
		return
	}

	created, err := s.deps.Store.Materials.Create(ctx, &store.Material{
		TenantID: tenant,
		UserID:   userID,
		TicketID: ticketID,
		SKU:      strings.TrimSpace(req.SKU),
		Name:     req.Name,
		Quantity: qty,
		Unit:     strings.TrimSpace(req.Unit),
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not record material")
		return
	}

	s.finishMutation(w, r, userID, key, http.StatusCreated, materialToDTO(created))
}

// handleListMaterials returns the materials recorded for a ticket.
func (s *Server) handleListMaterials(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	tenant := tenantFromCtx(ctx)
	ticketID := chi.URLParam(r, "id")

	materials, err := s.deps.Store.Materials.ListByTicket(ctx, tenant, ticketID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not list materials")
		return
	}
	items := make([]materialDTO, 0, len(materials))
	for i := range materials {
		items = append(items, materialToDTO(&materials[i]))
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

func materialToDTO(m *store.Material) materialDTO {
	return materialDTO{
		ID:        m.ID,
		TicketID:  m.TicketID,
		SKU:       m.SKU,
		Name:      m.Name,
		Quantity:  m.Quantity,
		Unit:      m.Unit,
		CreatedAt: m.CreatedAt.Format("2006-01-02T15:04:05Z07:00"),
	}
}
