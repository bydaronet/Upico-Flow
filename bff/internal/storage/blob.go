// Package storage is a tiny content store for binary attachments (Sprint 2
// photos) that v4 doesn't hold. It writes to the local filesystem under a
// configured root, namespaced by tenant and ticket. The DB row keeps the
// storage key; the bytes live here.
//
// This is intentionally a filesystem implementation behind a small interface so
// it can be swapped for S3/GCS later without touching the handlers.
package storage

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
)

// BlobStore persists and retrieves attachment bytes by an opaque key.
type BlobStore interface {
	// Save streams r into a new object and returns its storage key.
	Save(tenantID, ticketID, id, ext string, r io.Reader) (key string, size int64, err error)
	// Open returns a reader for the object at key (caller closes it).
	Open(key string) (io.ReadCloser, error)
	// Delete removes the object (best-effort).
	Delete(key string) error
}

// DiskStore is a filesystem-backed BlobStore rooted at Dir.
type DiskStore struct {
	Dir string
}

// NewDiskStore ensures the root exists and returns a store.
func NewDiskStore(dir string) (*DiskStore, error) {
	if dir == "" {
		dir = "uploads"
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, fmt.Errorf("storage: create dir: %w", err)
	}
	return &DiskStore{Dir: dir}, nil
}

// Save writes the object under <dir>/<tenant>/<ticket>/<id><ext>.
func (d *DiskStore) Save(tenantID, ticketID, id, ext string, r io.Reader) (string, int64, error) {
	rel := filepath.Join(safe(tenantID), safe(ticketID), safe(id)+ext)
	abs := filepath.Join(d.Dir, rel)
	if err := os.MkdirAll(filepath.Dir(abs), 0o755); err != nil {
		return "", 0, fmt.Errorf("storage: mkdir: %w", err)
	}
	f, err := os.Create(abs)
	if err != nil {
		return "", 0, fmt.Errorf("storage: create file: %w", err)
	}
	defer f.Close()
	n, err := io.Copy(f, r)
	if err != nil {
		_ = os.Remove(abs)
		return "", 0, fmt.Errorf("storage: write file: %w", err)
	}
	// Store a forward-slash key so it's portable across OSes.
	return filepath.ToSlash(rel), n, nil
}

// Open returns a reader for the stored object.
func (d *DiskStore) Open(key string) (io.ReadCloser, error) {
	abs, err := d.resolve(key)
	if err != nil {
		return nil, err
	}
	return os.Open(abs)
}

// Delete removes the stored object (ignores "not found").
func (d *DiskStore) Delete(key string) error {
	abs, err := d.resolve(key)
	if err != nil {
		return err
	}
	if err := os.Remove(abs); err != nil && !os.IsNotExist(err) {
		return err
	}
	return nil
}

// resolve maps a storage key to an absolute path, rejecting traversal.
func (d *DiskStore) resolve(key string) (string, error) {
	clean := filepath.Clean(filepath.FromSlash(key))
	if strings.HasPrefix(clean, "..") || filepath.IsAbs(clean) {
		return "", fmt.Errorf("storage: invalid key %q", key)
	}
	abs := filepath.Join(d.Dir, clean)
	// Defense in depth: ensure the resolved path stays under Dir.
	root, _ := filepath.Abs(d.Dir)
	full, _ := filepath.Abs(abs)
	if !strings.HasPrefix(full, root) {
		return "", fmt.Errorf("storage: key escapes root")
	}
	return abs, nil
}

// safe strips path separators and traversal from a path segment.
func safe(s string) string {
	s = strings.ReplaceAll(s, "..", "")
	s = strings.ReplaceAll(s, "/", "_")
	s = strings.ReplaceAll(s, "\\", "_")
	if s == "" {
		return "_"
	}
	return s
}
