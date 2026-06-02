# UPICO v4 ↔ Upico-Flow — Cambios aplicados para limpiar el contrato

> **Qué es esto:** registro de los cambios que se hicieron en `/root/upico` para
> resolver las diferencias que el BFF de Upico-Flow encontró contra v4 (ver el
> diagnóstico en `UPICO_V4_V5_CONTRATO_REAL.md`). Todo verificado compilando.
> Fecha: jun-2026. Contexto: **el frontend Next.js de v4 ya no se usa — todo pasa
> por el Brain v5**, así que tocar el casing de v4 dejó de ser breaking para una UI.

---

## 1. Resumen ejecutivo

Se resolvieron, del lado de `/root/upico` (v4 + Brain v5 + demo), los puntos que
hacían incómoda/peligrosa la integración del BFF:

| # | Antes | Ahora | Estado |
|---|---|---|---|
| 1 | Requests camelCase / responses snake_case (asimetría) | **Requests y responses en snake_case** en la superficie Flow (tickets, comments, customers) | ✅ Resuelto |
| 2 | `PATCH /tickets/{id}` full-overwrite SIN COALESCE (omitir un campo lo borraba o tiraba 500) | **PATCH parcial real (COALESCE)**: solo se pisan los campos enviados | ✅ Resuelto |
| 3 | Enum inválido (status/category/priority) → **500** crudo de pgx | Validación en Go → **400** con mensaje claro | ✅ Resuelto |
| 4 | El BFF tenía que mapear a mano un contrato lleno de gotchas | **Adaptador Go listo para copiar** (`integration/upicoflow-adapter/`) | ✅ Entregado |

Lo que **NO** se tocó (decisión de alcance, ver §2): el resto de la API de v4
(invoices, devices, network, plans, tenant, AFIP/Mikrotik) sigue en camelCase, y el
`PATCH` de **customers** sigue siendo full-overwrite.

---

## 2. Decisión de alcance

Se normalizó **solo la superficie de escritura del contrato Flow** — donde la
asimetría realmente muerde y donde el BFF escribe:

- ✅ `tickets` (create + PATCH parcial), `ticket_comments`, `customers` (create/update).
- ❌ **NO** se tocaron `invoices`, `devices`, `network`, `plans`, `tenant`, `email`,
  `notes` ni nada de AFIP/Mikrotik: están fuera del contrato Flow, son los de mayor
  riesgo de dominio y no tienen red de tests. Sus skills en el catálogo del Brain
  (`create_invoice`, `update_tenant_fiscal`, `list_email_queue`, etc.) **siguen en
  camelCase a propósito**, en lockstep con el v4 que no cambió.

> Si más adelante querés el rename global de las 139 rutas, es mecánico pero implica
> reescribir más skills del catálogo y migrar los handlers de AFIP/Mikrotik. Se puede
> hacer por partes.

---

## 3. Cambios por archivo (con evidencia)

### 3.1 v4 — Tickets (`upico4/internal/handler/ticket.go` + `repository/ticket.go`)

- **Request DTOs a snake_case** (`handler/ticket.go:42`): `ticketReq` ahora usa
  `customer_id, service_id, assigned_to, scheduled_date` (y `title/description/
  category/priority/status`). Todos los campos pasaron a **puntero** para que el
  PATCH distinga "no enviado" de "enviado".
- **`commentReq` a snake_case** (`handler/ticket.go:252`): `is_internal` (antes `isInternal`).
- **Query params a snake_case** (`handler/ticket.go:136`): `assigned_to`, `customer_id`.
- **Validación de enums → 400** (`handler/ticket.go:18-20` los sets; `:80-87` en Create;
  `:197-208` en Update): status/category/priority se validan en Go antes de tocar la DB.
- **PATCH parcial real** (`repository/ticket.go:268` `TicketPatch`, `:284` `Update`):
  ```sql
  UPDATE tickets SET
    customer_id    = COALESCE($1::uuid, customer_id),
    ...
    status         = COALESCE($8, status),
    scheduled_date = COALESCE($9::date, scheduled_date),
    resolved_at    = CASE WHEN COALESCE($8, status) = 'resuelto' AND resolved_at IS NULL THEN now() ELSE resolved_at END,
    updated_at     = now()
  WHERE id=$10 AND tenant_id=$11
  ```
  El handler nulifica los strings vacíos (`nilIfEmpty`, `:25`) → "" provisto = no se toca.
  `resolved_at` ahora se evalúa sobre el **status efectivo** (más correcto que antes).

### 3.2 v4 — Customers (`upico4/internal/handler/customer.go`)

- **`customerReq` a snake_case** (`:23`): `first_name, last_name, dni_cuit, billing_day,
  address_fiscal, fiscal_condition`. Mensaje de error actualizado (`:53`).
- **Validación de `status`** (active/suspended/retired) → 400 (`:37` el set; `:59` en
  Create; `:192` en Update).
- ⚠️ **El PATCH de customers sigue full-overwrite** (no se hizo parcial; el BFF de campo
  no edita clientes). Documentado en el código (`:190-191`).

### 3.3 Brain v5 — Catálogo de skills (`upico-brain/internal/skill/catalog.json`)

- **23 renames de campos** en lockstep con v4, solo en las skills del contrato Flow:
  `create_ticket`, `update_ticket`, `add_ticket_comment`, `create_customer`,
  `update_customer` (body) y `list_tickets` (query). Diff limpio: 23 ins / 23 del.
