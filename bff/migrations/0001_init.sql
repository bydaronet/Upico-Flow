-- 0001_init.sql — initial schema for the Upico-Flow BFF (Sprint 0).
-- pgcrypto provides gen_random_uuid().
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- Tracks which migrations have been applied (the runner reads this).
CREATE TABLE IF NOT EXISTS schema_migrations (
    version    text PRIMARY KEY,
    applied_at timestamptz NOT NULL DEFAULT now()
);

-- Each technician is their own v4 user (Identity Option A). We store the v4
-- password encrypted at rest (AES-256-GCM) so the BFF can transparently
-- re-login to v4 when the upico_session cookie (~24h) expires.
CREATE TABLE IF NOT EXISTS users (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id         text NOT NULL,
    v4_user_id        text NOT NULL,
    email             text NOT NULL,
    name              text,
    v4_password_enc   bytea NOT NULL,
    v4_password_nonce bytea NOT NULL,
    created_at        timestamptz NOT NULL DEFAULT now(),
    updated_at        timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, email)
);

-- The current v4 session cookie for a user (one per user).
CREATE TABLE IF NOT EXISTS v4_sessions (
    user_id        uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    tenant_id      text NOT NULL,
    session_cookie text NOT NULL,
    expires_at     timestamptz,
    updated_at     timestamptz NOT NULL DEFAULT now()
);

-- Rotating refresh tokens. We store only the sha256 hash of the opaque token.
-- Rotation: on use, the old row gets revoked_at + replaced_by set; reuse of a
-- revoked token revokes the whole chain for that user (defense in depth).
CREATE TABLE IF NOT EXISTS refresh_tokens (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash  bytea NOT NULL,
    expires_at  timestamptz NOT NULL,
    revoked_at  timestamptz,
    replaced_by uuid,
    created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_refresh_tokens_token_hash ON refresh_tokens (token_hash);
CREATE INDEX IF NOT EXISTS idx_refresh_tokens_user_id ON refresh_tokens (user_id);
