// Command mockv4 is a standalone, in-memory mock of the UPICO v4 ERP used for
// local development and verification of the BFF. It implements just enough of
// the v4 contract for Sprints 0–1: login (sets upico_session), tickets list,
// single-ticket GET, PATCH (modelled as a FULL OVERWRITE, exactly like real v4),
// comments, and a test-only affordance to expire all cookies (to exercise
// transparent re-login). It is NOT part of real v4.
package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"strings"
	"sync"
)

// Hardcoded test technician.
const (
	testEmail    = "tecnico@isp.com"
	testPassword = "secret"
	testUserID   = "u-1"
	testName     = "Juan Pérez"
)

// writableCols are the columns v4's PATCH overwrites. The mock reproduces the
// documented gotcha: PATCH replaces EVERY one of these from the request body,
// so anything the caller omits is wiped. This is what forces the BFF to
// read-modify-write.
var writableCols = []string{
	"customer_id", "service_id", "assigned_to", "title", "description",
	"category", "priority", "status", "scheduled_date",
}

type mock struct {
	mu       sync.Mutex
	cookies  map[string]bool                   // valid upico_session values
	tickets  map[string]map[string]any         // id -> ticket object
	comments map[string][]map[string]any       // ticket id -> comments
	commentN int
}

func newMock() *mock {
	m := &mock{
		cookies:  make(map[string]bool),
		tickets:  make(map[string]map[string]any),
		comments: make(map[string][]map[string]any),
	}
	for _, t := range seedTickets() {
		m.tickets[t["id"].(string)] = t
	}
	return m
}

func main() {
	addr := os.Getenv("MOCKV4_ADDR")
	if addr == "" {
		addr = ":8081"
	}

	m := newMock()
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/login", m.handleLogin)
	mux.HandleFunc("/api/v1/tickets", m.handleTicketsList)  // exact: list
	mux.HandleFunc("/api/v1/tickets/", m.handleTicketByID)  // prefix: /{id}[/comments]
	mux.HandleFunc("/__admin/expire", m.handleExpire)       // test affordance, not real v4
	mux.HandleFunc("/healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"status":"ok"}`))
	})

	log.Printf("mockv4 listening on %s", addr)
	if err := http.ListenAndServe(addr, mux); err != nil {
		log.Fatalf("mockv4: %v", err)
	}
}

func randCookie() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func (m *mock) handleLogin(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	tenant := r.Header.Get("X-Tenant-ID")
	if tenant == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "X-Tenant-ID required"})
		return
	}

	var body struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	_ = json.NewDecoder(r.Body).Decode(&body)

	if body.Email != testEmail || body.Password != testPassword {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid credentials"})
		return
	}

	cookie := randCookie()
	m.mu.Lock()
	m.cookies[cookie] = true
	m.mu.Unlock()

	http.SetCookie(w, &http.Cookie{
		Name:     "upico_session",
		Value:    cookie,
		Path:     "/",
		HttpOnly: true,
	})
	// Documented assumption: v4 login returns userId in the body.
	writeJSON(w, http.StatusOK, map[string]string{
		"userId":   testUserID,
		"name":     testName,
		"email":    testEmail,
		"tenantId": tenant,
	})
}

// authed checks tenant + a valid session cookie, the way every v4 endpoint does.
func (m *mock) authed(w http.ResponseWriter, r *http.Request) bool {
	if r.Header.Get("X-Tenant-ID") == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "X-Tenant-ID required"})
		return false
	}
	ck, err := r.Cookie("upico_session")
	if err != nil || !m.valid(ck.Value) {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "session expired"})
		return false
	}
	return true
}

func (m *mock) handleTicketsList(w http.ResponseWriter, r *http.Request) {
	if !m.authed(w, r) {
		return
	}
	assignedTo := r.URL.Query().Get("assignedTo")

	m.mu.Lock()
	defer m.mu.Unlock()
	var filtered []map[string]any
	for _, t := range m.tickets {
		if assignedTo == "" || t["assigned_to"] == assignedTo {
			filtered = append(filtered, t)
		}
	}
	if filtered == nil {
		filtered = []map[string]any{}
	}
	// Documented envelope: v4 wraps the array under "data" with pagination.
	writeJSON(w, http.StatusOK, map[string]any{
		"data":  filtered,
		"page":  1,
		"limit": 20,
		"total": len(filtered),
	})
}

// handleTicketByID routes /api/v1/tickets/{id} and /api/v1/tickets/{id}/comments.
func (m *mock) handleTicketByID(w http.ResponseWriter, r *http.Request) {
	if !m.authed(w, r) {
		return
	}
	rest := strings.TrimPrefix(r.URL.Path, "/api/v1/tickets/")
	rest = strings.Trim(rest, "/")
	parts := strings.Split(rest, "/")
	id := parts[0]
	if id == "" {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "not found"})
		return
	}

	// /{id}/comments
	if len(parts) == 2 && parts[1] == "comments" {
		m.handleComments(w, r, id)
		return
	}

	switch r.Method {
	case http.MethodGet:
		m.getTicket(w, id)
	case http.MethodPatch:
		m.patchTicket(w, r, id)
	default:
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
	}
}

