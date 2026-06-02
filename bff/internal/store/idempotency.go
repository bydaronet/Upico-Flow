package store

import (
	"context"
	"errors"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// IdempotencyRecord is a stored outcome of a previously-processed mutation,
// keyed by (user_id, idempotency_key). Replaying the same key returns this
// captured response instead of re-running the side effect against v4.
type IdempotencyRecord struct {
	Method       string
	Path         string
	StatusCode   int
	ResponseBody []byte
}

// IdempotencyRepo provides access to the idempotency_keys table.
type IdempotencyRepo struct {
	pool *pgxpool.Pool
}

// Get returns the stored outcome for (userID, key), or ErrNotFound if this key
// has never completed for the user.
func (r *IdempotencyRepo) Get(ctx context.Context, userID, key string) (*IdempotencyRecord, error) {
	const q = `
SELECT method, path, status_code, response_body
FROM idempotency_keys
WHERE user_id = $1 AND idempotency_key = $2`
	var rec IdempotencyRecord
	err := r.pool.QueryRow(ctx, q, userID, key).Scan(&rec.Method, &rec.Path, &rec.StatusCode, &rec.ResponseBody)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("store: get idempotency key: %w", err)
	}
	return &rec, nil
}

// Save records the outcome of a mutation. It is a no-op (no error) if the key
// already exists for the user — the first writer wins, so a concurrent retry
// that races to completion never clobbers the original captured response.
func (r *IdempotencyRepo) Save(ctx context.Context, userID, key string, rec *IdempotencyRecord) error {
	const q = `
INSERT INTO idempotency_keys (user_id, idempotency_key, method, path, status_code, response_body)
VALUES ($1, $2, $3, $4, $5, $6)
ON CONFLICT (user_id, idempotency_key) DO NOTHING`
	if _, err := r.pool.Exec(ctx, q, userID, key, rec.Method, rec.Path, rec.StatusCode, rec.ResponseBody); err != nil {
		return fmt.Errorf("store: save idempotency key: %w", err)
	}
	return nil
}
