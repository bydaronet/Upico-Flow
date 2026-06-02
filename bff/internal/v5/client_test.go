package v5

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestClientDisabledWhenNoBaseURL(t *testing.T) {
	c := NewClient("", "", "", nil)
	if c.Enabled() {
		t.Fatal("client with empty baseURL should be disabled")
	}
	// Ingest on a disabled client is a no-op, not an error.
	if err := c.Ingest(context.Background(), "t1", []byte(`{}`)); err != nil {
		t.Fatalf("disabled Ingest should be a no-op, got %v", err)
	}
}

func TestClientIngestPostsPayload(t *testing.T) {
	var gotTenant, gotAuth, gotSecret string
	var gotBody []byte
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotTenant = r.Header.Get("X-Tenant-ID")
		gotAuth = r.Header.Get("Authorization")
		gotSecret = r.Header.Get("X-Brain-Secret")
		gotBody, _ = io.ReadAll(r.Body)
		w.WriteHeader(http.StatusAccepted)
	}))
	defer srv.Close()

	c := NewClient(srv.URL, "secret-key", "/api/v1/ingest", srv.Client())
	if !c.Enabled() {
		t.Fatal("client with baseURL should be enabled")
	}
	payload := []byte(`{"conv_id":"ticket-1","source_msg_id":"c1","raw":"hola"}`)
	if err := c.Ingest(context.Background(), "isp-norte", payload); err != nil {
		t.Fatalf("Ingest: %v", err)
	}
	if gotTenant != "isp-norte" {
		t.Fatalf("tenant header = %q", gotTenant)
	}
	if gotSecret != "secret-key" {
		t.Fatalf("X-Brain-Secret header = %q", gotSecret)
	}
	if gotAuth != "Bearer secret-key" {
		t.Fatalf("auth header = %q", gotAuth)
	}
	if string(gotBody) != string(payload) {
		t.Fatalf("body = %q, want %q", gotBody, payload)
	}
}

func TestClientIngestSurfacesNon2xx(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
	}))
	defer srv.Close()
	c := NewClient(srv.URL, "", "", srv.Client())
	if err := c.Ingest(context.Background(), "t", []byte(`{}`)); err == nil {
		t.Fatal("expected error on 500 response")
	}
}