func (m *mock) getTicket(w http.ResponseWriter, id string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	t, ok := m.tickets[id]
	if !ok {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "ticket not found"})
		return
	}
	out := cloneMap(t)
	out["comments"] = appendComments(m.comments[id])
	writeJSON(w, http.StatusOK, map[string]any{"data": out})
}

// patchTicket models v4's FULL-OVERWRITE PATCH: every writable column is taken
// from the request body. A caller that sends only {"status":...} therefore
// BLANKS title/customer/etc. — which is precisely what the BFF's
// read-modify-write must prevent.
func (m *mock) patchTicket(w http.ResponseWriter, r *http.Request, id string) {
	var body map[string]any
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "bad body"})
		return
	}

	m.mu.Lock()
	defer m.mu.Unlock()
	t, ok := m.tickets[id]
	if !ok {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "ticket not found"})
		return
	}

	// Full overwrite: replace every writable column with the body's value
	// (missing -> empty), exactly like the documented v4 UPDATE statement.
	for _, col := range writableCols {
		if v, present := body[col]; present {
			t[col] = v
		} else {
			t[col] = ""
		}
	}
	// resolved_at is set by v4 itself the moment status becomes "resuelto".
	if t["status"] == "resuelto" && str(t, "resolved_at") == "" {
		t["resolved_at"] = "2026-06-02T15:00:00Z"
	}
	m.tickets[id] = t

	out := cloneMap(t)
	out["comments"] = appendComments(m.comments[id])
	writeJSON(w, http.StatusOK, map[string]any{"data": out})
}

func (m *mock) handleComments(w http.ResponseWriter, r *http.Request, id string) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	var body struct {
		Body       string `json:"body"`
		IsInternal bool   `json:"is_internal"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "bad body"})
		return
	}

	m.mu.Lock()
	defer m.mu.Unlock()
	if _, ok := m.tickets[id]; !ok {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "ticket not found"})
		return
	}
	m.commentN++
	c := map[string]any{
		"id":          fmt.Sprintf("CM-%d", m.commentN),
		"body":        body.Body,
		"is_internal": body.IsInternal,
		"author_id":   testUserID,
		"author_name": testName,
		"created_at":  "2026-06-02T16:00:00Z",
	}
	m.comments[id] = append(m.comments[id], c)
	writeJSON(w, http.StatusCreated, map[string]any{"data": c})
}

// handleExpire invalidates ALL issued cookies. Test affordance only — real v4
// has no such endpoint. Lets a test force a 401 and verify transparent
// re-login.
func (m *mock) handleExpire(w http.ResponseWriter, _ *http.Request) {
	m.mu.Lock()
	m.cookies = make(map[string]bool)
	m.mu.Unlock()
	writeJSON(w, http.StatusOK, map[string]string{"status": "all sessions expired"})
}

func (m *mock) valid(cookie string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.cookies[cookie]
}

func cloneMap(in map[string]any) map[string]any {
	out := make(map[string]any, len(in))
	for k, v := range in {
		out[k] = v
	}
	return out
}

func appendComments(cs []map[string]any) []map[string]any {
	if cs == nil {
		return []map[string]any{}
	}
	out := make([]map[string]any, len(cs))
	copy(out, cs)
	return out
}

func str(m map[string]any, key string) string {
	if v, ok := m[key].(string); ok {
		return v
	}
	return ""
}

func seedTickets() []map[string]any {
	return []map[string]any{
		{
			"id":             "T-1024",
			"title":          "Sin internet en domicilio",
			"description":    "Cliente reporta corte total del servicio",
			"status":         "abierto",
			"category":       "averia",
			"priority":       "alta",
			"assigned_to":    testUserID,
			"customer_id":    "C-55",
			"customer_name":  "Ana Gómez",
			"service_id":     "S-9",
			"scheduled_date": "2026-06-03T13:00:00Z",
			"resolved_at":    "",
			"created_at":     "2026-06-02T09:00:00Z",
		},
		{
			"id":             "T-1025",
			"title":          "Instalación nueva",
			"description":    "Alta de servicio fibra 300Mb",
			"status":         "en_progreso",
			"category":       "instalacion",
			"priority":       "media",
			"assigned_to":    testUserID,
			"customer_id":    "C-77",
			"customer_name":  "Carlos Ruiz",
			"service_id":     "S-12",
			"scheduled_date": "2026-06-04T10:30:00Z",
			"resolved_at":    "",
			"created_at":     "2026-06-02T08:15:00Z",
		},
		{
			// Assigned to someone else — must be filtered out by assignedTo.
			"id":            "T-2000",
			"title":         "Reclamo facturación",
			"status":        "abierto",
			"category":      "reclamo",
			"priority":      "baja",
			"assigned_to":   "u-99",
			"customer_id":   "C-10",
			"customer_name": "Otro Cliente",
			"created_at":    "2026-06-01T12:00:00Z",
		},
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}
