// Package upico is the HTTP client for the UPICO v4 ERP. Every request carries
// the mandatory X-Tenant-ID header plus the upico_session cookie. When v4
// answers 401 (cookie expired ~24h) the client performs ONE transparent
// re-login via the injected SessionProvider and retries the request once.
package upico

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"time"
)

// ErrUpstreamUnavailable indicates v4 could not be reached (network/transport).
var ErrUpstreamUnavailable = errors.New("upico: upstream unavailable")

// ErrUnauthorized indicates v4 rejected our credentials/cookie even after a
// re-login attempt.
var ErrUnauthorized = errors.New("upico: unauthorized")

// Session is the v4 auth material for a single user: the session cookie value
// and the tenant it belongs to.
type Session struct {
	Cookie   string
	TenantID string
}

// SessionProvider supplies and refreshes a user's v4 session. The session
// manager implements this. Reentrancy: Refresh is expected to coalesce
// concurrent calls (singleflight) so a thundering herd of 401s triggers a
// single re-login.
type SessionProvider interface {
	// Current returns the cached session for the user.
	Current(ctx context.Context, userID string) (Session, error)
	// Refresh re-logins to v4 and returns the new session, UNLESS the cached
	// cookie already differs from staleCookie (a concurrent caller already
	// refreshed it), in which case it returns the cached session without a
	// re-login. Coalesced via singleflight, so a staggered burst of 401s on the
	// same stale cookie triggers exactly ONE re-login.
	Refresh(ctx context.Context, userID, staleCookie string) (Session, error)
}

// LoginResult is what we extract from a v4 login response.
type LoginResult struct {
	Cookie    string
	V4UserID  string
	Name      string
	Email     string
	ExpiresAt *time.Time
}

// Client talks to UPICO v4.
type Client struct {
	baseURL    string
	httpClient *http.Client
	provider   SessionProvider
	// sessionTTL is the assumed cookie lifetime when v4 omits an explicit one.
	sessionTTL time.Duration
}

// NewClient constructs a v4 client. provider may be nil at construction time
// (Login does not need a SessionProvider) and set later with SetProvider; it is
// required before calling Do(). This two-step wiring breaks the chicken-and-egg
// between the client (whose Login the session manager calls) and the session
// manager (which the client uses as its SessionProvider).
func NewClient(baseURL string, httpClient *http.Client, provider SessionProvider, sessionTTL time.Duration) *Client {
	if httpClient == nil {
		httpClient = &http.Client{Timeout: 15 * time.Second}
	}
	return &Client{baseURL: baseURL, httpClient: httpClient, provider: provider, sessionTTL: sessionTTL}
}

// SetProvider injects the SessionProvider after construction.
func (c *Client) SetProvider(p SessionProvider) { c.provider = p }

// Login performs POST /api/v1/auth/login with X-Tenant-ID set and returns the
// session cookie + the parsed user profile.
//
// v4 contract (confirmed, see docs/UPICO_V4_V5_CONTRATO_REAL.md §1.1): the login
// response body nests the profile under "user": {id, email, name, role}. We read
// user.id as the technician's v4 user id (used as assignedTo).
func (c *Client) Login(ctx context.Context, tenantID, email, password string) (*LoginResult, error) {
	body, _ := json.Marshal(map[string]string{"email": email, "password": password})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.baseURL+"/api/v1/auth/login", bytes.NewReader(body))
	if err != nil {
		return nil, fmt.Errorf("upico: build login request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Tenant-ID", tenantID)

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUpstreamUnavailable, err)
	}
	defer resp.Body.Close()

	if resp.StatusCode == http.StatusUnauthorized || resp.StatusCode == http.StatusForbidden {
		return nil, ErrUnauthorized
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("%w: login status %d", ErrUpstreamUnavailable, resp.StatusCode)
	}

	cookie := extractSessionCookie(resp)
	if cookie == "" {
		return nil, fmt.Errorf("%w: login response missing upico_session cookie", ErrUpstreamUnavailable)
	}

	// v4 nests the profile under "user". We also tolerate a flat shape as a
	// fallback (older/mocked responses).
	var parsed struct {
		User struct {
			ID    string `json:"id"`
			Name  string `json:"name"`
			Email string `json:"email"`
			Role  string `json:"role"`
		} `json:"user"`
		// Flat fallbacks.
		UserID string `json:"userId"`
		ID     string `json:"id"`
		Name   string `json:"name"`
		Email  string `json:"email"`
	}
	raw, _ := io.ReadAll(resp.Body)
	_ = json.Unmarshal(raw, &parsed)

	v4UserID := firstNonEmpty(parsed.User.ID, parsed.UserID, parsed.ID)
	if v4UserID == "" {
		return nil, fmt.Errorf("%w: login response missing user.id", ErrUpstreamUnavailable)
	}

	result := &LoginResult{
		Cookie:   cookie,
		V4UserID: v4UserID,
		Name:     firstNonEmpty(parsed.User.Name, parsed.Name),
		Email:    firstNonEmpty(parsed.User.Email, parsed.Email),
	}
	if exp := cookieExpiry(resp); exp != nil {
		result.ExpiresAt = exp
	} else {
		t := time.Now().Add(c.sessionTTL)
		result.ExpiresAt = &t
	}
	return result, nil
}

