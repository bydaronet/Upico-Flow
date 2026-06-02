package store

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// V4Session mirrors a row in the v4_sessions table: the current upico_session
// cookie for a user.
type V4Session struct {
	UserID        string
	TenantID      string
	SessionCookie string
	ExpiresAt     *time.Time
	UpdatedAt     time.Time
}

// V4SessionRepo provides access to the v4_sessions table.
type V4SessionRepo struct {
	pool *pgxpool.Pool
}

// Upsert stores (or refreshes) the v4 session cookie for a user.
func (r *V4SessionRepo) Upsert(ctx context.Context, s *V4Session) error {
	const q = `
INSERT INTO v4_sessions (user_id, tenant_id, session_cookie, expires_at, updated_at)
VALUES ($1, $2, $3, $4, now())
ON CONFLICT (user_id) DO UPDATE SET
    tenant_id = EXCLUDED.tenant_id,
    session_cookie = EXCLUDED.session_cookie,
    expires_at = EXCLUDED.expires_at,
    updated_at = now()`
	if _, err := r.pool.Exec(ctx, q, s.UserID, s.TenantID, s.SessionCookie, s.ExpiresAt); err != nil {
		return fmt.Errorf("store: upsert v4 session: %w", err)
	}
	return nil
}

// Get loads the v4 session for a user.
func (r *V4SessionRepo) Get(ctx context.Context, userID string) (*V4Session, error) {
	const q = `
SELECT user_id, tenant_id, session_cookie, expires_at, updated_at
FROM v4_sessions WHERE user_id = $1`
	var s V4Session
	err := r.pool.QueryRow(ctx, q, userID).Scan(&s.UserID, &s.TenantID, &s.SessionCookie, &s.ExpiresAt, &s.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("store: get v4 session: %w", err)
	}
	return &s, nil
}
