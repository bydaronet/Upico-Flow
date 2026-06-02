package crypto

import (
	"bytes"
	"testing"
)

func newTestKey() []byte {
	k := make([]byte, 32)
	for i := range k {
		k[i] = byte(i)
	}
	return k
}

func TestRoundTrip(t *testing.T) {
	c, err := New(newTestKey())
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	plain := []byte("super-secret-v4-password")
	ct, nonce, err := c.Encrypt(plain)
	if err != nil {
		t.Fatalf("Encrypt: %v", err)
	}
	if bytes.Equal(ct, plain) {
		t.Fatal("ciphertext equals plaintext")
	}
	got, err := c.Decrypt(ct, nonce)
	if err != nil {
		t.Fatalf("Decrypt: %v", err)
	}
	if !bytes.Equal(got, plain) {
		t.Fatalf("round trip mismatch: got %q want %q", got, plain)
	}
}

func TestNonceIsRandom(t *testing.T) {
	c, _ := New(newTestKey())
	_, n1, _ := c.Encrypt([]byte("x"))
	_, n2, _ := c.Encrypt([]byte("x"))
	if bytes.Equal(n1, n2) {
		t.Fatal("expected distinct nonces across encryptions")
	}
}

func TestDecryptTampered(t *testing.T) {
	c, _ := New(newTestKey())
	ct, nonce, _ := c.Encrypt([]byte("payload"))
	ct[0] ^= 0xFF // tamper
	if _, err := c.Decrypt(ct, nonce); err == nil {
		t.Fatal("expected auth failure on tampered ciphertext")
	}
}

func TestBadKeySize(t *testing.T) {
	if _, err := New(make([]byte, 16)); err == nil {
		t.Fatal("expected error for 16-byte key")
	}
}
