package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/bydaronet/upico-flow/bff/internal/auth"
	"github.com/bydaronet/upico-flow/bff/internal/crypto"
	"github.com/bydaronet/upico-flow/bff/internal/session"
	"github.com/bydaronet/upico-flow/bff/internal/store"
	"github.com/bydaronet/upico-flow/bff/internal/upico"
)

// --- Pure unit tests (no DB) ---

func TestPatchBodyOnlyIncludesSentFields(t *testing.T) {
	status := "resuelto"
	assignee := "u-9"
	body := patchBody(&patchTicketRequest{Status: &status, AssignedTo: &assignee})

	// Only the sent fields, in v4's snake_case — so v4's COALESCE leaves the rest.
	if body["status"] != "resuelto" || body["assigned_to"] != "u-9" {
		t.Fatalf("sent fields wrong: %+v", body)
	}
	if len(body) != 2 {
		t.Fatalf("unexpected extra fields (must be partial): %+v", body)
	}
	if _, ok := body["title"]; ok {
		t.Fatalf("title must NOT be present when not sent: %+v", body)
	}
}

func TestValidatePatch(t *testing.T) {
	if err := validatePatch(&patchTicketRequest{}); err == nil {
		t.Fatal("empty patch should be rejected")
	}
	bad := "nope"
	if err := validatePatch(&patchTicketRequest{Status: &bad}); err == nil {
		t.Fatal("invalid status should be rejected")
	}
	ok := "en_progreso"
	if err := validatePatch(&patchTicketRequest{Status: &ok}); err != nil {
		t.Fatalf("valid status rejected: %v", err)
	}
}

func TestExtractObjectWrappedAndBare(t *testing.T) {
	wrapped := []byte(`{"data":{"id":"T-1","title":"x"}}`)
	bare := []byte(`{"id":"T-2","title":"y"}`)
	w, err := extractObject(wrapped)
	if err != nil || w["id"] != "T-1" {
		t.Fatalf("wrapped extract failed: %v %+v", err, w)
	}
	b, err := extractObject(bare)
	if err != nil || b["id"] != "T-2" {
		t.Fatalf("bare extract failed: %v %+v", err, b)
	}
}

func TestTicketDetailFromObjectMapsComments(t *testing.T) {
	obj := map[string]any{
		"id": "T-1", "title": "t", "status": "abierto", "customer_id": "C-1",
		"comments": []any{
			map[string]any{"id": "CM-1", "content": "hola", "is_internal": true, "user_name": "Juan", "created_at": "2026-06-02T16:00:00Z"},
		},
	}
	d := ticketDetailFromObject(obj)
	if len(d.Comments) != 1 || d.Comments[0].ID != "CM-1" || !d.Comments[0].IsInternal {
		t.Fatalf("comment mapping failed: %+v", d.Comments)
	}
	// v4's `content`/`user_name` must map to the app's body/authorName.
	if d.Comments[0].Body != "hola" || d.Comments[0].AuthorName != "Juan" {
		t.Fatalf("content/user_name not mapped: %+v", d.Comments[0])
	}
	if d.CustomerID != "C-1" {
		t.Fatalf("customerId mapping failed: %q", d.CustomerID)
	}
}

// --- Integration test (needs Postgres via TEST_DATABASE_URL) ---

// statefulMockV4 models v4 with FULL-OVERWRITE PATCH semantics so the test can
// prove the BFF preserves columns it didn't change.
type statefulMockV4 struct {
	mu       sync.Mutex
	valid    map[string]bool
	tickets  map[string]map[string]any
	comments map[string][]map[string]any
	n        int
}

