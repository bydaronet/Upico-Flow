package store

import (
	"context"
	"fmt"

	"github.com/jackc/pgx/v5/pgxpool"
)

// IngestEvent mirrors a row in ingest_events: a piece of field communication
// queued for the v5 Company Brain.
type IngestEvent struct {
	ID        string
	TenantID  string
	UserID    *string
	Source    string
	TicketID  string
	Payload   []byte // raw JSON
	Status    string
	Attempts  int
	LastError string
}

// IngestRepo provides access to the ingest_events table.
type IngestRepo struct {
	pool *pgxpool.Pool
}

// Enqueue records a new pending ingest event and returns its id.
func (r *IngestRepo) Enqueue(ctx context.Context, e *IngestEvent) (string, error) {
	const q = `
INSERT INTO ingest_events (tenant_id, user_id, source, ticket_id, payload)
VALUES ($1, $2, $3, $4, $5)
RETURNING id`
	var id string
	if err := r.pool.QueryRow(ctx, q, e.TenantID, e.UserID, e.Source, nullStr(e.TicketID), e.Payload).Scan(&id); err != nil {
		return "", fmt.Errorf("store: enqueue ingest event: %w", err)
	}
	return id, nil
}

// Pending returns the oldest pending events, up to limit.
func (r *IngestRepo) Pending(ctx context.Context, limit int) ([]IngestEvent, error) {
	const q = `
SELECT id, tenant_id, user_id, source, COALESCE(ticket_id,''), payload, status, attempts, COALESCE(last_error,'')
FROM ingest_events
WHERE status = 'pending'
ORDER BY created_at ASC
LIMIT $1`
	rows, err := r.pool.Query(ctx, q, limit)
	if err != nil {
		return nil, fmt.Errorf("store: list pending ingest: %w", err)
	}
	defer rows.Close()
	var out []IngestEvent
	for rows.Next() {
		var e IngestEvent
		if err := rows.Scan(&e.ID, &e.TenantID, &e.UserID, &e.Source, &e.TicketID,
			&e.Payload, &e.Status, &e.Attempts, &e.LastError); err != nil {
			return nil, fmt.Errorf("store: scan ingest: %w", err)
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

// MarkSent flags an event as delivered to v5.
func (r *IngestRepo) MarkSent(ctx context.Context, id string) error {
	const q = `UPDATE ingest_events SET status = 'sent', sent_at = now() WHERE id = $1`
	if _, err := r.pool.Exec(ctx, q, id); err != nil {
		return fmt.Errorf("store: mark ingest sent: %w", err)
	}
	return nil
}

// MarkFailed bumps the attempt counter and records the error, leaving the event
// pending for a later retry.
func (r *IngestRepo) MarkFailed(ctx context.Context, id string, attempts int, errMsg string) error {
	const q = `UPDATE ingest_events SET attempts = $1, last_error = $2 WHERE id = $3`
	if _, err := r.pool.Exec(ctx, q, attempts+1, errMsg, id); err != nil {
		return fmt.Errorf("store: mark ingest failed: %w", err)
	}
	return nil
}

// CountByStatus returns how many events are in a given status (tests/metrics).
func (r *IngestRepo) CountByStatus(ctx context.Context, status string) (int, error) {
	var n int
	if err := r.pool.QueryRow(ctx, `SELECT COUNT(*) FROM ingest_events WHERE status = $1`, status).Scan(&n); err != nil {
		return 0, fmt.Errorf("store: count ingest: %w", err)
	}
	return n, nil
}
