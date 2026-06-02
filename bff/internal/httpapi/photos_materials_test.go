package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"os"
	"testing"
	"time"

	"github.com/bydaronet/upico-flow/bff/internal/auth"
	"github.com/bydaronet/upico-flow/bff/internal/crypto"
	"github.com/bydaronet/upico-flow/bff/internal/session"
	"github.com/bydaronet/upico-flow/bff/internal/storage"
	"github.com/bydaronet/upico-flow/bff/internal/store"
	"github.com/bydaronet/upico-flow/bff/internal/upico"
)

// 1x1 transparent PNG.
var tinyPNG = []byte{
	0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
	0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
	0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
	0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
	0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
	0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
}

func setupRouterWithBlob(t *testing.T) (http.Handler, string) {
	t.Helper()
	dbURL := os.Getenv("TEST_DATABASE_URL")
	if dbURL == "" {
		t.Skip("set TEST_DATABASE_URL to run the photos/materials test")
	}
	ctx := context.Background()
	db, err := store.New(ctx, dbURL)
	if err != nil {
		t.Fatalf("store.New: %v", err)
	}
	t.Cleanup(db.Close)
	if err := store.Migrate(ctx, db); err != nil {
		t.Fatalf("migrate: %v", err)
	}

	v4 := newStatefulMockV4(t)
	t.Cleanup(v4.Close)

	blob, err := storage.NewDiskStore(t.TempDir())
	if err != nil {
		t.Fatalf("blob: %v", err)
	}
	cipher, _ := crypto.New(make([]byte, 32))
	v4Client := upico.NewClient(v4.URL, v4.Client(), nil, time.Hour)
	sessMgr := session.NewManager(db.Users, db.V4Sessions, cipher, v4Client.Login)
	v4Client.SetProvider(sessMgr)
	router := NewRouter(Deps{
		Store:          db,
		Cipher:         cipher,
		JWT:            auth.NewJWTManager([]byte("test-secret-0123456789"), 15*time.Minute),
		Refresh:        auth.NewRefreshManager(db.RefreshTokens, 720*time.Hour),
		Upico:          v4Client,
		Blob:           blob,
		MaxUploadBytes: 5 * 1024 * 1024,
	})
	return router, loginForToken(t, router)
}

func TestPhotoUploadListAndFetch(t *testing.T) {
	router, access := setupRouterWithBlob(t)

	// Build a multipart body with a PNG file + caption + kind.
	var body bytes.Buffer
	mw := multipart.NewWriter(&body)
	hdr := make(textproto.MIMEHeader)
	hdr.Set("Content-Disposition", `form-data; name="file"; filename="cierre.png"`)
	hdr.Set("Content-Type", "image/png")
	part, _ := mw.CreatePart(hdr)
	_, _ = part.Write(tinyPNG)
	_ = mw.WriteField("kind", "cierre")
	_ = mw.WriteField("caption", "Trabajo terminado")
	_ = mw.Close()

	req := httptest.NewRequest(http.MethodPost, "/v1/tickets/T-1024/photos", &body)
	req.Header.Set("Authorization", "Bearer "+access)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	req.Header.Set("Idempotency-Key", "photo-key-1")
	rr := httptest.NewRecorder()
	router.ServeHTTP(rr, req)
	if rr.Code != http.StatusCreated {
		t.Fatalf("upload status = %d, body=%s", rr.Code, rr.Body.String())
	}
	var photo photoDTO
	_ = json.Unmarshal(rr.Body.Bytes(), &photo)
	if photo.ID == "" || photo.Kind != "cierre" || photo.SizeBytes != int64(len(tinyPNG)) {
		t.Fatalf("unexpected photo dto: %+v", photo)
	}
	if photo.URL != "/v1/photos/"+photo.ID {
		t.Fatalf("bad url: %s", photo.URL)
	}

	// Fetch the bytes back.
	greq := httptest.NewRequest(http.MethodGet, photo.URL, nil)
	greq.Header.Set("Authorization", "Bearer "+access)
	grr := httptest.NewRecorder()
	router.ServeHTTP(grr, greq)
	if grr.Code != http.StatusOK {
		t.Fatalf("get photo status = %d", grr.Code)
	}
	if !bytes.Equal(grr.Body.Bytes(), tinyPNG) {
		t.Fatalf("photo bytes mismatch: got %d bytes", grr.Body.Len())
	}
	if ct := grr.Header().Get("Content-Type"); ct != "image/png" {
		t.Fatalf("content-type = %q", ct)
	}

	// List shows exactly one.
	lreq := httptest.NewRequest(http.MethodGet, "/v1/tickets/T-1024/photos", nil)
	lreq.Header.Set("Authorization", "Bearer "+access)
	lrr := httptest.NewRecorder()
	router.ServeHTTP(lrr, lreq)
	var list struct {
		Items []photoDTO `json:"items"`
	}
	_ = json.Unmarshal(lrr.Body.Bytes(), &list)
	if len(list.Items) != 1 {
		t.Fatalf("expected 1 photo, got %d", len(list.Items))
	}
}

func TestMaterialAddListAndIdempotency(t *testing.T) {
	router, access := setupRouterWithBlob(t)

	qty := 3.5
	add := func(key string) *httptest.ResponseRecorder {
		mb, _ := json.Marshal(map[string]any{"sku": "RJ45", "name": "Conector RJ45", "quantity": qty, "unit": "u"})
		req := httptest.NewRequest(http.MethodPost, "/v1/tickets/T-1024/materials", bytes.NewReader(mb))
		req.Header.Set("Authorization", "Bearer "+access)
		req.Header.Set("Idempotency-Key", key)
		rr := httptest.NewRecorder()
		router.ServeHTTP(rr, req)
		return rr
	}

	rr := add("mat-key-1")
	if rr.Code != http.StatusCreated {
		t.Fatalf("add material status = %d, body=%s", rr.Code, rr.Body.String())
	}
	var m materialDTO
	_ = json.Unmarshal(rr.Body.Bytes(), &m)
	if m.Name != "Conector RJ45" || m.Quantity != qty {
		t.Fatalf("unexpected material: %+v", m)
	}

	// Same idempotency key → replay, NOT a second insert.
	rr2 := add("mat-key-1")
	if rr2.Header().Get("Idempotent-Replayed") != "true" {
		t.Fatalf("expected idempotent replay")
	}

	lreq := httptest.NewRequest(http.MethodGet, "/v1/tickets/T-1024/materials", nil)
	lreq.Header.Set("Authorization", "Bearer "+access)
	lrr := httptest.NewRecorder()
	router.ServeHTTP(lrr, lreq)
	var list struct {
		Items []materialDTO `json:"items"`
	}
	_ = json.Unmarshal(lrr.Body.Bytes(), &list)
	if len(list.Items) != 1 {
		t.Fatalf("idempotency failed: expected 1 material, got %d", len(list.Items))
	}
}
