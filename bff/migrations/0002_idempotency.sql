-- 0002_idempotency.sql — idempotency keys for offline-first mutations (Sprint 1).
--
-- The app works offline on an outbox: mutations (status change, comments) are
-- queued locally and drained by a sync worker when the network returns. If a
-- mutation reaches v4 but the success response is lost (connection drops mid
-- ACK), the worker retries the SAME operation. Without dedup, that creates a
-- duplicate comment / re-applies a status change.
--
-- Each outbox item carries a client-generated UUID sent as the Idempotency-Key
-- header. The BFF records the first successful outcome per (user_id, key) and
-- replays the stored response on any retry, so draining the outbox is safe to
-- repeat. Keys are scoped per user so one technician can never replay another's.
CREATE TABLE IF NOT EXISTS idempotency_keys (
    user_id        uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    idempotency_key text NOT NULL,
    method         text NOT NULL,
    path           text NOT NULL,
    status_code    int  NOT NULL,
    response_body  bytea NOT NULL,
    created_at     timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, idempotency_key)
);

-- Lets a janitor (or a future TTL job) prune old keys without a full scan.
CREATE INDEX IF NOT EXISTS idx_idempotency_keys_created_at ON idempotency_keys (created_at);
