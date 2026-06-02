package httpapi

import (
	"context"
	"encoding/json"

	"github.com/bydaronet/upico-flow/bff/internal/store"
)

// enqueueCommentIngest records a comment as field communication to be pushed to
// the v5 Company Brain by the background worker. Best-effort: any failure is
// swallowed so it can never affect the comment the technician just posted.
func (s *Server) enqueueCommentIngest(ctx context.Context, userID, ticketID, body string, isInternal bool, commentID string) {
	if s.deps.Store == nil || s.deps.Store.Ingest == nil {
		return
	}
	tenant := tenantFromCtx(ctx)
	payload, err := json.Marshal(map[string]any{
		"source":     "comment",
		"tenantId":   tenant,
		"ticketId":   ticketID,
		"commentId":  commentID,
		"authorId":   userID,
		"body":       body,
		"isInternal": isInternal,
	})
	if err != nil {
		return
	}
	uid := userID
	_, _ = s.deps.Store.Ingest.Enqueue(ctx, &store.IngestEvent{
		TenantID: tenant,
		UserID:   &uid,
		Source:   "comment",
		TicketID: ticketID,
		Payload:  payload,
	})
}
