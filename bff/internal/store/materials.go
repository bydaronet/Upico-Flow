package store

import (
	"context"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Material mirrors a row in ticket_materials: an insumo used on a visit.
type Material struct {
	ID        string
	TenantID  string
	UserID    string
	TicketID  string
	SKU       string
	Name      string
	Quantity  float64
	Unit      string
	CreatedAt time.Time
}

// MaterialRepo provides access to the ticket_materials table.
type MaterialRepo struct {
	pool *pgxpool.Pool
}

// Create inserts a material row and returns its generated id + created_at.
func (r *MaterialRepo) Create(ctx context.Context, m *Material) (*Material, error) {
	const q = `
INSERT INTO ticket_materials (tenant_id, user_id, ticket_id, sku, name, quantity, unit)
VALUES ($1, $2, $3, $4, $5, $6, $7)
RETURNING id, created_at`
	row := r.pool.QueryRow(ctx, q, m.TenantID, m.UserID, m.TicketID,
		nullStr(m.SKU), m.Name, m.Quantity, nullStr(m.Unit))
	if err := row.Scan(&m.ID, &m.CreatedAt); err != nil {
		return nil, fmt.Errorf("store: create material: %w", err)
	}
	return m, nil
}

// ListByTicket returns a tenant's materials for a ticket, newest first.
func (r *MaterialRepo) ListByTicket(ctx context.Context, tenantID, ticketID string) ([]Material, error) {
	const q = `
SELECT id, tenant_id, user_id, ticket_id, COALESCE(sku,''), name, quantity, COALESCE(unit,''), created_at
FROM ticket_materials
WHERE tenant_id = $1 AND ticket_id = $2
ORDER BY created_at DESC`
	rows, err := r.pool.Query(ctx, q, tenantID, ticketID)
	if err != nil {
		return nil, fmt.Errorf("store: list materials: %w", err)
	}
	defer rows.Close()
	var out []Material
	for rows.Next() {
		var m Material
		if err := rows.Scan(&m.ID, &m.TenantID, &m.UserID, &m.TicketID,
			&m.SKU, &m.Name, &m.Quantity, &m.Unit, &m.CreatedAt); err != nil {
			return nil, fmt.Errorf("store: scan material: %w", err)
		}
		out = append(out, m)
	}
	return out, rows.Err()
}
