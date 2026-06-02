-- 0005_ingest.sql — outbox for ingesting field communication into the v5
-- Company Brain (Sprint 4).
--
-- v5 ("The Company Brain") is the IA/RAG layer (pgvector), a SEPARATE target
-- from v4. We never write to v5 inline on the technician's request path; instead
-- each piece of field communication (today: comments) is recorded here and a
-- background worker pushes it to v5, retrying on failure. If v5 is unconfigured
-- the events simply accumulate as 'pending' until it is.
CREATE TABLE IF NOT EXISTS ingest_events (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   text NOT NULL,
    user_id     uuid REFERENCES users(id) ON DELETE SET NULL,
    source      text NOT NULL,            -- e.g. 'comment'
    ticket_id   text,
    payload     jsonb NOT NULL,           -- the text + metadata sent to v5
    status      text NOT NULL DEFAULT 'pending', -- pending | sent | failed
    attempts    int  NOT NULL DEFAULT 0,
    last_error  text,
    created_at  timestamptz NOT NULL DEFAULT now(),
    sent_at     timestamptz
);

-- Lets the worker pull the oldest pending events efficiently.
CREATE INDEX IF NOT EXISTS idx_ingest_events_pending
    ON ingest_events (status, created_at) WHERE status = 'pending';
