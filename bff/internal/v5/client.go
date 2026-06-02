// Package v5 is the client for the UPICO v5 "Company Brain" — the IA/RAG layer
// (pgvector) that field communication is ingested into (Sprint 4). It is a
// SEPARATE destination from v4; we only ever PUSH to it, never read on the
// technician's request path.
//
// When no base URL is configured the client is "disabled": Enabled() is false
// and the ingest worker simply leaves events pending until v5 is wired up.
package v5

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"net/http"
	"time"
)

// Ingester is the surface the ingest worker depends on (so it can be faked).
type Ingester interface {
	// Enabled reports whether a real v5 endpoint is configured.
	Enabled() bool
	// Ingest pushes one document (raw JSON payload) into v5.
	Ingest(ctx context.Context, tenantID string, payload []byte) error
}

// Client talks to v5's ingest endpoint over HTTP.
type Client struct {
	baseURL    string
	apiKey     string
	path       string
	httpClient *http.Client
}

// NewClient builds a v5 client. An empty baseURL yields a disabled client.
func NewClient(baseURL, apiKey, path string, httpClient *http.Client) *Client {
	if path == "" {
		path = "/api/v1/ingest"
	}
	if httpClient == nil {
		httpClient = &http.Client{Timeout: 15 * time.Second}
	}
	return &Client{baseURL: baseURL, apiKey: apiKey, path: path, httpClient: httpClient}
}

// Enabled reports whether a v5 base URL was configured.
func (c *Client) Enabled() bool { return c.baseURL != "" }

// Ingest POSTs the payload to v5. The tenant is sent as a header so v5 can route
// to the right brain; auth is a bearer API key when configured.
func (c *Client) Ingest(ctx context.Context, tenantID string, payload []byte) error {
	if !c.Enabled() {
		return nil // disabled: caller leaves the event pending
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.baseURL+c.path, bytes.NewReader(payload))
	if err != nil {
		return fmt.Errorf("v5: build request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	// v5 requires X-Tenant-ID (it ignores any tenant in the body) and a shared
	// secret via X-Brain-Secret (docs/UPICO_V4_V5_CONTRATO_REAL.md §9.1). We also
	// send it as a Bearer token, which v5 accepts equivalently.
	req.Header.Set("X-Tenant-ID", tenantID)
	if c.apiKey != "" {
		req.Header.Set("X-Brain-Secret", c.apiKey)
		req.Header.Set("Authorization", "Bearer "+c.apiKey)
	}

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return fmt.Errorf("v5: request: %w", err)
	}
	defer func() {
		_, _ = io.Copy(io.Discard, resp.Body)
		_ = resp.Body.Close()
	}()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("v5: ingest status %d", resp.StatusCode)
	}
	return nil
}
