package httpapi

import (
	"io"
	"net/http"
	"path/filepath"
	"strings"

	"github.com/go-chi/chi/v5"

	"github.com/bydaronet/upico-flow/bff/internal/store"
)

// photoDTO is the camelCase photo metadata returned to the app. The bytes are
// fetched separately via `url`.
type photoDTO struct {
	ID          string `json:"id"`
	TicketID    string `json:"ticketId"`
	URL         string `json:"url"`
	ContentType string `json:"contentType"`
	SizeBytes   int64  `json:"sizeBytes"`
	Kind        string `json:"kind"`
	Caption     string `json:"caption"`
	CreatedAt   string `json:"createdAt"`
}

var validPhotoKinds = map[string]bool{
	"antes": true, "despues": true, "cierre": true, "general": true,
}

// allowedImageTypes maps an accepted upload content-type to its file extension.
var allowedImageTypes = map[string]string{
	"image/jpeg": ".jpg",
	"image/png":  ".png",
	"image/webp": ".webp",
	"image/heic": ".heic",
}

// handleUploadPhoto accepts a multipart photo (field "file") plus optional
// "caption" and "kind", stores the bytes in the blob store, and records the
// metadata row. The photo lives entirely in the BFF, linked to the v4 ticket by
// id. Idempotency-Key safe so the offline outbox can retry the upload.
func (s *Server) handleUploadPhoto(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := userIDFromCtx(ctx)
	tenant := tenantFromCtx(ctx)
	ticketID := chi.URLParam(r, "id")
	if ticketID == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "missing ticket id")
		return
	}

	key := r.Header.Get(idempotencyHeader)
	if s.replayMutation(w, r, userID, key) {
		return
	}

	if s.deps.Blob == nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "blob store not configured")
		return
	}

	// Cap the request body so a huge upload can't exhaust memory/disk.
	max := s.deps.MaxUploadBytes
	if max <= 0 {
		max = 10 * 1024 * 1024
	}
	r.Body = http.MaxBytesReader(w, r.Body, max+1024)
	if err := r.ParseMultipartForm(max + 1024); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "could not parse upload (too large?)")
		return
	}

	file, header, err := r.FormFile("file")
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "missing file field")
		return
	}
	defer file.Close()

	contentType := header.Header.Get("Content-Type")
	ext, ok := allowedImageTypes[contentType]
	if !ok {
		// Fall back to the filename extension if the client didn't set a type.
		ext = strings.ToLower(filepath.Ext(header.Filename))
		if !isAllowedExt(ext) {
			writeError(w, http.StatusBadRequest, "invalid_request", "unsupported image type")
			return
		}
		if contentType == "" {
			contentType = contentTypeForExt(ext)
		}
	}

	kind := r.FormValue("kind")
	if kind == "" {
		kind = "general"
	}
	if !validPhotoKinds[kind] {
		writeError(w, http.StatusBadRequest, "invalid_request", "invalid photo kind")
		return
	}
	caption := strings.TrimSpace(r.FormValue("caption"))

	// Generate the id up front so it doubles as the storage filename.
	photo := &store.Photo{
		TenantID:    tenant,
		UserID:      userID,
		TicketID:    ticketID,
		ContentType: contentType,
		Kind:        kind,
		Caption:     caption,
	}
	// Insert first to get the id, then save bytes under that id.
	created, err := s.deps.Store.Photos.Create(ctx, photo)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not record photo")
		return
	}

	storageKey, size, err := s.deps.Blob.Save(tenant, ticketID, created.ID, ext, io.LimitReader(file, max))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not store photo")
		return
	}
	// Persist the storage key + size now that the bytes are written.
	if err := s.deps.Store.Photos.SetStored(ctx, created.ID, storageKey, size); err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not finalize photo")
		return
	}
	created.StorageKey = storageKey
	created.SizeBytes = size

	s.finishMutation(w, r, userID, key, http.StatusCreated, photoToDTO(created))
}

// handleListPhotos returns the photo metadata for a ticket.
func (s *Server) handleListPhotos(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	tenant := tenantFromCtx(ctx)
	ticketID := chi.URLParam(r, "id")

	photos, err := s.deps.Store.Photos.ListByTicket(ctx, tenant, ticketID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not list photos")
		return
	}
	items := make([]photoDTO, 0, len(photos))
	for i := range photos {
		items = append(items, photoToDTO(&photos[i]))
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

// handleGetPhoto streams the raw photo bytes (auth + tenant scoped).
func (s *Server) handleGetPhoto(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	tenant := tenantFromCtx(ctx)
	photoID := chi.URLParam(r, "photoId")

	photo, err := s.deps.Store.Photos.Get(ctx, tenant, photoID)
	if err != nil {
		writeError(w, http.StatusNotFound, "not_found", "photo not found")
		return
	}
	rc, err := s.deps.Blob.Open(photo.StorageKey)
	if err != nil {
		writeError(w, http.StatusNotFound, "not_found", "photo bytes missing")
		return
	}
	defer rc.Close()

	w.Header().Set("Content-Type", photo.ContentType)
	w.Header().Set("Cache-Control", "private, max-age=86400")
	w.WriteHeader(http.StatusOK)
	_, _ = io.Copy(w, rc)
}

func photoToDTO(p *store.Photo) photoDTO {
	return photoDTO{
		ID:          p.ID,
		TicketID:    p.TicketID,
		URL:         "/v1/photos/" + p.ID,
		ContentType: p.ContentType,
		SizeBytes:   p.SizeBytes,
		Kind:        p.Kind,
		Caption:     p.Caption,
		CreatedAt:   p.CreatedAt.Format("2006-01-02T15:04:05Z07:00"),
	}
}

func isAllowedExt(ext string) bool {
	switch ext {
	case ".jpg", ".jpeg", ".png", ".webp", ".heic":
		return true
	}
	return false
}

func contentTypeForExt(ext string) string {
	switch ext {
	case ".jpg", ".jpeg":
		return "image/jpeg"
	case ".png":
		return "image/png"
	case ".webp":
		return "image/webp"
	case ".heic":
		return "image/heic"
	}
	return "application/octet-stream"
}
