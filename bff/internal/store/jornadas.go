package store

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Jornada mirrors a row in jornadas: a technician's work shift. ended_at NULL
// means the shift is open (and geo is allowed).
type Jornada struct {
	ID        string
	TenantID  string
	UserID    string
	StartedAt time.Time
	EndedAt   *time.Time
	Consent   bool
	CreatedAt time.Time
}

// Open reports whether the shift is still open.
func (j *Jornada) Open() bool { return j.EndedAt == nil }

// JornadaRepo provides access to the jornadas table.
type JornadaRepo struct {
	pool *pgxpool.Pool
}

// Open starts a shift. If one is already open for the user, it returns that one
// (so re-opening is idempotent — the device may retry from its outbox).
func (r *JornadaRepo) Open(ctx context.Context, tenantID, userID string, consent bool) (*Jornada, error) {
	const q = `
INSERT INTO jornadas (tenant_id, user_id, consent)
VALUES ($1, $2, $3)
RETURNING id, tenant_id, user_id, started_at, ended_at, consent, created_at`
	row := r.pool.QueryRow(ctx, q, tenantID, userID, consent)
	j, err := scanJornada(row)
	if err != nil {
		// Unique partial index violation => a shift is already open: return it.
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23505" {
			return r.GetCurrent(ctx, userID)
		}
		return nil, fmt.Errorf("store: open jornada: %w", err)
	}
	return j, nil
}

// GetCurrent returns the user's open jornada, or ErrNotFound if none.
func (r *JornadaRepo) GetCurrent(ctx context.Context, userID string) (*Jornada, error) {
	const q = `
SELECT id, tenant_id, user_id, started_at, ended_at, consent, created_at
FROM jornadas WHERE user_id = $1 AND ended_at IS NULL
ORDER BY started_at DESC LIMIT 1`
	j, err := scanJornada(r.pool.QueryRow(ctx, q, userID))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	return j, err
}

// GetByID loads a jornada by id within a tenant.
func (r *JornadaRepo) GetByID(ctx context.Context, tenantID, id string) (*Jornada, error) {
	const q = `
SELECT id, tenant_id, user_id, started_at, ended_at, consent, created_at
FROM jornadas WHERE tenant_id = $1 AND id = $2`
	j, err := scanJornada(r.pool.QueryRow(ctx, q, tenantID, id))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	return j, err
}

// Close ends the user's open shift by id. Returns ErrNotFound if it doesn't
// exist, isn't owned by the user, or is already closed.
func (r *JornadaRepo) Close(ctx context.Context, userID, id string) (*Jornada, error) {
	const q = `
UPDATE jornadas SET ended_at = now()
WHERE id = $1 AND user_id = $2 AND ended_at IS NULL
RETURNING id, tenant_id, user_id, started_at, ended_at, consent, created_at`
	j, err := scanJornada(r.pool.QueryRow(ctx, q, id, userID))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	return j, err
}

func scanJornada(row rowScanner) (*Jornada, error) {
	var j Jornada
	if err := row.Scan(&j.ID, &j.TenantID, &j.UserID, &j.StartedAt, &j.EndedAt, &j.Consent, &j.CreatedAt); err != nil {
		return nil, err
	}
	return &j, nil
}

// GeoPing is one location sample tied to a jornada.
type GeoPing struct {
	Lat        float64
	Lng        float64
	Accuracy   *float64
	CapturedAt time.Time
}

// GeoRepo provides access to the geo_pings table.
type GeoRepo struct {
	pool *pgxpool.Pool
}

// InsertBatch stores a batch of pings for a jornada in one round trip.
func (r *GeoRepo) InsertBatch(ctx context.Context, jornadaID, tenantID, userID string, pings []GeoPing) (int, error) {
	if len(pings) == 0 {
		return 0, nil
	}
	batch := &pgx.Batch{}
	const q = `
INSERT INTO geo_pings (jornada_id, tenant_id, user_id, lat, lng, accuracy, captured_at)
VALUES ($1, $2, $3, $4, $5, $6, $7)`
	for _, p := range pings {
		batch.Queue(q, jornadaID, tenantID, userID, p.Lat, p.Lng, p.Accuracy, p.CapturedAt)
	}
	br := r.pool.SendBatch(ctx, batch)
	defer br.Close()
	for range pings {
		if _, err := br.Exec(); err != nil {
			return 0, fmt.Errorf("store: insert geo ping: %w", err)
		}
	}
	return len(pings), nil
}

// CountForJornada returns how many pings a jornada has (used in tests/summaries).
func (r *GeoRepo) CountForJornada(ctx context.Context, jornadaID string) (int, error) {
	var n int
	if err := r.pool.QueryRow(ctx, `SELECT COUNT(*) FROM geo_pings WHERE jornada_id = $1`, jornadaID).Scan(&n); err != nil {
		return 0, fmt.Errorf("store: count geo pings: %w", err)
	}
	return n, nil
}
