-- 0004_jornada_geo.sql — jornada (work shift) + geolocation (Sprint 3).
--
-- Geo lives ONLY while a jornada is open (CLAUDE.md rule 6). A jornada records
-- the technician's explicit consent to be located during the shift; geo pings
-- are accepted by the BFF only against an OPEN jornada owned by that user.

CREATE TABLE IF NOT EXISTS jornadas (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   text NOT NULL,
    user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    started_at  timestamptz NOT NULL DEFAULT now(),
    ended_at    timestamptz,                 -- NULL = open
    consent     boolean NOT NULL DEFAULT false,
    created_at  timestamptz NOT NULL DEFAULT now()
);

-- At most ONE open jornada per user.
CREATE UNIQUE INDEX IF NOT EXISTS uq_jornada_open_per_user
    ON jornadas (user_id) WHERE ended_at IS NULL;

CREATE TABLE IF NOT EXISTS geo_pings (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    jornada_id  uuid NOT NULL REFERENCES jornadas(id) ON DELETE CASCADE,
    tenant_id   text NOT NULL,
    user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    lat         double precision NOT NULL,
    lng         double precision NOT NULL,
    accuracy    double precision,
    captured_at timestamptz NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_geo_pings_jornada ON geo_pings (jornada_id, captured_at);
