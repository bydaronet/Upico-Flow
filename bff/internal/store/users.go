package store

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// ErrNotFound is returned by repositories when a row does not exist.
var ErrNotFound = errors.New("store: not found")

// User mirrors a row in the users table.
type User struct {
	ID              string
	TenantID        string
	V4UserID        string
	Email           string
	Name            string
	V4PasswordEnc   []byte
	V4PasswordNonce []byte
	CreatedAt       time.Time
	UpdatedAt       time.Time
}

// UserRepo provides access to the users table.
type UserRepo struct {
	pool *pgxpool.Pool
}

// Upsert inserts or updates a user keyed on (tenant_id, email). It always
// refreshes the v4 user id, name, and encrypted password (the password may have
// changed, and we need a fresh ciphertext for transparent re-login).
func (r *UserRepo) Upsert(ctx context.Context, u *User) (*User, error) {
	const q = `
INSERT INTO users (tenant_id, v4_user_id, email, name, v4_password_enc, v4_password_nonce)
VALUES ($1, $2, $3, $4, $5, $6)
ON CONFLICT (tenant_id, email) DO UPDATE SET
    v4_user_id = EXCLUDED.v4_user_id,
    name = EXCLUDED.name,
    v4_password_enc = EXCLUDED.v4_password_enc,
    v4_password_nonce = EXCLUDED.v4_password_nonce,
    updated_at = now()
RETURNING id, tenant_id, v4_user_id, email, name, v4_password_enc, v4_password_nonce, created_at, updated_at`

	row := r.pool.QueryRow(ctx, q, u.TenantID, u.V4UserID, u.Email, u.Name, u.V4PasswordEnc, u.V4PasswordNonce)
	return scanUser(row)
}

// GetByID loads a user by primary key.
func (r *UserRepo) GetByID(ctx context.Context, id string) (*User, error) {
	const q = `
SELECT id, tenant_id, v4_user_id, email, name, v4_password_enc, v4_password_nonce, created_at, updated_at
FROM users WHERE id = $1`
	row := r.pool.QueryRow(ctx, q, id)
	u, err := scanUser(row)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	return u, err
}

type rowScanner interface {
	Scan(dest ...any) error
}

func scanUser(row rowScanner) (*User, error) {
	var u User
	var name *string
	if err := row.Scan(&u.ID, &u.TenantID, &u.V4UserID, &u.Email, &name,
		&u.V4PasswordEnc, &u.V4PasswordNonce, &u.CreatedAt, &u.UpdatedAt); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, pgx.ErrNoRows
		}
		return nil, fmt.Errorf("store: scan user: %w", err)
	}
	if name != nil {
		u.Name = *name
	}
	return &u, nil
}
