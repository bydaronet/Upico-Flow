-- 0003_photos_materials.sql — field evidence that v4 does NOT capture (Sprint 2).
--
-- Photos (before/after/closing) and materials used on a visit live entirely in
-- the BFF, linked to the v4 ticket by its id (a free-text reference, NOT a FK —
-- the ticket itself lives in v4). Both are scoped by tenant so a technician only
-- ever sees their own ISP's evidence.

CREATE TABLE IF NOT EXISTS ticket_photos (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id    text NOT NULL,
    user_id      uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    ticket_id    text NOT NULL,
    storage_key  text NOT NULL,           -- path/key under the blob store
    content_type text NOT NULL DEFAULT 'application/octet-stream',
    size_bytes   bigint NOT NULL DEFAULT 0,
    kind         text NOT NULL DEFAULT 'general', -- antes | despues | cierre | general
    caption      text,
    created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ticket_photos_ticket ON ticket_photos (tenant_id, ticket_id);

CREATE TABLE IF NOT EXISTS ticket_materials (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   text NOT NULL,
    user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    ticket_id   text NOT NULL,
    sku         text,
    name        text NOT NULL,
    quantity    numeric NOT NULL DEFAULT 1,
    unit        text,
    created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ticket_materials_ticket ON ticket_materials (tenant_id, ticket_id);
