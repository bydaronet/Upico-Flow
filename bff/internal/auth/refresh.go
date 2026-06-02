package auth

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"time"

	"github.com/bydaronet/upico-flow/bff/internal/store"
)

// ErrInvalidRefresh is returned when a refresh token is missing, expired, or
// revoked. The handler maps it to 401 invalid_refresh.
var ErrInvalidRefresh = errors.New("auth: invalid refresh token")

// RefreshRepo is the persistence surface the RefreshManager needs. The concrete
// *store.RefreshTokenRepo satisfies it; tests can supply a fake.
type RefreshRepo interface {
	Create(ctx context.Context, userID string, tokenHash []byte, expiresAt time.Time) (string, error)
	GetByHash(ctx context.Context, tokenHash []byte) (*store.RefreshToken, error)
	Rotate(ctx context.Context, oldID, userID string, newHash []byte, newExpiresAt time.Time) (string, error)
	RevokeAllForUser(ctx context.Context, userID string) error
}

// RefreshManager creates and rotates opaque refresh tokens. The plaintext token
// is returned to the client exactly once; only its sha256 hash is persisted.
type RefreshManager struct {
	repo RefreshRepo
	ttl  time.Duration
	now  func() time.Time
}

// NewRefreshManager constructs a manager backed by the given repo.
func NewRefreshManager(repo RefreshRepo, ttl time.Duration) *RefreshManager {
	return &RefreshManager{repo: repo, ttl: ttl, now: time.Now}
}

// HashToken returns the sha256 hash of an opaque refresh token.
func HashToken(token string) []byte {
	sum := sha256.Sum256([]byte(token))
	return sum[:]
}

func newOpaqueToken() (string, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", fmt.Errorf("auth: generate refresh token: %w", err)
	}
	return base64.RawURLEncoding.EncodeToString(b), nil
}

// Issue creates a brand-new refresh token for a user (used at login).
func (m *RefreshManager) Issue(ctx context.Context, userID string) (string, error) {
	token, err := newOpaqueToken()
	if err != nil {
		return "", err
	}
	expiresAt := m.now().Add(m.ttl)
	if _, err := m.repo.Create(ctx, userID, HashToken(token), expiresAt); err != nil {
		return "", err
	}
	return token, nil
}

// Rotate validates a presented refresh token and rotates it: the old token is
// revoked and a new one is issued. Reuse detection: if a *revoked* token is
// presented, the entire token chain for that user is revoked (defense in depth)
// and ErrInvalidRefresh is returned.
func (m *RefreshManager) Rotate(ctx context.Context, presented string) (userID, newToken string, err error) {
	rec, err := m.repo.GetByHash(ctx, HashToken(presented))
	if errors.Is(err, store.ErrNotFound) {
		return "", "", ErrInvalidRefresh
	}
	if err != nil {
		return "", "", err
	}

	now := m.now()

	// Reuse of an already-revoked token => compromise signal. Nuke the chain.
	if rec.Revoked() {
		_ = m.repo.RevokeAllForUser(ctx, rec.UserID)
		return "", "", ErrInvalidRefresh
	}
	if rec.Expired(now) {
		return "", "", ErrInvalidRefresh
	}

	fresh, err := newOpaqueToken()
	if err != nil {
		return "", "", err
	}
	expiresAt := now.Add(m.ttl)
	if _, err := m.repo.Rotate(ctx, rec.ID, rec.UserID, HashToken(fresh), expiresAt); err != nil {
		return "", "", err
	}
	return rec.UserID, fresh, nil
}
