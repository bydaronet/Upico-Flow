package httpapi

import (
	"encoding/json"
	"errors"
	"net/http"

	"github.com/bydaronet/upico-flow/bff/internal/store"
)

// idempotencyHeader is the client-generated key that makes a mutation safe to
// retry. The app's offline outbox stamps one UUID per queued operation; the BFF
// replays the captured response on any retry of the same key.
const idempotencyHeader = "Idempotency-Key"

// replayMutation checks whether (userID, key) already completed. If so it writes
// the captured response and returns true — the caller must stop. With no key, or
// a never-seen key, it returns false and the caller proceeds normally.
//
// A store error here is deliberately non-fatal: idempotency is a best-effort
// safety net, and failing the whole request because the dedup lookup hiccuped
// would be worse than the small risk of a duplicate. We log nothing here (no
// logger in Deps yet) and fall through to process the request.
func (s *Server) replayMutation(w http.ResponseWriter, r *http.Request, userID, key string) bool {
	if key == "" || s.deps.Store == nil || s.deps.Store.Idempotency == nil {
		return false
	}
	rec, err := s.deps.Store.Idempotency.Get(r.Context(), userID, key)
	if errors.Is(err, store.ErrNotFound) || err != nil {
		return false
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Idempotent-Replayed", "true")
	w.WriteHeader(rec.StatusCode)
	_, _ = w.Write(rec.ResponseBody)
	return true
}

// finishMutation marshals payload, writes it with statusCode, and — when a key
// was supplied and the status is a success — records the outcome so a later
// retry replays it. Only 2xx outcomes are stored: a failed mutation should be
// retriable, not frozen into a cached error.
func (s *Server) finishMutation(w http.ResponseWriter, r *http.Request, userID, key string, statusCode int, payload any) {
	body, err := json.Marshal(payload)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not encode response")
		return
	}

	if key != "" && statusCode >= 200 && statusCode < 300 && s.deps.Store != nil && s.deps.Store.Idempotency != nil {
		// Best-effort: a failure to persist the key only risks a future duplicate,
		// it must not fail the (already successful) mutation.
		_ = s.deps.Store.Idempotency.Save(r.Context(), userID, key, &store.IdempotencyRecord{
			Method:       r.Method,
			Path:         r.URL.Path,
			StatusCode:   statusCode,
			ResponseBody: body,
		})
	}

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(statusCode)
	_, _ = w.Write(body)
}
