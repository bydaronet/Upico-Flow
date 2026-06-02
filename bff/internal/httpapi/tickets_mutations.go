package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"github.com/go-chi/chi/v5"

	"github.com/bydaronet/upico-flow/bff/internal/upico"
)

// Allowed enum values for OT mutations (per docs/UPICO_V4.md). We validate
// before touching v4 so a typo never corrupts a production ticket.
var (
	validStatus = map[string]bool{
		"abierto": true, "en_progreso": true, "esperando": true,
		"resuelto": true, "cerrado": true,
	}
	validCategory = map[string]bool{
		"instalacion": true, "averia": true, "corte": true, "reconexion": true,
		"mantenimiento": true, "reclamo": true, "consulta": true, "general": true,
	}
	validPriority = map[string]bool{
		"baja": true, "media": true, "alta": true, "urgente": true,
	}
)

// v4Comment is the snake_case shape v4 uses for a ticket comment
// (docs/UPICO_V4_V5_CONTRATO_REAL.md §5.1): the text field is `content` and the
// author is `user_id`/`user_name` (NOT body/author_*).
type v4Comment struct {
	ID         string `json:"id"`
	TicketID   string `json:"ticket_id"`
	UserID     string `json:"user_id"`
	UserName   string `json:"user_name"`
	Content    string `json:"content"`
	IsInternal bool   `json:"is_internal"`
	CreatedAt  string `json:"created_at"`
}

// commentDTO is the camelCase comment returned to the app. Kept stable (body /
// authorName) so the app↔BFF contract doesn't change — the BFF maps v4's
// content/user_* onto it.
type commentDTO struct {
	ID         string `json:"id"`
	Body       string `json:"body"`
	IsInternal bool   `json:"isInternal"`
	AuthorID   string `json:"authorId"`
	AuthorName string `json:"authorName"`
	CreatedAt  string `json:"createdAt"`
}

// v4CommentToDTO maps v4's comment shape to the app-facing DTO.
func v4CommentToDTO(vc *v4Comment) commentDTO {
	return commentDTO{
		ID:         vc.ID,
		Body:       vc.Content,
		IsInternal: vc.IsInternal,
		AuthorID:   vc.UserID,
		AuthorName: vc.UserName,
		CreatedAt:  vc.CreatedAt,
	}
}

// ticketDetailDTO is the full single-OT shape returned to the app. It is the
// list DTO plus the fields only the detail screen needs (description, service,
// resolvedAt, and the comment thread).
type ticketDetailDTO struct {
	ID            string       `json:"id"`
	Title         string       `json:"title"`
	Description   string       `json:"description"`
	Status        string       `json:"status"`
	Category      string       `json:"category"`
	Priority      string       `json:"priority"`
	CustomerID    string       `json:"customerId"`
	CustomerName  string       `json:"customerName"`
	ServiceID     string       `json:"serviceId"`
	ScheduledDate string       `json:"scheduledDate"`
	ResolvedAt    string       `json:"resolvedAt"`
	AssignedTo    string       `json:"assignedTo"`
	CreatedAt     string       `json:"createdAt"`
	Comments      []commentDTO `json:"comments"`
}

// handleGetTicket proxies GET /api/v1/tickets/{id} and maps it to the detail DTO.
func (s *Server) handleGetTicket(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := userIDFromCtx(ctx)
	id := chi.URLParam(r, "id")
	if id == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "missing ticket id")
		return
	}

	obj, status, err := s.fetchTicketObject(ctx, userID, id)
	if err != nil {
		writeUpstreamError(w, err)
		return
	}
	if status == http.StatusNotFound {
		writeError(w, http.StatusNotFound, "not_found", "ticket not found")
		return
	}
	if status < 200 || status >= 300 {
		writeError(w, http.StatusBadGateway, "upstream_unavailable", "UPICO v4 returned an error")
		return
	}

	writeJSON(w, http.StatusOK, ticketDetailFromObject(obj))
}

// patchTicketRequest is the app-facing partial update. Every field is optional;
// only the ones present are applied. This is a PARTIAL request from the app even
// though the v4 PATCH it drives is a full overwrite (handled below).
type patchTicketRequest struct {
	Status        *string `json:"status"`
	Priority      *string `json:"priority"`
	Category      *string `json:"category"`
	Title         *string `json:"title"`
	Description   *string `json:"description"`
	AssignedTo    *string `json:"assignedTo"`
	ScheduledDate *string `json:"scheduledDate"`
}

