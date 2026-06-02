package httpapi

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/bydaronet/upico-flow/bff/internal/auth"
)

func TestCORSPreflight(t *testing.T) {
	router := NewRouter(Deps{
		JWT:         auth.NewJWTManager([]byte("test-secret-0123456789"), 0),
		CORSOrigins: "*",
	})

	// A preflight OPTIONS must short-circuit with 204 + CORS headers.
	req := httptest.NewRequest(http.MethodOptions, "/v1/auth/login", nil)
	req.Header.Set("Origin", "http://localhost:5000")
	req.Header.Set("Access-Control-Request-Method", "POST")
	rr := httptest.NewRecorder()
	router.ServeHTTP(rr, req)

	if rr.Code != http.StatusNoContent {
		t.Fatalf("preflight status = %d, want 204", rr.Code)
	}
	if got := rr.Header().Get("Access-Control-Allow-Origin"); got != "http://localhost:5000" {
		t.Fatalf("allow-origin = %q", got)
	}
	if got := rr.Header().Get("Access-Control-Allow-Headers"); got == "" {
		t.Fatal("missing Access-Control-Allow-Headers")
	}
}

func TestCORSActualRequestGetsOriginHeader(t *testing.T) {
	router := NewRouter(Deps{
		JWT:         auth.NewJWTManager([]byte("test-secret-0123456789"), 0),
		CORSOrigins: "*",
	})
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	req.Header.Set("Origin", "http://example.test")
	rr := httptest.NewRecorder()
	router.ServeHTTP(rr, req)
	if rr.Code != http.StatusOK {
		t.Fatalf("healthz status = %d", rr.Code)
	}
	if rr.Header().Get("Access-Control-Allow-Origin") != "http://example.test" {
		t.Fatal("missing CORS origin header on actual request")
	}
}
