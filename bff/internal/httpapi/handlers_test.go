package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	"github.com/bydaronet/upico-flow/bff/internal/auth"
	"github.com/bydaronet/upico-flow/bff/internal/crypto"
	"github.com/bydaronet/upico-flow/bff/internal/session"
	"github.com/bydaronet/upico-flow/bff/internal/store"
	"github.com/bydaronet/upico-flow/bff/internal/upico"
)

// newMockV4 spins up an httptest server emulating UPICO v4 for handler tests.
func newMockV4(t *testing.T) *httptest.Server {
	t.Helper()
	valid := map[string]bool{}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/login", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-Tenant-ID") == "" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		var body struct{ Email, Password string }
		_ = json.NewDecoder(r.Body).Decode(&body)
		if body.Email != "tecnico@isp.com" || body.Password != "secret" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		cookie := "cookie-" + time.Now().Format("150405.000000000")
		valid[cookie] = true
		http.SetCookie(w, &http.Cookie{Name: "upico_session", Value: cookie, Path: "/"})
		_ = json.NewEncoder(w).Encode(map[string]any{
			"user": map[string]string{"id": "u-1", "name": "Juan Pérez", "email": body.Email, "role": "tecnico_red"},
		})
	})
	mux.HandleFunc("/api/v1/tickets", func(w http.ResponseWriter, r *http.Request) {
		ck, _ := r.Cookie("upico_session")
		if ck == nil || !valid[ck.Value] {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"tickets": []map[string]any{{
				"id": "T-1024", "title": "Sin internet", "status": "abierto",
				"category": "averia", "priority": "alta", "assigned_to": "u-1",
				"customer_id": "C-55", "customer_name": "Ana Gómez",
				"scheduled_date": "2026-06-03T13:00:00Z", "created_at": "2026-06-02T09:00:00Z",
			}},
			"page": 1, "limit": 20, "total": 1,
		})
	})
	return httptest.NewServer(mux)
}

// TestLoginThenTickets is the happy-path integration test. It requires a real
// Postgres via TEST_DATABASE_URL; without it the test is skipped (the full path
// is exercised by docker compose + curl in CI/local verification).
func TestLoginThenTickets(t *testing.T) {
	dbURL := os.Getenv("TEST_DATABASE_URL")
	if dbURL == "" {
		t.Skip("set TEST_DATABASE_URL to run the DB-backed handler test")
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

	v4 := newMockV4(t)
	defer v4.Close()

	key := make([]byte, 32)
	cipher, _ := crypto.New(key)
	v4Client := upico.NewClient(v4.URL, v4.Client(), nil, time.Hour)
	sessMgr := session.NewManager(db.Users, db.V4Sessions, cipher, v4Client.Login)
	v4Client.SetProvider(sessMgr)

	jwtMgr := auth.NewJWTManager([]byte("test-secret-0123456789"), 15*time.Minute)
	refreshMgr := auth.NewRefreshManager(db.RefreshTokens, 720*time.Hour)

	router := NewRouter(Deps{
		Store: db, Cipher: cipher, JWT: jwtMgr, Refresh: refreshMgr, Upico: v4Client,
	})

	// 1) Login.
	loginBody, _ := json.Marshal(map[string]string{
		"email": "tecnico@isp.com", "password": "secret", "tenantId": "isp-norte",
	})
	rr := httptest.NewRecorder()
	router.ServeHTTP(rr, httptest.NewRequest(http.MethodPost, "/v1/auth/login", bytes.NewReader(loginBody)))
	if rr.Code != http.StatusOK {
		t.Fatalf("login status = %d, body=%s", rr.Code, rr.Body.String())
	}
	var login loginResponse
	if err := json.Unmarshal(rr.Body.Bytes(), &login); err != nil {
		t.Fatalf("decode login: %v", err)
	}
	if login.AccessToken == "" || login.RefreshToken == "" {
		t.Fatal("missing tokens in login response")
	}
	if login.User.ID != "u-1" {
		t.Fatalf("user.id = %q, want u-1", login.User.ID)
	}

	// 2) GET /v1/tickets with the JWT.
	req := httptest.NewRequest(http.MethodGet, "/v1/tickets", nil)
	req.Header.Set("Authorization", "Bearer "+login.AccessToken)
	rr = httptest.NewRecorder()
	router.ServeHTTP(rr, req)
	if rr.Code != http.StatusOK {
		t.Fatalf("tickets status = %d, body=%s", rr.Code, rr.Body.String())
	}
	var tickets ticketsResponse
	if err := json.Unmarshal(rr.Body.Bytes(), &tickets); err != nil {
		t.Fatalf("decode tickets: %v", err)
	}
	if len(tickets.Items) != 1 || tickets.Items[0].ID != "T-1024" {
		t.Fatalf("unexpected tickets: %+v", tickets)
	}
	if tickets.Items[0].CustomerName != "Ana Gómez" {
		t.Fatalf("customerName mapping failed: %q", tickets.Items[0].CustomerName)
	}

	// 3) Refresh rotates the pair.
	refBody, _ := json.Marshal(map[string]string{"refreshToken": login.RefreshToken})
	rr = httptest.NewRecorder()
	router.ServeHTTP(rr, httptest.NewRequest(http.MethodPost, "/v1/auth/refresh", bytes.NewReader(refBody)))
	if rr.Code != http.StatusOK {
		t.Fatalf("refresh status = %d, body=%s", rr.Code, rr.Body.String())
	}
	var refreshed refreshResponse
	_ = json.Unmarshal(rr.Body.Bytes(), &refreshed)
	if refreshed.RefreshToken == "" || refreshed.RefreshToken == login.RefreshToken {
		t.Fatal("refresh did not rotate the token")
	}
}

func TestTicketsUnauthorized(t *testing.T) {
	// No DB needed: missing/invalid JWT must be rejected by the middleware
	// before any handler logic runs.
	router := NewRouter(Deps{
		JWT: auth.NewJWTManager([]byte("test-secret-0123456789"), time.Minute),
	})
	rr := httptest.NewRecorder()
	router.ServeHTTP(rr, httptest.NewRequest(http.MethodGet, "/v1/tickets", nil))
	if rr.Code != http.StatusUnauthorized {
		t.Fatalf("status = %d, want 401", rr.Code)
	}
}

func TestHealthz(t *testing.T) {
	router := NewRouter(Deps{})
	rr := httptest.NewRecorder()
	router.ServeHTTP(rr, httptest.NewRequest(http.MethodGet, "/healthz", nil))
	if rr.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rr.Code)
	}
	if rr.Body.String() == "" {
		t.Fatal("empty healthz body")
	}
}
