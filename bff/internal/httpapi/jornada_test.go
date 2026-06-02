package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestJornadaLifecycleAndGeoRule(t *testing.T) {
	router, access := setupRouterWithBlob(t)

	post := func(path, key string, body any) *httptest.ResponseRecorder {
		b, _ := json.Marshal(body)
		req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(b))
		req.Header.Set("Authorization", "Bearer "+access)
		if key != "" {
			req.Header.Set("Idempotency-Key", key)
		}
		rr := httptest.NewRecorder()
		router.ServeHTTP(rr, req)
		return rr
	}

	// Opening without consent is rejected.
	if rr := post("/v1/jornada/open", "", map[string]any{"consent": false}); rr.Code != http.StatusBadRequest {
		t.Fatalf("open without consent = %d, want 400 (body=%s)", rr.Code, rr.Body.String())
	}

	// Open with consent.
	rr := post("/v1/jornada/open", "jor-open-1", map[string]any{"consent": true})
	if rr.Code != http.StatusCreated {
		t.Fatalf("open status = %d, body=%s", rr.Code, rr.Body.String())
	}
	var j jornadaDTO
	_ = json.Unmarshal(rr.Body.Bytes(), &j)
	if j.ID == "" || j.Status != "open" || !j.Consent {
		t.Fatalf("unexpected jornada: %+v", j)
	}

	// Current returns the open jornada.
	creq := httptest.NewRequest(http.MethodGet, "/v1/jornada/current", nil)
	creq.Header.Set("Authorization", "Bearer "+access)
	crr := httptest.NewRecorder()
	router.ServeHTTP(crr, creq)
	var cur struct {
		Jornada *jornadaDTO `json:"jornada"`
	}
	_ = json.Unmarshal(crr.Body.Bytes(), &cur)
	if cur.Jornada == nil || cur.Jornada.ID != j.ID {
		t.Fatalf("current mismatch: %+v", cur.Jornada)
	}

	// Re-open with the same idempotency key replays (no second shift).
	rr2 := post("/v1/jornada/open", "jor-open-1", map[string]any{"consent": true})
	if rr2.Header().Get("Idempotent-Replayed") != "true" {
		t.Fatalf("expected idempotent replay on re-open")
	}

	// Post locations to the OPEN jornada — accepted.
	acc := 0.0
	loc := map[string]any{"pings": []map[string]any{
		{"lat": -34.6, "lng": -58.4, "accuracy": &acc, "capturedAt": "2026-06-02T17:00:00Z"},
		{"lat": -34.61, "lng": -58.41, "capturedAt": "2026-06-02T17:01:00Z"},
	}}
	lrr := post("/v1/jornada/"+j.ID+"/locations", "loc-1", loc)
	if lrr.Code != http.StatusCreated {
		t.Fatalf("locations status = %d, body=%s", lrr.Code, lrr.Body.String())
	}
	var accepted struct {
		Accepted int `json:"accepted"`
	}
	_ = json.Unmarshal(lrr.Body.Bytes(), &accepted)
	if accepted.Accepted != 2 {
		t.Fatalf("accepted = %d, want 2", accepted.Accepted)
	}

	// Close the jornada.
	closeRR := post("/v1/jornada/"+j.ID+"/close", "jor-close-1", map[string]any{})
	if closeRR.Code != http.StatusOK {
		t.Fatalf("close status = %d, body=%s", closeRR.Code, closeRR.Body.String())
	}
	var closed jornadaDTO
	_ = json.Unmarshal(closeRR.Body.Bytes(), &closed)
	if closed.Status != "closed" || closed.EndedAt == "" {
		t.Fatalf("jornada not closed: %+v", closed)
	}

	// RULE 6: posting locations to a CLOSED jornada must be rejected.
	rej := post("/v1/jornada/"+j.ID+"/locations", "loc-2", loc)
	if rej.Code != http.StatusConflict {
		t.Fatalf("locations on closed jornada = %d, want 409 (body=%s)", rej.Code, rej.Body.String())
	}

	// Current is now null.
	c2 := httptest.NewRequest(http.MethodGet, "/v1/jornada/current", nil)
	c2.Header.Set("Authorization", "Bearer "+access)
	c2rr := httptest.NewRecorder()
	router.ServeHTTP(c2rr, c2)
	var cur2 struct {
		Jornada *jornadaDTO `json:"jornada"`
	}
	_ = json.Unmarshal(c2rr.Body.Bytes(), &cur2)
	if cur2.Jornada != nil {
		t.Fatalf("expected no open jornada, got %+v", cur2.Jornada)
	}
}
