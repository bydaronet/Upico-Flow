// Package crypto provides AES-256-GCM encryption used to store v4 credentials
// (the technician's v4 password) at rest. The key is 32 bytes (AES-256),
// supplied via config (BFF_CRED_KEY, base64 of 32 bytes).
//
// We persist the ciphertext and the per-message nonce separately (the DB has
// dedicated v4_password_enc / v4_password_nonce columns), so Encrypt returns
// the raw ciphertext (without the nonce prepended) plus the nonce.
package crypto

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"errors"
	"fmt"
	"io"
)

// ErrKeySize is returned when the provided key is not exactly 32 bytes.
var ErrKeySize = errors.New("crypto: key must be 32 bytes for AES-256")

// Cipher wraps an AES-256-GCM AEAD for encrypting/decrypting credentials.
type Cipher struct {
	aead cipher.AEAD
}

// New constructs a Cipher from a 32-byte key.
func New(key []byte) (*Cipher, error) {
	if len(key) != 32 {
		return nil, ErrKeySize
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, fmt.Errorf("crypto: new cipher: %w", err)
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return nil, fmt.Errorf("crypto: new gcm: %w", err)
	}
	return &Cipher{aead: aead}, nil
}

// Encrypt encrypts plaintext and returns (ciphertext, nonce). A fresh random
// nonce is generated for every call.
func (c *Cipher) Encrypt(plaintext []byte) (ciphertext, nonce []byte, err error) {
	nonce = make([]byte, c.aead.NonceSize())
	if _, err = io.ReadFull(rand.Reader, nonce); err != nil {
		return nil, nil, fmt.Errorf("crypto: generate nonce: %w", err)
	}
	// Seal with nil dst so the returned slice is exactly the ciphertext+tag,
	// keeping the nonce out of it (stored in its own column).
	ciphertext = c.aead.Seal(nil, nonce, plaintext, nil)
	return ciphertext, nonce, nil
}

// Decrypt reverses Encrypt given the stored ciphertext and nonce.
func (c *Cipher) Decrypt(ciphertext, nonce []byte) ([]byte, error) {
	if len(nonce) != c.aead.NonceSize() {
		return nil, fmt.Errorf("crypto: invalid nonce size %d", len(nonce))
	}
	plaintext, err := c.aead.Open(nil, nonce, ciphertext, nil)
	if err != nil {
		return nil, fmt.Errorf("crypto: decrypt: %w", err)
	}
	return plaintext, nil
}
