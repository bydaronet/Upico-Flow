package httpapi

import (
	"context"
	"encoding/json"

	"github.com/bydaronet/upico-flow/bff/internal/store"
)

// enqueueCommentIngest records a comment as field communication to be pushed to
// the v5 Company Brain by the background worker. Best-effort: any failure is
// swallowed so it can never affect the comment the technician just posted.
//
// The stored payload is exactly v5's ingest body
// (docs/UPICO_V4_V5_CONTRATO_REAL.md §9.2): conv_id groups the OT thread,
// source_msg_id is the dedup key (the v4 comment id), raw is the text. We need a
// stable source_msg_id, so we skip ingestion if v4 didn't return the comment id.
func (s *Server) enqueueCommentIngest(ctx context.Context, userID, ticketID, body string, isInternal bool, commentID string) {
	if s.deps.Store == nil || s.deps.Store.Ingest == nil || commentID == "" {
		return
	}
	tenant := tenantFromCtx(ctx)
	payload, err := json.Marshal(map[string]any{
		"tenant":        tenant, // ignored by v5 (it uses X-Tenant-ID); sent for clarity
		"source":        "soporte-campo",
		"lobe":          "terreno", // field technicians → "terreno" lobe
		"conv_id":       "ticket-" + ticketID,
		"source_msg_id": commentID, // v4 comment id → idempotency key
		"raw":           body,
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
