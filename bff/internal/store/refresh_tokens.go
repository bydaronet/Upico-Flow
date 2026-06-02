package store

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// RefreshToken mirrors a row in the refresh_tokens table.
type RefreshToken struct {
	ID         string
	UserID     string
	TokenHash  []byte
	ExpiresAt  time.Time
	RevokedAt  *time.Time
	ReplacedBy *string
	CreatedAt  time.Time
}

// Revoked reports whether the token has been revoked.
func (t *RefreshToken) Revoked() bool { return t.RevokedAt != nil }

// Expired reports whether the token is past its expiry as of now.
func (t *RefreshToken) Expired(now time.Time) bool { return now.After(t.ExpiresAt) }

// RefreshTokenRepo provides access to the refresh_tokens table.
type RefreshTokenRepo struct {
	pool *pgxpool.Pool
}

// Create inserts a new refresh token row and returns its generated id.
func (r *RefreshTokenRepo) Create(ctx context.Context, userID string, tokenHash []byte, expiresAt time.Time) (string, error) {
	const q = `
INSERT INTO refresh_tokens (user_id, token_hash, expires_at)
VALUES ($1, $2, $3)
RETURNING id`
	var id string
	if err := r.pool.QueryRow(ctx, q, userID, tokenHash, expiresAt).Scan(&id); err != nil {
		return "", fmt.Errorf("store: create refresh token: %w", err)
	}
	return id, nil
}

// GetByHash looks up a refresh token by its sha256 hash.
func (r *RefreshTokenRepo) GetByHash(ctx context.Context, tokenHash []byte) (*RefreshToken, error) {
	const q = `
SELECT id, user_id, token_hash, expires_at, revoked_at, replaced_by, created_at
FROM refresh_tokens WHERE token_hash = $1`
	var t RefreshToken
	err := r.pool.QueryRow(ctx, q, tokenHash).Scan(
		&t.ID, &t.UserID, &t.TokenHash, &t.ExpiresAt, &t.RevokedAt, &t.ReplacedBy, &t.CreatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("store: get refresh token: %w", err)
	}
	return &t, nil
}

// Rotate atomically revokes the old token (setting revoked_at + replaced_by)
// and inserts the new one, all in a single transaction.
func (r *RefreshTokenRepo) Rotate(ctx context.Context, oldID, userID string, newHash []byte, newExpiresAt time.Time) (string, error) {
	tx, err := r.pool.Begin(ctx)
	if err != nil {
		return "", fmt.Errorf("store: rotate begin: %w", err)
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var newID string
	if err := tx.QueryRow(ctx,
		`INSERT INTO refresh_tokens (user_id, token_hash, expires_at) VALUES ($1, $2, $3) RETURNING id`,
		userID, newHash, newExpiresAt).Scan(&newID); err != nil {
		return "", fmt.Errorf("store: rotate insert: %w", err)
	}

	if _, err := tx.Exec(ctx,
		`UPDATE refresh_tokens SET revoked_at = now(), replaced_by = $1 WHERE id = $2 AND revoked_at IS NULL`,
		newID, oldID); err != nil {
		return "", fmt.Errorf("store: rotate revoke old: %w", err)
	}

	if err := tx.Commit(ctx); err != nil {
		return "", fmt.Errorf("store: rotate commit: %w", err)
	}
	return newID, nil
}

// RevokeAllForUser revokes every still-active refresh token for a user. Used as
// defense-in-depth when a previously-revoked token is replayed (token reuse).
func (r *RefreshTokenRepo) RevokeAllForUser(ctx context.Context, userID string) error {
	const q = `UPDATE refresh_tokens SET revoked_at = now() WHERE user_id = $1 AND revoked_at IS NULL`
	if _, err := r.pool.Exec(ctx, q, userID); err != nil {
		return fmt.Errorf("store: revoke all for user: %w", err)
	}
	return nil
}
