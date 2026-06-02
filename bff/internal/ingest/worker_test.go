package ingest

import (
	"context"
	"errors"
	"os"
	"sync"
	"testing"

	"github.com/bydaronet/upico-flow/bff/internal/store"
)

// fakeV5 records ingested payloads and can be toggled enabled/failing.
type fakeV5 struct {
	mu       sync.Mutex
	enabled  bool
	fail     bool
	received [][]byte
}

func (f *fakeV5) Enabled() bool { return f.enabled }

func (f *fakeV5) Ingest(_ context.Context, _ string, payload []byte) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.fail {
		return errors.New("v5 down")
	}
	f.received = append(f.received, payload)
	return nil
}

func TestWorkerDrainsToV5(t *testing.T) {
	dbURL := os.Getenv("TEST_DATABASE_URL")
	if dbURL == "" {
		t.Skip("set TEST_DATABASE_URL to run the ingest worker test")
	}
	ctx := context.Background()
	db, err := store.New(ctx, dbURL)
	if err != nil {
		t.Fatalf("store.New: %v", err)
	}
	defer db.Close()
	if err := store.Migrate(ctx, db); err != nil {
		t.Fatalf("migrate: %v", err)
	}

	// Seed two pending events (a user_id is optional → nil).
	for i := 0; i < 2; i++ {
		if _, err := db.Ingest.Enqueue(ctx, &store.IngestEvent{
			TenantID: "isp-norte",
			Source:   "comment",
			TicketID: "T-1024",
			Payload:  []byte(`{"source":"comment","body":"nota"}`),
		}); err != nil {
			t.Fatalf("enqueue: %v", err)
		}
	}

	// Disabled v5 → no-op, events stay pending.
	disabled := &fakeV5{enabled: false}
	wDisabled := NewWorker(db.Ingest, disabled, 10, 0)
	if n, err := wDisabled.RunOnce(ctx); err != nil || n != 0 {
		t.Fatalf("disabled RunOnce = (%d,%v), want (0,nil)", n, err)
	}

	// Enabled v5 → both events delivered and marked sent.
	fake := &fakeV5{enabled: true}
	w := NewWorker(db.Ingest, fake, 10, 0)
	sent, err := w.RunOnce(ctx)
	if err != nil {
		t.Fatalf("RunOnce: %v", err)
	}
	if sent < 2 {
		t.Fatalf("sent = %d, want >= 2", sent)
	}
	if len(fake.received) < 2 {
		t.Fatalf("v5 received %d payloads, want >= 2", len(fake.received))
	}
	pending, _ := db.Ingest.CountByStatus(ctx, "pending")
	if pending != 0 {
		t.Fatalf("pending after drain = %d, want 0", pending)
	}
}