// handlePatchTicket changes fields on a ticket with a PARTIAL update.
//
// v4's PATCH /tickets/{id} is a real partial update (COALESCE): only the fields
// present in the body are touched, the rest are left untouched
// (docs/UPICO_V4_FLOW_CAMBIOS.md §4.2). So we just translate the app's camelCase
// partial request to v4's snake_case body and forward it — no read-modify-write.
// v4 validates enums and returns 400 on bad values; we also validate up front.
func (s *Server) handlePatchTicket(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := userIDFromCtx(ctx)
	id := chi.URLParam(r, "id")
	if id == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "missing ticket id")
		return
	}

	var req patchTicketRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "malformed JSON body")
		return
	}
	if err := validatePatch(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", err.Error())
		return
	}

	key := r.Header.Get(idempotencyHeader)
	if s.replayMutation(w, r, userID, key) {
		return
	}

	// Translate the partial change to v4's snake_case body (only present fields).
	body, _ := json.Marshal(patchBody(&req))
	resp, err := s.deps.Upico.Do(ctx, userID, http.MethodPatch, "/api/v1/tickets/"+id, "", body)
	if err != nil {
		writeUpstreamError(w, err)
		return
	}
	patched, err := resp.Bytes()
	if err != nil {
		writeError(w, http.StatusBadGateway, "upstream_unavailable", "could not read UPICO v4 response")
		return
	}
	if resp.StatusCode == http.StatusNotFound {
		writeError(w, http.StatusNotFound, "not_found", "ticket not found")
		return
	}
	if resp.StatusCode == http.StatusBadRequest {
		writeError(w, http.StatusBadRequest, "invalid_request", "UPICO v4 rejected the update")
		return
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		writeError(w, http.StatusBadGateway, "upstream_unavailable", "UPICO v4 rejected the update")
		return
	}

	// v4 echoes the updated ticket (plain, snake_case). Map it back to the DTO.
	updated, _ := extractTicketObject(patched)
	s.finishMutation(w, r, userID, key, http.StatusOK, ticketDetailFromObject(updated))
}

// addCommentRequest is the app-facing comment body.
type addCommentRequest struct {
	Body       string `json:"body"`
	IsInternal bool   `json:"isInternal"`
}

// handleAddComment proxies POST /api/v1/tickets/{id}/comments. Comments are the
// technician's field notes; is_internal separates internal notes from
// customer-visible ones. Idempotent on the Idempotency-Key header so the offline
// outbox never double-posts.
func (s *Server) handleAddComment(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := userIDFromCtx(ctx)
	id := chi.URLParam(r, "id")
	if id == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "missing ticket id")
		return
	}

	var req addCommentRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "malformed JSON body")
		return
	}
	req.Body = strings.TrimSpace(req.Body)
	if req.Body == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "comment body is required")
		return
	}

	key := r.Header.Get(idempotencyHeader)
	if s.replayMutation(w, r, userID, key) {
		return
	}

	// v4 expects {content, is_internal} (snake_case). The app's `body` maps to v4's `content`.
	v4Body, _ := json.Marshal(map[string]any{
		"content":     req.Body,
		"is_internal": req.IsInternal,
	})
	resp, err := s.deps.Upico.Do(ctx, userID, http.MethodPost, "/api/v1/tickets/"+id+"/comments", "", v4Body)
	if err != nil {
		writeUpstreamError(w, err)
		return
	}
	raw, err := resp.Bytes()
	if err != nil {
		writeError(w, http.StatusBadGateway, "upstream_unavailable", "could not read UPICO v4 response")
		return
	}
	if resp.StatusCode == http.StatusNotFound {
		writeError(w, http.StatusNotFound, "not_found", "ticket not found")
		return
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		writeError(w, http.StatusBadGateway, "upstream_unavailable", "UPICO v4 rejected the comment")
		return
	}

	var vc v4Comment
	if obj, perr := extractObject(raw); perr == nil {
		remapComment(obj, &vc)
	}

	// Sprint 4: queue this field communication for ingestion into v5. Best-effort
	// — a failure here must never fail the comment the technician just posted.
	s.enqueueCommentIngest(ctx, userID, id, req.Body, req.IsInternal, vc.ID)

	s.finishMutation(w, r, userID, key, http.StatusCreated, v4CommentToDTO(&vc))
}

// fetchTicketObject GETs a single ticket and returns its object as a generic
// map (preserving every column so read-modify-write loses nothing), plus the
// upstream HTTP status.
func (s *Server) fetchTicketObject(ctx context.Context, userID, id string) (map[string]any, int, error) {
	resp, err := s.deps.Upico.Do(ctx, userID, http.MethodGet, "/api/v1/tickets/"+id, "", nil)
	if err != nil {
		return nil, 0, err
	}
	raw, err := resp.Bytes()
	if err != nil {
		return nil, 0, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, resp.StatusCode, nil
	}
	obj, err := extractTicketObject(raw)
	if err != nil {
		return nil, resp.StatusCode, err
	}
	return obj, resp.StatusCode, nil
}