- Las skills fuera de scope (`create_invoice`, `update_tenant_fiscal`, `list_email_queue`)
  **NO se tocaron** (su v4 sigue en camelCase).
- ⚠️ **`catalog.json` es `//go:embed`** (`skill/skill.go:19`): se embebe en el binario en
  tiempo de compilación → **hay que rebuildear el Brain** para que tome los nuevos nombres.
  El loader re-embebe (Ollama) por `content_hash` al arrancar. Ver §5 (deploy).

### 3.4 Demo — cliente v4 (`upico4/demo/backend/internal/v4client/v4client.go`)

- Bodies de `createCustomer` (`:242`) y `createTicket` (`:311`) a snake_case, en
  lockstep con v4. (Los tipos de lectura ya estaban en snake_case.)

---

## 4. Contrato NUEVO (lo que el BFF debe usar)

### 4.1 Crear ticket — `POST /api/v1/tickets`
```json
{ "title": "Sin servicio", "customer_id": "…", "assigned_to": "…",
  "category": "averia", "priority": "alta", "scheduled_date": "2026-06-05" }
```
Solo `title` obligatorio. `category`/`priority` inválidos → **400**. status forzado a `abierto`.

### 4.2 PATCH parcial — `PATCH /api/v1/tickets/{id}`
```json
{ "status": "resuelto" }          // cierra la OT; v4 setea resolved_at solo
{ "assigned_to": "uuid-tecnico" } // reasigna sin tocar nada más
```
Lo omitido **no se toca**. Enum inválido → **400**. Ticket inexistente → **404**.

### 4.3 Comentario — `POST /api/v1/tickets/{id}/comments`
```json
{ "content": "Reiniciamos la ONU", "is_internal": true }
```
Respuesta 201: `{ id, ticket_id, user_id, user_name, content, is_internal, created_at }`.

### 4.4 Listar / detalle / stats
- `GET /api/v1/tickets?assigned_to=<uuid>&status=abierto&page=1&limit=50`
  → `{ "tickets": [...], "total", "page", "limit" }`.
- `GET /api/v1/tickets/{id}` → ticket plano con `comments` embebidos.
- `GET /api/v1/tickets/stats` → mapa plano `{ "abierto": 12, ... }`.

### 4.5 Ingesta a v5 (sin cambios respecto del contrato real)
`POST {BRAIN}/api/v1/ingest`, auth `X-Brain-Secret` + `X-Tenant-ID`, idempotencia por
`source_msg_id`. Ver `UPICO_V4_V5_CONTRATO_REAL.md` §9.

---

## 5. ⚠️ Pasos de DEPLOY obligatorios

1. **Rebuild v4** (handlers/repos cambiaron):
   `./manage.sh rebuild v4-api` (o el equivalente del compose).
2. **Rebuild del Brain** — **imprescindible**: `catalog.json` es `go:embed`, los nuevos
   nombres de campo solo entran recompilando el binario. Al arrancar, el loader
   re-embebe las skills cambiadas (Ollama@ARG debe estar arriba).
   `./manage.sh rebuild brain` (o `docker compose up --build -d brain`).
3. **Rebuild demo-backend** (v4client cambió): `./manage.sh rebuild back`.

> Si rebuildeás v4 pero **no** el Brain, el orquestador mandará los viejos nombres
> camelCase a un v4 que ahora espera snake_case → las **mutaciones** de tickets/customers
> por chat fallarían. Rebuildeá ambos juntos.

---

## 6. Adaptador BFF entregado

`integration/upicoflow-adapter/` — módulo Go **standalone** (stdlib pura, fuera del
`go.work`), listo para copiar a Upico-Flow:
- `v4client.go` — cliente v4 (login/cookie/re-login, `Me`, `ListTickets`, `GetTicket`,
  `CreateTicket`, `PatchTicket` parcial, `AddComment`, `Stats`), DTOs snake_case.
- `braininget.go` — cliente de ingesta v5 (`Ingest`/`IngestTicketComment`, idempotencia).
- `README.md` — uso + gotchas. Compila con `GOWORK=off go build ./...`.

---

## 7. Verificación realizada

- `GOWORK=off go build ./...` OK en **v4**, **upico-brain**, **demo/backend** y el **adaptador**.
- `go vet` OK (v4 handler/repo, adaptador).
- `go test ./internal/...` de v4 → **todo verde** (handler, service, arca, email, omni, upsync).
- `catalog.json` valida como JSON; diff de 23/23 líneas (solo renames, sin reformateo).
- Adaptador confirmado **fuera** del workspace (`go list -m` no lo incluye).

**Pendiente (requiere entorno corriendo):** E2E real contra v4+Brain dockerizados
(login, PATCH parcial cerrando una OT, comentario, e ingesta al RAG) tras el rebuild de §5.

---

## 8. Limitaciones conocidas (documentar para el BFF)

- **COALESCE no blanquea:** el PATCH parcial no puede setear un campo a NULL. Mandar
  `"assigned_to": ""` se ignora (no desasigna). Para cambiar, mandá un valor no-vacío.
- **UUID/fecha inválidos → 500:** `customer_id/service_id/assigned_to` (uuid) o
  `scheduled_date` (date) con formato inválido los rechaza Postgres con 500. El BFF debe
  validar UUIDs/fechas client-side (los enums sí están cubiertos con 400).
- **Customers PATCH sigue full-overwrite:** fuera del scope de esta tanda.
