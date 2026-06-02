// Package ingest hosts the background worker that drains queued field
// communication (ingest_events) into the v5 Company Brain. It is decoupled from
// the request path: technicians' comments are recorded synchronously, and this
// worker ships them to v5 asynchronously, retrying transient failures.
package ingest

import (
	"context"
	"log"
	"time"

	"github.com/bydaronet/upico-flow/bff/internal/store"
	"github.com/bydaronet/upico-flow/bff/internal/v5"
)

// Worker drains pending ingest_events to v5.
type Worker struct {
	repo      *store.IngestRepo
	v5        v5.Ingester
	batchSize int
	interval  time.Duration
}

// NewWorker builds a worker. A non-positive batch/interval gets a sane default.
func NewWorker(repo *store.IngestRepo, ing v5.Ingester, batchSize int, interval time.Duration) *Worker {
	if batchSize <= 0 {
		batchSize = 50
	}
	if interval <= 0 {
		interval = 30 * time.Second
	}
	return &Worker{repo: repo, v5: ing, batchSize: batchSize, interval: interval}
}

// RunOnce drains a single batch. It returns how many events were delivered. When
// v5 is disabled it is a no-op (events stay pending until v5 is configured).
func (w *Worker) RunOnce(ctx context.Context) (int, error) {
	if !w.v5.Enabled() {
		return 0, nil
	}
	events, err := w.repo.Pending(ctx, w.batchSize)
	if err != nil {
		return 0, err
	}
	sent := 0
	for i := range events {
		e := &events[i]
		if err := w.v5.Ingest(ctx, e.TenantID, e.Payload); err != nil {
			_ = w.repo.MarkFailed(ctx, e.ID, e.Attempts, err.Error())
			continue
		}
		if err := w.repo.MarkSent(ctx, e.ID); err != nil {
			return sent, err
		}
		sent++
	}
	return sent, nil
}

// Start runs RunOnce on a ticker until ctx is cancelled. Intended to be launched
// in its own goroutine from main.
func (w *Worker) Start(ctx context.Context) {
	if !w.v5.Enabled() {
		log.Printf("ingest: v5 disabled (no V5_BASE_URL); events will queue until configured")
		return
	}
	ticker := time.NewTicker(w.interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if n, err := w.RunOnce(ctx); err != nil {
				log.Printf("ingest: drain error: %v", err)
			} else if n > 0 {
				log.Printf("ingest: pushed %d event(s) to v5", n)
			}
		}
	}
}