// Do executes an authenticated request against v4 on behalf of userID. It loads
// the user's current session, sets X-Tenant-ID + Cookie, and on a 401 performs
// exactly one transparent re-login (coalesced by the provider) and retries once.
//
// path must start with "/" (e.g. "/api/v1/tickets"); query is the raw query
// string without the leading "?".
func (c *Client) Do(ctx context.Context, userID, method, path, query string, reqBody []byte) (*Response, error) {
	if c.provider == nil {
		return nil, errors.New("upico: Do requires a SessionProvider")
	}
	sess, err := c.provider.Current(ctx, userID)
	if err != nil {
		return nil, err
	}

	resp, err := c.doOnce(ctx, sess, method, path, query, reqBody)
	if err != nil {
		return nil, err
	}

	// Cookie expired? Re-login exactly once, then retry exactly once.
	if resp.StatusCode == http.StatusUnauthorized {
		resp.Close()
		fresh, rerr := c.provider.Refresh(ctx, userID, sess.Cookie)
		if rerr != nil {
			// Re-login failed -> surface unauthorized.
			return nil, fmt.Errorf("%w: re-login failed: %v", ErrUnauthorized, rerr)
		}
		resp, err = c.doOnce(ctx, fresh, method, path, query, reqBody)
		if err != nil {
			return nil, err
		}
		if resp.StatusCode == http.StatusUnauthorized {
			resp.Close()
			return nil, ErrUnauthorized
		}
	}
	return resp, nil
}

func (c *Client) doOnce(ctx context.Context, sess Session, method, path, query string, reqBody []byte) (*Response, error) {
	url := c.baseURL + path
	if query != "" {
		url += "?" + query
	}
	var bodyReader io.Reader
	if reqBody != nil {
		bodyReader = bytes.NewReader(reqBody)
	}
	req, err := http.NewRequestWithContext(ctx, method, url, bodyReader)
	if err != nil {
		return nil, fmt.Errorf("upico: build request: %w", err)
	}
	req.Header.Set("X-Tenant-ID", sess.TenantID)
	req.Header.Set("Cookie", "upico_session="+sess.Cookie)
	if reqBody != nil {
		req.Header.Set("Content-Type", "application/json")
	}

	httpResp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUpstreamUnavailable, err)
	}
	return &Response{StatusCode: httpResp.StatusCode, body: httpResp.Body, header: httpResp.Header}, nil
}

// Response is a thin wrapper over an http.Response body the caller must Close.
type Response struct {
	StatusCode int
	body       io.ReadCloser
	header     http.Header
}

// Bytes reads and closes the body.
func (r *Response) Bytes() ([]byte, error) {
	defer r.Close()
	return io.ReadAll(r.body)
}

// Close releases the body.
func (r *Response) Close() {
	if r.body != nil {
		_, _ = io.Copy(io.Discard, r.body)
		_ = r.body.Close()
	}
}

func firstNonEmpty(vals ...string) string {
	for _, v := range vals {
		if v != "" {
			return v
		}
	}
	return ""
}

func extractSessionCookie(resp *http.Response) string {
	for _, ck := range resp.Cookies() {
		if ck.Name == "upico_session" {
			return ck.Value
		}
	}
	return ""
}

func cookieExpiry(resp *http.Response) *time.Time {
	for _, ck := range resp.Cookies() {
		if ck.Name == "upico_session" && !ck.Expires.IsZero() {
			t := ck.Expires
			return &t
		}
	}
	return nil
}
