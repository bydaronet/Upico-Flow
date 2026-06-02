// Package store owns the Postgres connection pool, the migration runner, and
// the repositories (users, v4_sessions, refresh_tokens) used by the BFF.
package store

import (
	"context"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Store wraps a pgx connection pool and exposes typed repositories.
type Store struct {
	pool          *pgxpool.Pool
	Users         *UserRepo
	V4Sessions    *V4SessionRepo
	RefreshTokens *RefreshTokenRepo
	Idempotency   *IdempotencyRepo
	Photos        *PhotoRepo
	Materials     *MaterialRepo
	Jornadas      *JornadaRepo
	Geo           *GeoRepo
	Ingest        *IngestRepo
}

// New opens a pgxpool against databaseURL and pings it.
func New(ctx context.Context, databaseURL string) (*Store, error) {
	cfg, err := pgxpool.ParseConfig(databaseURL)
	if err != nil {
		return nil, fmt.Errorf("store: parse config: %w", err)
	}
	cfg.MaxConns = 10
	cfg.MaxConnLifetime = time.Hour

	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		return nil, fmt.Errorf("store: connect: %w", err)
	}

	pingCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	if err := pool.Ping(pingCtx); err != nil {
		pool.Close()
		return nil, fmt.Errorf("store: ping: %w", err)
	}

	s := &Store{pool: pool}
	s.Users = &UserRepo{pool: pool}
	s.V4Sessions = &V4SessionRepo{pool: pool}
	s.RefreshTokens = &RefreshTokenRepo{pool: pool}
	s.Idempotency = &IdempotencyRepo{pool: pool}
	s.Photos = &PhotoRepo{pool: pool}
	s.Materials = &MaterialRepo{pool: pool}
	s.Jornadas = &JornadaRepo{pool: pool}
	s.Geo = &GeoRepo{pool: pool}
	s.Ingest = &IngestRepo{pool: pool}
	return s, nil
}

// Pool exposes the underlying pool (used by the migration runner and healthz).
func (s *Store) Pool() *pgxpool.Pool { return s.pool }

// Ping checks DB connectivity (used by /healthz when desired).
func (s *Store) Ping(ctx context.Context) error { return s.pool.Ping(ctx) }

// Close releases all pooled connections.
func (s *Store) Close() { s.pool.Close() }
