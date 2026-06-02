package store

import (
	"context"
	"fmt"
	"io/fs"
	"sort"

	"github.com/jackc/pgx/v5"

	"github.com/bydaronet/upico-flow/bff/migrations"
)

// migrateLockKey is a fixed key for the session-level advisory lock that
// serializes migration runs. Two BFF instances (or two test packages) starting
// against the same DB would otherwise race on CREATE EXTENSION/TABLE; the lock
// makes exactly one run at a time — the rest block, then find everything
// already applied and no-op.
const migrateLockKey int64 = 0x755049434F464C0 // "UPICOFL"

// Migrate applies every embedded migration not yet recorded in
// schema_migrations. Each migration runs inside its own transaction; a failure
// rolls that migration back and aborts the run. The schema_migrations table is
// created on first run (it's defined in 0001 but we also ensure it here so the
// "already applied?" query never fails on a fresh DB).
//
// The whole run is guarded by a Postgres advisory lock so concurrent callers
// can't race each other on a fresh database.
func Migrate(ctx context.Context, s *Store) error {
	pool := s.pool

	// Hold the advisory lock on one dedicated connection for the whole run.
	conn, err := pool.Acquire(ctx)
	if err != nil {
		return fmt.Errorf("migrate: acquire conn: %w", err)
	}
	defer conn.Release()
	if _, err := conn.Exec(ctx, `SELECT pg_advisory_lock($1)`, migrateLockKey); err != nil {
		return fmt.Errorf("migrate: acquire advisory lock: %w", err)
	}
	defer func() { _, _ = conn.Exec(ctx, `SELECT pg_advisory_unlock($1)`, migrateLockKey) }()

	// Ensure the bookkeeping table exists before we query it.
	if _, err := pool.Exec(ctx, `CREATE TABLE IF NOT EXISTS schema_migrations (
		version text PRIMARY KEY,
		applied_at timestamptz NOT NULL DEFAULT now()
	)`); err != nil {
		return fmt.Errorf("migrate: ensure schema_migrations: %w", err)
	}

	applied, err := loadApplied(ctx, s)
	if err != nil {
		return err
	}

	files, err := listMigrationFiles()
	if err != nil {
		return err
	}

	for _, name := range files {
		if applied[name] {
			continue
		}
		body, err := migrations.FS.ReadFile(name)
		if err != nil {
			return fmt.Errorf("migrate: read %s: %w", name, err)
		}
		if err := applyOne(ctx, pool, name, string(body)); err != nil {
			return err
		}
	}
	return nil
}

func loadApplied(ctx context.Context, s *Store) (map[string]bool, error) {
	rows, err := s.pool.Query(ctx, `SELECT version FROM schema_migrations`)
	if err != nil {
		return nil, fmt.Errorf("migrate: load applied: %w", err)
	}
	defer rows.Close()

	applied := make(map[string]bool)
	for rows.Next() {
		var v string
		if err := rows.Scan(&v); err != nil {
			return nil, fmt.Errorf("migrate: scan applied: %w", err)
		}
		applied[v] = true
	}
	return applied, rows.Err()
}

func listMigrationFiles() ([]string, error) {
	var names []string
	err := fs.WalkDir(migrations.FS, ".", func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			return nil
		}
		if len(path) > 4 && path[len(path)-4:] == ".sql" {
			names = append(names, path)
		}
		return nil
	})
	if err != nil {
		return nil, fmt.Errorf("migrate: list files: %w", err)
	}
	sort.Strings(names) // lexical order == version order (0001_, 0002_, ...)
	return names, nil
}

func applyOne(ctx context.Context, pool poolExecer, version, sqlBody string) error {
	tx, err := pool.Begin(ctx)
	if err != nil {
		return fmt.Errorf("migrate: begin %s: %w", version, err)
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if _, err := tx.Exec(ctx, sqlBody); err != nil {
		return fmt.Errorf("migrate: exec %s: %w", version, err)
	}
	if _, err := tx.Exec(ctx, `INSERT INTO schema_migrations (version) VALUES ($1)`, version); err != nil {
		return fmt.Errorf("migrate: record %s: %w", version, err)
	}
	if err := tx.Commit(ctx); err != nil {
		return fmt.Errorf("migrate: commit %s: %w", version, err)
	}
	return nil
}

// poolExecer is the subset of *pgxpool.Pool the runner needs (Begin).
type poolExecer interface {
	Begin(ctx context.Context) (pgx.Tx, error)
}
