package auth

import (
	"testing"
	"time"
)

func TestIssueVerify(t *testing.T) {
	m := NewJWTManager([]byte("test-secret-0123456789"), 15*time.Minute)
	tok, ttl, err := m.Issue("user-123", "isp-norte")
	if err != nil {
		t.Fatalf("Issue: %v", err)
	}
	if ttl != 15*time.Minute {
		t.Fatalf("ttl = %v, want 15m", ttl)
	}
	claims, err := m.Verify(tok)
	if err != nil {
		t.Fatalf("Verify: %v", err)
	}
	if claims.Subject != "user-123" {
		t.Fatalf("sub = %q, want user-123", claims.Subject)
	}
	if claims.Tenant != "isp-norte" {
		t.Fatalf("tenant = %q, want isp-norte", claims.Tenant)
	}
}

func TestVerifyExpired(t *testing.T) {
	m := NewJWTManager([]byte("test-secret-0123456789"), time.Minute)
	// Force issuance in the past so the token is already expired.
	m.now = func() time.Time { return time.Now().Add(-2 * time.Hour) }
	tok, _, err := m.Issue("u", "t")
	if err != nil {
		t.Fatalf("Issue: %v", err)
	}
	m.now = time.Now
	if _, err := m.Verify(tok); err == nil {
		t.Fatal("expected expired token to fail verification")
	}
}

func TestVerifyWrongSecret(t *testing.T) {
	m1 := NewJWTManager([]byte("secret-one-0123456789"), time.Minute)
	m2 := NewJWTManager([]byte("secret-two-0123456789"), time.Minute)
	tok, _, _ := m1.Issue("u", "t")
	if _, err := m2.Verify(tok); err == nil {
		t.Fatal("expected verification failure with wrong secret")
	}
}

func TestVerifyGarbage(t *testing.T) {
	m := NewJWTManager([]byte("test-secret-0123456789"), time.Minute)
	if _, err := m.Verify("not.a.jwt"); err == nil {
		t.Fatal("expected error for garbage token")
	}
}
