package upico

import (
	"context"
	"net/http"
	"net/http/httptest"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/sync/singleflight"
)

// flightProvider is a test SessionProvider that mimics the real session
// manager: Refresh is coalesced with singleflight (so concurrent 401s cause a
// single re-login) and counts how many actual re-logins happened.
type flightProvider struct {
	mu          sync.Mutex
	cookie      string
	tenant      string
	reloginHits int32
	group       singleflight.Group
}

func (p *flightProvider) Current(_ context.Context, _ string) (Session, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	return Session{Cookie: p.cookie, TenantID: p.tenant}, nil
}

func (p *flightProvider) Refresh(_ context.Context, userID, staleCookie string) (Session, error) {
	v, err, _ := p.group.Do(userID, func() (any, error) {
		// Mimic the real manager: if a concurrent caller already refreshed the
		// cookie, reuse it instead of re-logging in (handles staggered waves
		// that singleflight alone would not coalesce).
		p.mu.Lock()
		cur := p.cookie
		p.mu.Unlock()
		if cur != "" && cur != staleCookie {
			return Session{Cookie: cur, TenantID: p.tenant}, nil
		}
		atomic.AddInt32(&p.reloginHits, 1)
		// Simulate a network round-trip so concurrent callers pile up on the
		// in-flight call.
		time.Sleep(20 * time.Millisecond)
		p.mu.Lock()
		p.cookie = "fresh-cookie"
		p.mu.Unlock()
		return Session{Cookie: "fresh-cookie", TenantID: p.tenant}, nil
	})
	if err != nil {
		return Session{}, err
	}
	return v.(Session), nil
}

func TestDo_TransparentReloginOnce(t *testing.T) {
	var calls int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		atomic.AddInt32(&calls, 1)
		ck, _ := r.Cookie("upico_session")
		if ck == nil || ck.Value != "fresh-cookie" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"data":[],"page":1,"limit":20,"total":0}`))
	}))
	defer srv.Close()

	p := &flightProvider{cookie: "stale-cookie", tenant: "isp-norte"}
	c := NewClient(srv.URL, srv.Client(), p, time.Hour)

	resp, err := c.Do(context.Background(), "user-1", http.MethodGet, "/api/v1/tickets", "assignedTo=u-1", nil)
	if err != nil {
		t.Fatalf("Do: %v", err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status = %d, want 200", resp.StatusCode)
	}
	resp.Close()
	if got := atomic.LoadInt32(&p.reloginHits); got != 1 {
		t.Fatalf("relogin hits = %d, want 1", got)
	}
}

func TestDo_ConcurrentSingleRelogin(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ck, _ := r.Cookie("upico_session")
		if ck == nil || ck.Value != "fresh-cookie" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"data":[],"page":1,"limit":20,"total":0}`))
	}))
	defer srv.Close()

	p := &flightProvider{cookie: "stale-cookie", tenant: "isp-norte"}
	c := NewClient(srv.URL, srv.Client(), p, time.Hour)

	const n = 25
	var wg sync.WaitGroup
	errs := make(chan error, n)
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			resp, err := c.Do(context.Background(), "user-1", http.MethodGet, "/api/v1/tickets", "", nil)
			if err != nil {
				errs <- err
				return
			}
			if resp.StatusCode != http.StatusOK {
				resp.Close()
				errs <- errStatus(resp.StatusCode)
				return
			}
			resp.Close()
		}()
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Fatalf("concurrent Do failed: %v", err)
	}

	if got := atomic.LoadInt32(&p.reloginHits); got != 1 {
		t.Fatalf("concurrent relogin hits = %d, want exactly 1", got)
	}
}

type errStatus int

func (e errStatus) Error() string { return "unexpected status " + http.StatusText(int(e)) }

func TestLogin_ParsesUserIDAndCookie(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-Tenant-ID") == "" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		http.SetCookie(w, &http.Cookie{Name: "upico_session", Value: "abc123", Path: "/"})
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"userId":"u-1","name":"Juan","email":"t@isp.com","tenantId":"isp-norte"}`))
	}))
	defer srv.Close()

	c := NewClient(srv.URL, srv.Client(), nil, time.Hour)
	res, err := c.Login(context.Background(), "isp-norte", "t@isp.com", "secret")
	if err != nil {
		t.Fatalf("Login: %v", err)
	}
	if res.Cookie != "abc123" {
		t.Fatalf("cookie = %q, want abc123", res.Cookie)
	}
	if res.V4UserID != "u-1" {
		t.Fatalf("v4UserID = %q, want u-1", res.V4UserID)
	}
	if res.ExpiresAt == nil {
		t.Fatal("expected default expiry to be set")
	}
}

func TestLogin_BadCredentials(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusUnauthorized)
	}))
	defer srv.Close()
	c := NewClient(srv.URL, srv.Client(), nil, time.Hour)
	if _, err := c.Login(context.Background(), "t", "e", "p"); err != ErrUnauthorized {
		t.Fatalf("err = %v, want ErrUnauthorized", err)
	}
}
