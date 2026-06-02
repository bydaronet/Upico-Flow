package auth

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/bydaronet/upico-flow/bff/internal/store"
)

// fakeRefreshRepo is an in-memory RefreshRepo for unit tests. It reproduces the
// real store semantics: Rotate revokes the old row and inserts a new one;
// RevokeAllForUser revokes every active row for a user.
type fakeRefreshRepo struct {
	seq  int
	rows map[string]*store.RefreshToken // id -> row
}

func newFakeRefreshRepo() *fakeRefreshRepo {
	return &fakeRefreshRepo{rows: make(map[string]*store.RefreshToken)}
}

func (f *fakeRefreshRepo) nextID() string {
	f.seq++
	return string(rune('a'+f.seq)) + "-id"
}

func (f *fakeRefreshRepo) Create(_ context.Context, userID string, hash []byte, exp time.Time) (string, error) {
	id := f.nextID()
	f.rows[id] = &store.RefreshToken{ID: id, UserID: userID, TokenHash: hash, ExpiresAt: exp}
	return id, nil
}

func (f *fakeRefreshRepo) GetByHash(_ context.Context, hash []byte) (*store.RefreshToken, error) {
	for _, r := range f.rows {
		if string(r.TokenHash) == string(hash) {
			cp := *r
			return &cp, nil
		}
	}
	return nil, store.ErrNotFound
}

func (f *fakeRefreshRepo) Rotate(_ context.Context, oldID, userID string, newHash []byte, newExp time.Time) (string, error) {
	id := f.nextID()
	f.rows[id] = &store.RefreshToken{ID: id, UserID: userID, TokenHash: newHash, ExpiresAt: newExp}
	if old, ok := f.rows[oldID]; ok && old.RevokedAt == nil {
		now := time.Now()
		old.RevokedAt = &now
		old.ReplacedBy = &id
	}
	return id, nil
}

func (f *fakeRefreshRepo) RevokeAllForUser(_ context.Context, userID string) error {
	now := time.Now()
	for _, r := range f.rows {
		if r.UserID == userID && r.RevokedAt == nil {
			r.RevokedAt = &now
		}
	}
	return nil
}

func TestRefreshRotation(t *testing.T) {
	repo := newFakeRefreshRepo()
	m := NewRefreshManager(repo, time.Hour)
	ctx := context.Background()

	first, err := m.Issue(ctx, "user-1")
	if err != nil {
		t.Fatalf("Issue: %v", err)
	}

	userID, second, err := m.Rotate(ctx, first)
	if err != nil {
		t.Fatalf("Rotate: %v", err)
	}
	if userID != "user-1" {
		t.Fatalf("userID = %q, want user-1", userID)
	}
	if second == first {
		t.Fatal("rotated token must differ from the original")
	}

	// The old token must now be invalid.
	if _, _, err := m.Rotate(ctx, first); !errors.Is(err, ErrInvalidRefresh) {
		t.Fatalf("reusing old token: got %v, want ErrInvalidRefresh", err)
	}

	// The new token still works (until the reuse above triggers chain revoke).
}

func TestRefreshReuseRevokesChain(t *testing.T) {
	repo := newFakeRefreshRepo()
	m := NewRefreshManager(repo, time.Hour)
	ctx := context.Background()

	first, _ := m.Issue(ctx, "user-1")
	_, second, err := m.Rotate(ctx, first) // first now revoked
	if err != nil {
		t.Fatalf("Rotate: %v", err)
	}

	// Replay the already-revoked first token -> reuse detection.
	if _, _, err := m.Rotate(ctx, first); !errors.Is(err, ErrInvalidRefresh) {
		t.Fatalf("replay: got %v, want ErrInvalidRefresh", err)
	}

	// Defense in depth: the whole chain is revoked, so the (previously valid)
	// second token must also be rejected now.
	if _, _, err := m.Rotate(ctx, second); !errors.Is(err, ErrInvalidRefresh) {
		t.Fatalf("second token after chain revoke: got %v, want ErrInvalidRefresh", err)
	}
}

func TestRefreshUnknownToken(t *testing.T) {
	repo := newFakeRefreshRepo()
	m := NewRefreshManager(repo, time.Hour)
	if _, _, err := m.Rotate(context.Background(), "does-not-exist"); !errors.Is(err, ErrInvalidRefresh) {
		t.Fatalf("unknown token: got %v, want ErrInvalidRefresh", err)
	}
}

func TestRefreshExpired(t *testing.T) {
	repo := newFakeRefreshRepo()
	m := NewRefreshManager(repo, time.Hour)
	// Issue in the past so it's already expired.
	m.now = func() time.Time { return time.Now().Add(-2 * time.Hour) }
	tok, _ := m.Issue(context.Background(), "user-1")
	m.now = time.Now
	if _, _, err := m.Rotate(context.Background(), tok); !errors.Is(err, ErrInvalidRefresh) {
		t.Fatalf("expired token: got %v, want ErrInvalidRefresh", err)
	}
}
