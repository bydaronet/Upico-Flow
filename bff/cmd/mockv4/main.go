// Command mockv4 is a standalone, in-memory mock of the UPICO v4 ERP used for
// local development and verification of the BFF. It implements just enough of
// the v4 contract for Sprint 0: login (sets upico_session), tickets list, and a
// test-only affordance to expire all cookies (to exercise transparent
// re-login). It is NOT part of real v4.
package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"log"
	"net/http"
	"os"
	"sync"
)

// Hardcoded test technician.
const (
	testEmail    = "tecnico@isp.com"
	testPassword = "secret"
	testUserID   = "u-1"
	testName     = "Juan Pérez"
)

type mock struct {
	mu      sync.Mutex
	cookies map[string]bool // valid upico_session values
}

func newMock() *mock { return &mock{cookies: make(map[string]bool)} }

func main() {
	addr := os.Getenv("MOCKV4_ADDR")
	if addr == "" {
		addr = ":8081"
	}

	m := newMock()
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/login", m.handleLogin)
	mux.HandleFunc("/api/v1/tickets", m.handleTickets)
	mux.HandleFunc("/__admin/expire", m.handleExpire) // test affordance, not real v4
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

func (m *mock) handleTickets(w http.ResponseWriter, r *http.Request) {
	if r.Header.Get("X-Tenant-ID") == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "X-Tenant-ID required"})
		return
	}
	ck, err := r.Cookie("upico_session")
	if err != nil || !m.valid(ck.Value) {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "session expired"})
		return
	}

	assignedTo := r.URL.Query().Get("assignedTo")
	all := sampleTickets()
	var filtered []map[string]any
	for _, t := range all {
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

func sampleTickets() []map[string]any {
	return []map[string]any{
		{
			"id":            "T-1024",
			"title":         "Sin internet en domicilio",
			"description":   "Cliente reporta corte total del servicio",
			"status":        "abierto",
			"category":      "averia",
			"priority":      "alta",
			"assigned_to":   testUserID,
			"customer_id":   "C-55",
			"customer_name": "Ana Gómez",
			"service_id":    "S-9",
			"scheduled_date": "2026-06-03T13:00:00Z",
			"created_at":     "2026-06-02T09:00:00Z",
		},
		{
			"id":            "T-1025",
			"title":         "Instalación nueva",
			"description":   "Alta de servicio fibra 300Mb",
			"status":        "en_progreso",
			"category":      "instalacion",
			"priority":      "media",
			"assigned_to":   testUserID,
			"customer_id":   "C-77",
			"customer_name": "Carlos Ruiz",
			"service_id":    "S-12",
			"scheduled_date": "2026-06-04T10:30:00Z",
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
			"created_at":     "2026-06-01T12:00:00Z",
		},
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}
