package store

import (
	"context"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Photo mirrors a row in ticket_photos: field evidence linked to a v4 ticket id.
type Photo struct {
	ID          string
	TenantID    string
	UserID      string
	TicketID    string
	StorageKey  string
	ContentType string
	SizeBytes   int64
	Kind        string
	Caption     string
	CreatedAt   time.Time
}

// PhotoRepo provides access to the ticket_photos table.
type PhotoRepo struct {
	pool *pgxpool.Pool
}

// Create inserts a photo row and returns its generated id + created_at.
func (r *PhotoRepo) Create(ctx context.Context, p *Photo) (*Photo, error) {
	const q = `
INSERT INTO ticket_photos (tenant_id, user_id, ticket_id, storage_key, content_type, size_bytes, kind, caption)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
RETURNING id, created_at`
	row := r.pool.QueryRow(ctx, q, p.TenantID, p.UserID, p.TicketID, p.StorageKey,
		p.ContentType, p.SizeBytes, p.Kind, nullStr(p.Caption))
	if err := row.Scan(&p.ID, &p.CreatedAt); err != nil {
		return nil, fmt.Errorf("store: create photo: %w", err)
	}
	return p, nil
}

// SetStored records the blob storage key + size after the bytes are written.
func (r *PhotoRepo) SetStored(ctx context.Context, id, storageKey string, size int64) error {
	const q = `UPDATE ticket_photos SET storage_key = $1, size_bytes = $2 WHERE id = $3`
	if _, err := r.pool.Exec(ctx, q, storageKey, size, id); err != nil {
		return fmt.Errorf("store: set photo stored: %w", err)
	}
	return nil
}

// ListByTicket returns a tenant's photos for a ticket, newest first.
func (r *PhotoRepo) ListByTicket(ctx context.Context, tenantID, ticketID string) ([]Photo, error) {
	const q = `
SELECT id, tenant_id, user_id, ticket_id, storage_key, content_type, size_bytes, kind, COALESCE(caption,''), created_at
FROM ticket_photos
WHERE tenant_id = $1 AND ticket_id = $2
ORDER BY created_at DESC`
	rows, err := r.pool.Query(ctx, q, tenantID, ticketID)
	if err != nil {
		return nil, fmt.Errorf("store: list photos: %w", err)
	}
	defer rows.Close()
	var out []Photo
	for rows.Next() {
		var p Photo
		if err := rows.Scan(&p.ID, &p.TenantID, &p.UserID, &p.TicketID, &p.StorageKey,
			&p.ContentType, &p.SizeBytes, &p.Kind, &p.Caption, &p.CreatedAt); err != nil {
			return nil, fmt.Errorf("store: scan photo: %w", err)
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// Get loads one photo by id within a tenant (so a key can't be read cross-tenant).
func (r *PhotoRepo) Get(ctx context.Context, tenantID, id string) (*Photo, error) {
	const q = `
SELECT id, tenant_id, user_id, ticket_id, storage_key, content_type, size_bytes, kind, COALESCE(caption,''), created_at
FROM ticket_photos
WHERE tenant_id = $1 AND id = $2`
	var p Photo
	err := r.pool.QueryRow(ctx, q, tenantID, id).Scan(&p.ID, &p.TenantID, &p.UserID, &p.TicketID,
		&p.StorageKey, &p.ContentType, &p.SizeBytes, &p.Kind, &p.Caption, &p.CreatedAt)
	if err != nil {
		return nil, ErrNotFound
	}
	return &p, nil
}

func nullStr(s string) any {
	if s == "" {
		return nil
	}
	return s
}
