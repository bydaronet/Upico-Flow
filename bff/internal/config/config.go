// Package config loads and validates BFF configuration from environment
// variables. No third-party config library is used by design (rule: keep deps
// lean); everything comes from os.Getenv with small typed helpers.
package config

import (
	"encoding/base64"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

// Config holds all runtime configuration for the BFF.
type Config struct {
	// HTTPAddr is the listen address for the BFF HTTP server, e.g. ":8080".
	HTTPAddr string
	// DatabaseURL is the Postgres connection string (pgx DSN / URL form).
	DatabaseURL string
	// JWTSecret is the HS256 signing secret for access tokens.
	JWTSecret []byte
	// AccessTokenTTL is the lifetime of issued access JWTs.
	AccessTokenTTL time.Duration
	// RefreshTokenTTL is the lifetime of issued refresh tokens.
	RefreshTokenTTL time.Duration
	// CredKey is the 32-byte AES-256 key used to encrypt v4 passwords at rest.
	CredKey []byte
	// UpicoV4BaseURL is the base URL of the UPICO v4 ERP, e.g. http://mockv4:8081.
	UpicoV4BaseURL string
	// V4SessionTTL is the assumed lifetime of a v4 upico_session cookie when v4
	// does not provide an explicit expiry.
	V4SessionTTL time.Duration
	// UploadDir is the filesystem root for ticket photo attachments (Sprint 2).
	UploadDir string
	// MaxUploadBytes caps a single photo upload.
	MaxUploadBytes int64
	// V5BaseURL is the base URL of the v5 Company Brain ingest API (Sprint 4).
	// Empty disables ingestion (events queue until configured).
	V5BaseURL string
	// V5APIKey is the bearer key for v5 ingestion (optional).
	V5APIKey string
	// V5IngestPath is the ingest endpoint path on v5.
	V5IngestPath string
	// V5IngestInterval is how often the ingest worker drains pending events.
	V5IngestInterval time.Duration
	// CORSAllowedOrigins is the comma-separated allow-list for the web app
	// (Flutter Web). "*" (default) allows any origin — fine for dev.
	CORSAllowedOrigins string
}

// Load reads configuration from the environment and validates it. It returns a
// descriptive error listing every missing/invalid variable so misconfiguration
// is obvious at startup.
func Load() (*Config, error) {
	var errs []string

	httpAddr := getDefault("BFF_HTTP_ADDR", ":8080")

	dbURL := os.Getenv("DATABASE_URL")
	if dbURL == "" {
		errs = append(errs, "DATABASE_URL is required")
	}

	jwtSecret := os.Getenv("JWT_SECRET")
	if len(jwtSecret) < 16 {
		errs = append(errs, "JWT_SECRET is required and must be at least 16 bytes")
	}

	accessTTL, err := parseDurationDefault("ACCESS_TOKEN_TTL", 15*time.Minute)
	if err != nil {
		errs = append(errs, fmt.Sprintf("ACCESS_TOKEN_TTL: %v", err))
	}

	refreshTTL, err := parseDurationDefault("REFRESH_TOKEN_TTL", 720*time.Hour)
	if err != nil {
		errs = append(errs, fmt.Sprintf("REFRESH_TOKEN_TTL: %v", err))
	}

	var credKey []byte
	rawKey := os.Getenv("BFF_CRED_KEY")
	if rawKey == "" {
		errs = append(errs, "BFF_CRED_KEY is required (base64 of 32 bytes)")
	} else {
		credKey, err = base64.StdEncoding.DecodeString(strings.TrimSpace(rawKey))
		if err != nil {
			errs = append(errs, fmt.Sprintf("BFF_CRED_KEY must be valid base64: %v", err))
		} else if len(credKey) != 32 {
			errs = append(errs, fmt.Sprintf("BFF_CRED_KEY must decode to exactly 32 bytes, got %d", len(credKey)))
		}
	}

	v4BaseURL := os.Getenv("UPICO_V4_BASE_URL")
	if v4BaseURL == "" {
		errs = append(errs, "UPICO_V4_BASE_URL is required")
	}
	v4BaseURL = strings.TrimRight(v4BaseURL, "/")

	v4SessionTTL, err := parseDurationDefault("V4_SESSION_TTL", 24*time.Hour)
	if err != nil {
		errs = append(errs, fmt.Sprintf("V4_SESSION_TTL: %v", err))
	}

	uploadDir := getDefault("UPLOAD_DIR", "uploads")
	maxUpload := parseInt64Default("MAX_UPLOAD_BYTES", 10*1024*1024) // 10 MiB

	v5BaseURL := strings.TrimRight(os.Getenv("V5_BASE_URL"), "/")
	v5APIKey := os.Getenv("V5_API_KEY")
	v5Path := getDefault("V5_INGEST_PATH", "/api/v1/ingest")
	v5Interval, err := parseDurationDefault("V5_INGEST_INTERVAL", 30*time.Second)
	if err != nil {
		errs = append(errs, fmt.Sprintf("V5_INGEST_INTERVAL: %v", err))
	}

	corsOrigins := getDefault("CORS_ALLOWED_ORIGINS", "*")

	if len(errs) > 0 {
		return nil, fmt.Errorf("invalid configuration:\n  - %s", strings.Join(errs, "\n  - "))
	}

	return &Config{
		HTTPAddr:        httpAddr,
		DatabaseURL:     dbURL,
		JWTSecret:       []byte(jwtSecret),
		AccessTokenTTL:  accessTTL,
		RefreshTokenTTL: refreshTTL,
		CredKey:         credKey,
		UpicoV4BaseURL:  v4BaseURL,
		V4SessionTTL:    v4SessionTTL,
		UploadDir:        uploadDir,
		MaxUploadBytes:   maxUpload,
		V5BaseURL:        v5BaseURL,
		V5APIKey:         v5APIKey,
		V5IngestPath:       v5Path,
		V5IngestInterval:   v5Interval,
		CORSAllowedOrigins: corsOrigins,
	}, nil
}

func parseInt64Default(key string, def int64) int64 {
	v := os.Getenv(key)
	if v == "" {
		return def
	}
	n, err := strconv.ParseInt(v, 10, 64)
	if err != nil || n <= 0 {
		return def
	}
	return n
}

func getDefault(key, def string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return def
}

func parseDurationDefault(key string, def time.Duration) (time.Duration, error) {
	v := os.Getenv(key)
	if v == "" {
		return def, nil
	}
	d, err := time.ParseDuration(v)
	if err != nil {
		return 0, fmt.Errorf("invalid duration %q", v)
	}
	return d, nil
}
