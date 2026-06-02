package storage

import (
	"bytes"
	"io"
	"strings"
	"testing"
)

func TestDiskStoreSaveOpenDelete(t *testing.T) {
	dir := t.TempDir()
	s, err := NewDiskStore(dir)
	if err != nil {
		t.Fatalf("NewDiskStore: %v", err)
	}

	data := []byte("hello bytes")
	key, size, err := s.Save("tenant-1", "T-1024", "photo-1", ".jpg", bytes.NewReader(data))
	if err != nil {
		t.Fatalf("Save: %v", err)
	}
	if size != int64(len(data)) {
		t.Fatalf("size = %d, want %d", size, len(data))
	}
	if strings.Contains(key, "\\") {
		t.Fatalf("key should use forward slashes, got %q", key)
	}

	rc, err := s.Open(key)
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	got, _ := io.ReadAll(rc)
	_ = rc.Close()
	if !bytes.Equal(got, data) {
		t.Fatalf("round-trip mismatch: %q", got)
	}

	if err := s.Delete(key); err != nil {
		t.Fatalf("Delete: %v", err)
	}
	if _, err := s.Open(key); err == nil {
		t.Fatal("expected Open to fail after Delete")
	}
}

func TestDiskStoreRejectsTraversal(t *testing.T) {
	s, _ := NewDiskStore(t.TempDir())
	// A key trying to escape the root must be rejected, not served.
	if _, err := s.Open("../../etc/passwd"); err == nil {
		t.Fatal("expected traversal key to be rejected")
	}
}

func TestSafeStripsSeparators(t *testing.T) {
	if got := safe("../../evil/../x"); strings.ContainsAny(got, "/\\") || strings.Contains(got, "..") {
		t.Fatalf("safe did not sanitize: %q", got)
	}
}
