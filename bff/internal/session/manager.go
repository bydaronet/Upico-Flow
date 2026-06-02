// Package session manages each technician's v4 session (the upico_session
// cookie). It implements upico.SessionProvider: Current reads the cached cookie
// from the DB, and Refresh performs a transparent re-login to v4 — decrypting
// the stored v4 password — coalesced via singleflight so concurrent 401s
// trigger exactly ONE re-login per user.
package session

import (
	"context"
	"errors"
	"fmt"

	"golang.org/x/sync/singleflight"

	"github.com/bydaronet/upico-flow/bff/internal/crypto"
	"github.com/bydaronet/upico-flow/bff/internal/store"
	"github.com/bydaronet/upico-flow/bff/internal/upico"
)

// loginFunc abstracts the v4 login call so the manager doesn't import the
// concrete client method set directly (avoids a tight cycle and eases testing).
type loginFunc func(ctx context.Context, tenantID, email, password string) (*upico.LoginResult, error)

// Manager persists and refreshes v4 sessions.
type Manager struct {
	users    *store.UserRepo
	sessions *store.V4SessionRepo
	cipher   *crypto.Cipher
	login    loginFunc
	group    singleflight.Group
}

// NewManager wires the manager. login is typically client.Login.
func NewManager(users *store.UserRepo, sessions *store.V4SessionRepo, cipher *crypto.Cipher, login loginFunc) *Manager {
	return &Manager{users: users, sessions: sessions, cipher: cipher, login: login}
}

// Current returns the cached v4 session for a user.
func (m *Manager) Current(ctx context.Context, userID string) (upico.Session, error) {
	s, err := m.sessions.Get(ctx, userID)
	if errors.Is(err, store.ErrNotFound) {
		// No cached cookie -> force a re-login (no stale cookie to compare).
		return m.Refresh(ctx, userID, "")
	}
	if err != nil {
		return upico.Session{}, err
	}
	return upico.Session{Cookie: s.SessionCookie, TenantID: s.TenantID}, nil
}

// Refresh performs a transparent re-login to v4 and persists the new cookie.
// Concurrent calls for the same user are coalesced via singleflight, so a burst
// of 401s causes exactly one re-login.
func (m *Manager) Refresh(ctx context.Context, userID, staleCookie string) (upico.Session, error) {
	v, err, _ := m.group.Do(userID, func() (any, error) {
		// If another caller already refreshed the cookie while we waited for the
		// singleflight slot, reuse it instead of re-logging in again. This makes
		// a staggered burst of 401s on the same stale cookie cause exactly one
		// re-login (singleflight alone only coalesces temporally overlapping
		// calls, not successive waves).
		if cur, gerr := m.sessions.Get(ctx, userID); gerr == nil && cur.SessionCookie != "" && cur.SessionCookie != staleCookie {
			return upico.Session{Cookie: cur.SessionCookie, TenantID: cur.TenantID}, nil
		}
		return m.relogin(ctx, userID)
	})
	if err != nil {
		return upico.Session{}, err
	}
	return v.(upico.Session), nil
}

func (m *Manager) relogin(ctx context.Context, userID string) (upico.Session, error) {
	u, err := m.users.GetByID(ctx, userID)
	if err != nil {
		return upico.Session{}, fmt.Errorf("session: load user: %w", err)
	}

	password, err := m.cipher.Decrypt(u.V4PasswordEnc, u.V4PasswordNonce)
	if err != nil {
		return upico.Session{}, fmt.Errorf("session: decrypt v4 password: %w", err)
	}

	result, err := m.login(ctx, u.TenantID, u.Email, string(password))
	if err != nil {
		return upico.Session{}, err
	}

	if err := m.sessions.Upsert(ctx, &store.V4Session{
		UserID:        userID,
		TenantID:      u.TenantID,
		SessionCookie: result.Cookie,
		ExpiresAt:     result.ExpiresAt,
	}); err != nil {
		return upico.Session{}, fmt.Errorf("session: persist v4 session: %w", err)
	}

	return upico.Session{Cookie: result.Cookie, TenantID: u.TenantID}, nil
}