// extractTicketObject pulls the ticket object out of a v4 single-ticket
// response, accepting either {"data": {...}} or a bare {...}.
func extractTicketObject(raw []byte) (map[string]any, error) {
	return extractObject(raw)
}

// extractObject decodes a JSON object that may be wrapped under "data".
func extractObject(raw []byte) (map[string]any, error) {
	var top map[string]any
	if err := json.Unmarshal(raw, &top); err != nil {
		return nil, err
	}
	if data, ok := top["data"]; ok {
		if m, ok := data.(map[string]any); ok {
			return m, nil
		}
	}
	return top, nil
}

// validatePatch rejects empty updates and out-of-enum values before we hit v4.
func validatePatch(req *patchTicketRequest) error {
	if req.Status == nil && req.Priority == nil && req.Category == nil &&
		req.Title == nil && req.Description == nil && req.AssignedTo == nil &&
		req.ScheduledDate == nil {
		return errors.New("no fields to update")
	}
	if req.Status != nil && !validStatus[*req.Status] {
		return errors.New("invalid status")
	}
	if req.Priority != nil && !validPriority[*req.Priority] {
		return errors.New("invalid priority")
	}
	if req.Category != nil && !validCategory[*req.Category] {
		return errors.New("invalid category")
	}
	return nil
}

// patchBody builds v4's snake_case PARTIAL update body: only the fields the app
// actually sent are included, so v4's COALESCE leaves everything else untouched.
func patchBody(req *patchTicketRequest) map[string]any {
	body := map[string]any{}
	if req.Status != nil {
		body["status"] = *req.Status
	}
	if req.Priority != nil {
		body["priority"] = *req.Priority
	}
	if req.Category != nil {
		body["category"] = *req.Category
	}
	if req.Title != nil {
		body["title"] = *req.Title
	}
	if req.Description != nil {
		body["description"] = *req.Description
	}
	if req.AssignedTo != nil {
		body["assigned_to"] = *req.AssignedTo
	}
	if req.ScheduledDate != nil {
		body["scheduled_date"] = *req.ScheduledDate
	}
	return body
}

// ticketDetailFromObject maps a v4 ticket object (snake_case map) to the detail
// DTO, including any embedded comments array.
func ticketDetailFromObject(obj map[string]any) ticketDetailDTO {
	d := ticketDetailDTO{
		ID:            str(obj, "id"),
		Title:         str(obj, "title"),
		Description:   str(obj, "description"),
		Status:        str(obj, "status"),
		Category:      str(obj, "category"),
		Priority:      str(obj, "priority"),
		CustomerID:    str(obj, "customer_id"),
		CustomerName:  str(obj, "customer_name"),
		ServiceID:     str(obj, "service_id"),
		ScheduledDate: str(obj, "scheduled_date"),
		ResolvedAt:    str(obj, "resolved_at"),
		AssignedTo:    str(obj, "assigned_to"),
		CreatedAt:     str(obj, "created_at"),
		Comments:      []commentDTO{},
	}
	if rawComments, ok := obj["comments"].([]any); ok {
		for _, rc := range rawComments {
			if cm, ok := rc.(map[string]any); ok {
				var vc v4Comment
				remapComment(cm, &vc)
				d.Comments = append(d.Comments, v4CommentToDTO(&vc))
			}
		}
	}
	return d
}

// remapComment copies v4's snake_case comment fields out of a generic map.
func remapComment(m map[string]any, vc *v4Comment) {
	vc.ID = str(m, "id")
	vc.TicketID = str(m, "ticket_id")
	vc.UserID = str(m, "user_id")
	vc.UserName = str(m, "user_name")
	vc.Content = str(m, "content")
	vc.CreatedAt = str(m, "created_at")
	if b, ok := m["is_internal"].(bool); ok {
		vc.IsInternal = b
	}
}

// str safely reads a string field from a generic map (missing/non-string -> "").
func str(m map[string]any, key string) string {
	if v, ok := m[key].(string); ok {
		return v
	}
	return ""
}

// writeUpstreamError maps a v4 client error to the app-facing error envelope.
func writeUpstreamError(w http.ResponseWriter, err error) {
	if errors.Is(err, upico.ErrUnauthorized) {
		writeError(w, http.StatusUnauthorized, "unauthorized", "could not authenticate with UPICO v4")
		return
	}
	writeError(w, http.StatusBadGateway, "upstream_unavailable", "UPICO v4 is unreachable")
}