func newStatefulMockV4(t *testing.T) *httptest.Server {
	t.Helper()
	m := &statefulMockV4{
		valid:    map[string]bool{},
		comments: map[string][]map[string]any{},
		tickets: map[string]map[string]any{
			"T-1024": {
				"id": "T-1024", "title": "Sin internet en domicilio",
				"description": "corte total", "status": "abierto", "category": "averia",
				"priority": "alta", "assigned_to": "u-1", "customer_id": "C-55",
				"customer_name": "Ana Gómez", "service_id": "S-9",
				"scheduled_date": "2026-06-03T13:00:00Z", "resolved_at": "",
				"created_at": "2026-06-02T09:00:00Z",
			},
		},
	}
	writable := []string{"customer_id", "service_id", "assigned_to", "title", "description", "category", "priority", "status", "scheduled_date"}

	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/login", func(w http.ResponseWriter, r *http.Request) {
		var body struct{ Email, Password string }
		_ = json.NewDecoder(r.Body).Decode(&body)
		if body.Email != "tecnico@isp.com" || body.Password != "secret" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		ck := "ck-" + time.Now().Format("150405.000000000")
		m.mu.Lock()
		m.valid[ck] = true
		m.mu.Unlock()
		http.SetCookie(w, &http.Cookie{Name: "upico_session", Value: ck, Path: "/"})
		_ = json.NewEncoder(w).Encode(map[string]any{
			"user": map[string]string{"id": "u-1", "name": "Juan Pérez", "email": body.Email, "role": "tecnico_red"},
		})
	})
	authed := func(w http.ResponseWriter, r *http.Request) bool {
		ck, _ := r.Cookie("upico_session")
		m.mu.Lock()
		defer m.mu.Unlock()
		if ck == nil || !m.valid[ck.Value] {
			w.WriteHeader(http.StatusUnauthorized)
			return false
		}
		return true
	}
	mux.HandleFunc("/api/v1/tickets/", func(w http.ResponseWriter, r *http.Request) {
		if !authed(w, r) {
			return
		}
		rest := r.URL.Path[len("/api/v1/tickets/"):]
		m.mu.Lock()
		defer m.mu.Unlock()
		// comments
		if len(rest) > len("/comments") && rest[len(rest)-len("/comments"):] == "/comments" {
			id := rest[:len(rest)-len("/comments")]
			if _, ok := m.tickets[id]; !ok {
				w.WriteHeader(http.StatusNotFound)
				return
			}
			var body struct {
				Content    string `json:"content"`
				IsInternal bool   `json:"is_internal"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			m.n++
			c := map[string]any{"id": "CM-1", "ticket_id": id, "content": body.Content, "is_internal": body.IsInternal, "user_id": "u-1", "user_name": "Juan Pérez", "created_at": "2026-06-02T16:00:00Z"}
			m.comments[id] = append(m.comments[id], c)
			w.WriteHeader(http.StatusCreated)
			_ = json.NewEncoder(w).Encode(map[string]any{"data": c})
			return
		}
		id := rest
		t, ok := m.tickets[id]
		if !ok {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		switch r.Method {
		case http.MethodGet:
			out := map[string]any{}
			for k, v := range t {
				out[k] = v
			}
			out["comments"] = m.comments[id]
			_ = json.NewEncoder(w).Encode(map[string]any{"data": out})
		case http.MethodPatch:
			var body map[string]any
			_ = json.NewDecoder(r.Body).Decode(&body)
			for _, col := range writable { // PARTIAL update (COALESCE): only present cols
				if v, present := body[col]; present {
					t[col] = v
				}
			}
			m.tickets[id] = t
			_ = json.NewEncoder(w).Encode(map[string]any{"data": t})
		}
	})
	return httptest.NewServer(mux)
}

func TestPatchTicketReadModifyWrite(t *testing.T) {
	dbURL := os.Getenv("TEST_DATABASE_URL")
	if dbURL == "" {
		t.Skip("set TEST_DATABASE_URL to run the DB-backed mutation test")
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

	v4 := newStatefulMockV4(t)
	defer v4.Close()

	key := make([]byte, 32)
	cipher, _ := crypto.New(key)
	v4Client := upico.NewClient(v4.URL, v4.Client(), nil, time.Hour)
	sessMgr := session.NewManager(db.Users, db.V4Sessions, cipher, v4Client.Login)
	v4Client.SetProvider(sessMgr)
	router := NewRouter(Deps{
		Store:   db,
		Cipher:  cipher,
		JWT:     auth.NewJWTManager([]byte("test-secret-0123456789"), 15*time.Minute),
		Refresh: auth.NewRefreshManager(db.RefreshTokens, 720*time.Hour),
		Upico:   v4Client,
	})

	access := loginForToken(t, router)

	// PATCH only the status. v4 does a PARTIAL update, so title/customer must
	// stay intact while status flips to resuelto.
	patchJSON, _ := json.Marshal(map[string]string{"status": "resuelto"})
	req := httptest.NewRequest(http.MethodPatch, "/v1/tickets/T-1024", bytes.NewReader(patchJSON))
	req.Header.Set("Authorization", "Bearer "+access)
	req.Header.Set("Idempotency-Key", "patch-key-1")
	rr := httptest.NewRecorder()
	router.ServeHTTP(rr, req)
	if rr.Code != http.StatusOK {
		t.Fatalf("patch status = %d, body=%s", rr.Code, rr.Body.String())
	}
	var detail ticketDetailDTO
	_ = json.Unmarshal(rr.Body.Bytes(), &detail)
	if detail.Status != "resuelto" {
		t.Fatalf("status not updated: %q", detail.Status)
	}
	if detail.Title != "Sin internet en domicilio" {
		t.Fatalf("partial PATCH FAILED: title was clobbered to %q", detail.Title)
	}
	if detail.CustomerID != "C-55" || detail.Category != "averia" {
		t.Fatalf("partial PATCH FAILED: columns lost: %+v", detail)
	}

	// Idempotent replay: same key returns the stored response, header set.
	rr2 := httptest.NewRecorder()
	req2 := httptest.NewRequest(http.MethodPatch, "/v1/tickets/T-1024", bytes.NewReader(patchJSON))
	req2.Header.Set("Authorization", "Bearer "+access)
	req2.Header.Set("Idempotency-Key", "patch-key-1")
	router.ServeHTTP(rr2, req2)
	if rr2.Code != http.StatusOK || rr2.Header().Get("Idempotent-Replayed") != "true" {
		t.Fatalf("expected idempotent replay, got code=%d header=%q", rr2.Code, rr2.Header().Get("Idempotent-Replayed"))
	}

	// Add a comment, then GET detail and confirm it shows up.
	cBody, _ := json.Marshal(map[string]any{"body": "Reparado en sitio", "isInternal": false})
	rrc := httptest.NewRecorder()
	reqc := httptest.NewRequest(http.MethodPost, "/v1/tickets/T-1024/comments", bytes.NewReader(cBody))
	reqc.Header.Set("Authorization", "Bearer "+access)
	reqc.Header.Set("Idempotency-Key", "comment-key-1")
	router.ServeHTTP(rrc, reqc)
	if rrc.Code != http.StatusCreated {
		t.Fatalf("comment status = %d, body=%s", rrc.Code, rrc.Body.String())
	}

	// Sprint 4: the comment should have been queued for v5 ingestion.
	if n, _ := db.Ingest.CountByStatus(ctx, "pending"); n < 1 {
		t.Fatalf("expected comment to enqueue an ingest event, pending=%d", n)
	}

	rrd := httptest.NewRecorder()
	reqd := httptest.NewRequest(http.MethodGet, "/v1/tickets/T-1024", nil)
	reqd.Header.Set("Authorization", "Bearer "+access)
	router.ServeHTTP(rrd, reqd)
	var detail2 ticketDetailDTO
	_ = json.Unmarshal(rrd.Body.Bytes(), &detail2)
	if len(detail2.Comments) != 1 || detail2.Comments[0].Body != "Reparado en sitio" {
		t.Fatalf("comment not visible in detail: %+v", detail2.Comments)
	}
}

// loginForToken logs in via the router and returns the access token.
func loginForToken(t *testing.T, router http.Handler) string {
	t.Helper()
	loginBody, _ := json.Marshal(map[string]string{"email": "tecnico@isp.com", "password": "secret", "tenantId": "isp-norte"})
	rr := httptest.NewRecorder()
	router.ServeHTTP(rr, httptest.NewRequest(http.MethodPost, "/v1/auth/login", bytes.NewReader(loginBody)))
	if rr.Code != http.StatusOK {
		t.Fatalf("login status = %d, body=%s", rr.Code, rr.Body.String())
	}
	var login loginResponse
	_ = json.Unmarshal(rr.Body.Bytes(), &login)
	if login.AccessToken == "" {
		t.Fatal("no access token")
	}
	return login.AccessToken
}
