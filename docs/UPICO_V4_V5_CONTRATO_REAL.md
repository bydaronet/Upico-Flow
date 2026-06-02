# UPICO v4 ↔ v5 — Contrato REAL para el BFF de Upico-Flow

> ⚠️ **DESACTUALIZADO EN PARTE (jun-2026):** este documento describe el contrato
> **tal como estaba al diagnosticar**. Después se aplicaron cambios que resolvieron
> varias de las diferencias acá listadas (requests a **snake_case**, **PATCH parcial**,
> enums→**400**) en la superficie del contrato Flow. Para el contrato VIGENTE y qué
> cambió, ver **`UPICO_V4_FLOW_CAMBIOS.md`**. Las secciones de auth, multitenant,
> stats e ingesta v5 siguen vigentes tal cual.

> **Fuente de verdad:** código Go real de `github.com/uptech/upico` (v4, en `/root/upico/upico4`)
> y `github.com/bydaronet/upico-brain` (v5 Company Brain, en `/root/upico/upico-brain`).
> Cada afirmación cita `archivo:línea`. Etiquetas: **[CONFIRMADO en código]** / **[INFERIDO]** /
> **[NO ENCONTRADO]**.
>
> ⚠️ **HALLAZGO TRANSVERSAL #1 (crítico):** v4 usa **casing asimétrico**. Los **request bodies**
> son **camelCase** (`customerId`, `assignedTo`, `scheduledDate`, `isInternal`); las **responses**
> son **snake_case** (`customer_id`, `assigned_to`, `scheduled_date`, `is_internal`). El BFF
> asumió snake_case en todo → hay que mapear distinto en escritura vs. lectura.
>
> ⚠️ **HALLAZGO TRANSVERSAL #2 (crítico):** el comentario usa el campo **`content`**, no `body`
> (`internal/handler/ticket.go:203-206`, `internal/domain/ticket.go`).
>
> ⚠️ **HALLAZGO TRANSVERSAL #3 (crítico):** el envelope de `GET /tickets` es
> **`{tickets, total, page, limit}`**, no `{data, ...}` (`internal/handler/ticket.go:124-129`).

**OpenAPI / Swagger / Postman:** **[NO ENCONTRADO]** como spec formal. Existe una referencia de
API escrita a mano y trazable a código en `docs/api-upicov4.md` (cabecera: "139 rutas, fuente de
verdad = código Go"). No hay `.yaml`/openapi/swagger/postman en el repo (solo `.prettierrc.yaml`
en `node_modules`-equivalente `.bun/`). Router real: `cmd/api/main.go:243-455`.

---

## 1. Auth

### 1.1 `POST /api/v1/auth/login` — body, headers, respuesta

**[CONFIRMADO en código]** — `internal/handler/auth.go:28-98`, ruta `cmd/api/main.go:284`.

- **Body exacto:** `{ "email": string, "password": string }` (`auth.go:28-31`). No hay más campos;
  ambos obligatorios (400 si falta alguno, `auth.go:46-49`).
- **Header `X-Tenant-ID`:** la ruta de login pasa por `tenantResolved` (`cmd/api/main.go:448`).
  **NO es estrictamente obligatorio**: si falta, el resolver cae al slug por defecto **`isp-demo`**
  (`internal/middleware/tenant.go:29,38-40`). En producción multi-tenant **SÍ debés mandarlo** o
  caés al tenant demo. v5 siempre lo manda (`demo/backend/internal/v4client/v4client.go:84`,
  `upico-brain/internal/executor/v4.go:214`).
- **Respuesta (200):**

```json
{
  "user": {
    "id":    "550e8400-e29b-41d4-a716-446655440000",
    "email": "tecnico@isp-demo.local",
    "name":  "Juan Pérez",
    "role":  "tecnico_red"
  }
}
```

  (`auth.go:89-97`). La cookie de sesión llega en el header `Set-Cookie` (ver 1.3).
- **Errores:** 401 `{"error":"invalid credentials"}` (`auth.go:52-59`); 400 body inválido.

### 1.2 ¿La respuesta del login trae el userId del técnico? + `GET /auth/me`

**[CONFIRMADO en código]** — `auth.go:89-97`.

- **SÍ**, el login devuelve el id bajo **`user.id`** (anidado, snake-irrelevante por ser `id`).
  El BFF lo necesita para filtrar OTs por `assignedTo` → tomar `resp.user.id`.
- **`GET /api/v1/auth/me` EXISTE** (`cmd/api/main.go:290`, handler `auth.go:119-135`) y devuelve el
  **mismo shape** `{ "user": { id, email, name, role } }`. Requiere sesión válida (cookie); 401 si no.

```json
{ "user": { "id": "…", "email": "…", "name": "…", "role": "admin" } }
```

### 1.3 Cookie de sesión: nombre, TTL, 401 al expirar, refresh

**[CONFIRMADO en código]** — `auth.go:80-87`, `auth.go:17`, `internal/middleware/auth.go:25-41`.

- **Nombre exacto:** `upico_session` (`auth.go:81`). `HttpOnly`, `SameSite=Lax`, `Path=/`
  (`auth.go:82-86`).
- **TTL real:** **24 horas**. `const sessionDuration = 24 * time.Hour` (`auth.go:17`); se usa para
  `ExpiresAt` en DB (`auth.go:73`) y para `MaxAge` de la cookie (`auth.go:86`).
- **401 al expirar:** **SÍ**. El middleware compara `time.Now().After(sess.ExpiresAt)`, borra la
  sesión y responde **401 `{"error":"session expired"}`** (`middleware/auth.go:37-41`). También 401
  si la cookie falta/está vacía (`{"error":"authentication required"}`) o el token es inválido
  (`{"error":"invalid session"}`).
- **Refresh:** **NO hay endpoint de refresh.** Solo re-login. (Así lo hacen ambos clientes v5:
  re-login ante 401 — `v4client.go:6,156`; `executor/v4.go:186-188`.)

### 1.4 ¿`X-Tenant-ID` obligatorio en TODAS las requests? ¿qué pasa si falta o no matchea?

**[CONFIRMADO en código]** — `middleware/tenant.go:31-53`, `middleware/auth.go:43-47`.

- El resolver corre en **todas** las rutas de negocio (`mux.Handle("/api/", tenantResolved(...))`,
  `cmd/api/main.go:455`). Si falta `X-Tenant-ID`, **cae al tenant por defecto `isp-demo`**
  (`tenant.go:38-40`) — **no** es un 400 duro. Si el header trae un tenant inexistente/inactivo →
  **404 `{"error":"tenant not found or inactive"}`** (`tenant.go:41-47`).
- **El tenant NO viaja en la cookie como header.** Pero la **sesión está atada a un tenant en DB**
  (`domain.Session.TenantID`, seteado en login `auth.go:71`). El middleware de auth valida que
  **`tenant.ID == sess.TenantID`**, y si no, responde **401 `{"error":"session does not match
  tenant"}`** (`middleware/auth.go:43-47`). → Mandar un `X-Tenant-ID` distinto al de tu sesión
  **no** te da acceso cruzado: te tira 401. Ver §8.

---

## 2. Tickets — listar

### 2.1 `GET /api/v1/tickets` — query params soportados

**[CONFIRMADO en código]** — `internal/handler/ticket.go:91-110`, repo `internal/repository/ticket.go:96-131`.

Params reales (todos camelCase donde aplica), `ticket.go:101-109`:

| Param | Tipo | Notas | Evidencia |
|---|---|---|---|
| `status` | string | `=` exacto contra enum | `ticket.go:102` |
| `category` | string | `=` exacto | `ticket.go:103` |
| `priority` | string | `=` exacto | `ticket.go:104` |
| `assignedTo` | string (UUID) | `=` exacto sobre `assigned_to` | `ticket.go:105` |
| `customerId` | string (UUID) | `=` exacto sobre `customer_id` | `ticket.go:106` |
| `search` | string | `LIKE` parcial sobre `lower(title) OR lower(description)` | `ticket.go:107`, repo `:126-131` |
| `page` | int | default 1 | `ticket.go:92-96` |
| `limit` | int | default 50, **máx 200** (se clampa) | `ticket.go:97-99`, repo `:133-136` |

- **`assignedTo` existe** → el BFF puede filtrar OTs del técnico server-side. ✅
- Orden fijo: por prioridad (`urgente>alta>media>baja`) y luego `created_at DESC` (repo `:157-162`).
- ⚠️ No hay filtro por rango de fechas ni por `serviceId`.

### 2.2 Envelope de respuesta REAL

**[CONFIRMADO en código]** — `ticket.go:123-129`.

**NO es `{data:[...]}`.** Es:

```json
{
  "tickets": [ { /* ticket… */ }, { /* … */ } ],
  "total": 42,
  "page": 1,
  "limit": 50
}
```

`total` es el count real filtrado (`ticket.go:118-121`, repo `CountByTenant :194-225`).
⚠️ Sutileza: `CountByTenant` aplica `status/category/assignedTo` pero **NO** `customerId` ni
`search` (repo `:199-213`) → con esos filtros, `total` puede ser mayor que lo realmente devuelto.

### 2.3 Modelo de ticket — campos y casing reales

**[CONFIRMADO en código]** — `internal/domain/ticket.go` (struct `Ticket`), poblado por repo `:143-191`.

Casing de la **respuesta = snake_case** (tags JSON). Lista exacta:

| Campo JSON | Tipo | ¿Existe? | Notas |
|---|---|---|---|
| `id` | string (UUID) | ✅ | |
| `tenant_id` | string (UUID) | ✅ | |
| `ticket_number` | int | ✅ | **correlativo por tenant** (no estaba en el supuesto del BFF) |
| `customer_id` | string\|null | ✅ | nullable |
| `customer_name` | string | ✅ | **denormalizado**: `CONCAT(last_name, ', ', first_name)` vía JOIN (repo `:144`) |
| `service_id` | string\|null | ✅ | nullable |
| `created_by` | string (UUID) | ✅ | user que lo creó |
| `created_by_name` | string | ✅ | denormalizado vía JOIN users (repo `:146`) |
| `assigned_to` | string\|null | ✅ | nullable |
| `assigned_to_name` | string | ✅ | denormalizado vía JOIN users (repo `:148`) |
| `title` | string | ✅ | |
| `description` | string\|null | ✅ | nullable |
| `category` | string | ✅ | enum, ver §7 |
| `priority` | string | ✅ | enum, ver §7 |
| `status` | string | ✅ | enum, ver §7 |
| `scheduled_date` | string\|null (DATE) | ✅ | formato `YYYY-MM-DD` (col `DATE`) |
| `resolved_at` | string\|null (timestamptz) | ✅ | lo setea v4 solo, ver §4.3 |
| `origin_conversation_id` | string\|null | ✅ | link a conversación omni (no estaba en el supuesto) |
| `created_at` | string (RFC3339) | ✅ | |
| `updated_at` | string (RFC3339) | ✅ | |
| `comments` | array | sólo en detalle | omitido en list (ver §3.1) |

Diferencias vs. supuesto del BFF: **no existe** un campo `customer_name` en la tabla (es JOIN), y
**aparecen** `ticket_number`, `created_by`/`created_by_name`, `assigned_to_name`,
`origin_conversation_id` que el BFF no listaba.

---

## 3. Tickets — detalle / crear

### 3.1 `GET /api/v1/tickets/{id}`

**[CONFIRMADO en código]** — handler `ticket.go:132-148`, repo `FindByID :227-263`.

- Devuelve el **objeto plano** (NO envuelto en `data`), `ticket.go:147`.
- **Incluye `comments`** embebidos: `FindByID` llama a `ListComments` y los cuelga en `tk.Comments`
  (repo `:257-260`). Shape de cada comment = ver §5.1.
- 404 `{"error":"not found"}` si no existe en el tenant (`ticket.go:141-143`).

```json
{
  "id": "…", "tenant_id": "…", "ticket_number": 7,
  "customer_id": "…", "customer_name": "Méndez, Lucía",
  "service_id": null, "created_by": "…", "created_by_name": "Juan Pérez",
  "assigned_to": "…", "assigned_to_name": "Pedro Gómez",
  "title": "Sin servicio", "description": "Corte total",
  "category": "averia", "priority": "alta", "status": "en_progreso",
  "scheduled_date": "2026-06-05", "resolved_at": null,
  "origin_conversation_id": null,
  "created_at": "2026-06-02T12:00:00Z", "updated_at": "2026-06-02T12:30:00Z",
  "comments": [
    { "id":"…","ticket_id":"…","user_id":"…","user_name":"Juan Pérez",
      "content":"Reiniciamos la ONU","is_internal":false,
      "created_at":"2026-06-02T12:30:00Z" }
  ]
}
```

### 3.2 `POST /api/v1/tickets` — body de creación

**[CONFIRMADO en código]** — handler `ticket.go:22-82`.

- **Body (camelCase):**

```json
{
  "title": "Sin servicio en zona norte",   // ÚNICO obligatorio
  "description": "Corte total desde las 9am",
  "customerId": "…", "serviceId": "…", "assignedTo": "…",
  "category": "averia", "priority": "alta",
  "scheduledDate": "2026-06-05"
}
```

- **Obligatorio: solo `title`** (400 si falta, `ticket.go:47-50`).
- Defaults aplicados por v4: `category` vacío → `"general"` (`:51-53`); `priority` vacío →
  `"media"` (`:54-56`); **`status` se fuerza a `"abierto"`** ignorando lo que mandes (`:68`);
  `created_by` = el user de la sesión (`:62`).
- **Respuesta 201:** el ticket creado (snake_case), incluye `id`, `ticket_number`, `created_at`,
  `updated_at` devueltos por el INSERT (`:80-81`, repo `:50-62`), y `created_by_name` agregado
  en memoria (`:77`). `comments` no viene (es create).

---

## 4. ⚠️ PATCH — `PATCH /api/v1/tickets/{id}` (lo más crítico)

### 4.1 ¿Es full-overwrite?

**[CONFIRMADO en código]** — handler `ticket.go:150-184`, repo `Update :265-286`.

**SÍ, es full-overwrite (pisa columnas), SIN COALESCE.** SQL real (repo `ticket.go:266-278`):

```sql
UPDATE tickets SET
  customer_id=$1, service_id=$2, assigned_to=$3,
  title=$4, description=$5, category=$6, priority=$7, status=$8,
  scheduled_date=$9,
  resolved_at = CASE WHEN $8 = 'resuelto' AND resolved_at IS NULL THEN now() ELSE resolved_at END,
  updated_at=now()
WHERE id=$10 AND tenant_id=$11
```

⚠️ **Trampa para el BFF:** como NO hay COALESCE, cualquier campo que **no** mandes llega como su
valor cero de Go y **pisa** la columna:
- El handler decodifica a `ticketReq` con punteros para los opcionales (`ticket.go:158-175`): si
  omitís `customerId`/`serviceId`/`assignedTo`/`description`/`scheduledDate` → se escribe **NULL**.
- `title`/`category`/`priority`/`status` son **strings no-puntero**: si los omitís → se escribe
  **`""`**, y como `category/priority/status` tienen CHECK (ver §7), un `""` **viola el constraint
  → 500** (`ticket.go:177-180` devuelve el error del UPDATE).
- ⇒ **El PATCH NO es parcial. Para no destruir datos, el BFF debe hacer GET → mergear → PATCH con
  TODOS los campos.** (A diferencia del Create, el Update **no** aplica defaults de category/priority.)

### 4.2 Columnas que se pisan / COALESCE

**[CONFIRMADO en código]** — repo `:266-278`.

- **Se pisan:** `customer_id, service_id, assigned_to, title, description, category, priority,
  status, scheduled_date`. Más `updated_at=now()` siempre.
- **NO se tocan (no están en el SET):** `ticket_number`, `created_by`, `origin_conversation_id`,
  `created_at`, `tenant_id`. Inmutables vía este endpoint.
- **COALESCE:** **no se usa en ningún campo.** El único campo con lógica condicional es
  `resolved_at` (CASE, ver §4.3). 0 RowsAffected → `{"error":"ticket not found"}` (repo `:282-284`).

### 4.3 `resolved_at` automático + efectos secundarios

**[CONFIRMADO en código]** — repo `:271`, `:272`, `AddComment :313-314`.

- **`resolved_at` lo setea v4 SOLO**, automáticamente, **la primera vez** que `status` pasa a
  `"resuelto"` y `resolved_at` aún es NULL (`CASE WHEN $8='resuelto' AND resolved_at IS NULL THEN
  now()`). **No** hay que mandarlo (de hecho el body `ticketReq` ni siquiera tiene campo
  `resolvedAt`, `ticket.go:22-32`). Una vez seteado, no se vuelve a tocar; pasar a otro status no
  lo limpia.
- **Otros efectos:** `updated_at=now()` en cada Update (`:272`). Agregar un comentario también hace
  `UPDATE tickets SET updated_at=now()` (repo `AddComment :313-314`). **No hay tabla de auditoría /
  historial de cambios** para tickets **[CONFIRMADO]** (no aparece en el SQL ni en el schema).

### 4.4 ¿Dónde tocar para un PATCH parcial real (COALESCE)?

**[CONFIRMADO en código]** — punto único: `internal/repository/ticket.go:265-286` (`TicketRepo.Update`).

Cambiar el SET a `col = COALESCE($n, col)` requiere que el handler **distinga "no enviado" de
"enviado vacío"**: hoy `title/category/priority/status` son strings no-puntero (`ticket.go:22-32`),
así que también habría que pasarlos a `*string` en `ticketReq` para que un omitido sea `nil`. Es
decir, se toca el par **`internal/handler/ticket.go:22-32` (struct) + `:164-175` (armado del
domain) + `internal/repository/ticket.go:266-278` (SQL)**. (Solo identificado; no implementado.)

---

## 5. Comentarios

### 5.1 `POST /api/v1/tickets/{id}/comments`

**[CONFIRMADO en código]** — handler `ticket.go:203-247`, repo `AddComment :302-317`, modelo
`domain.TicketComment`.

- ⚠️ **Body (camelCase) — el campo es `content`, NO `body`:**

```json
{ "content": "Reiniciamos la ONU del cliente", "isInternal": true }
```

  `content` **obligatorio** (400 `{"error":"content is required"}` si vacío, `ticket.go:225-228`).
  `isInternal` opcional, default `false`. El `author_id` lo toma de la sesión (`user.ID`,
  `ticket.go:231-235`) — **no** se manda.
- **Respuesta 201 (snake_case):**

```json
{
  "id": "…",
  "ticket_id": "…",
  "user_id": "…",
  "user_name": "Juan Pérez",
  "content": "Reiniciamos la ONU del cliente",
  "is_internal": true,
  "created_at": "2026-06-02T12:30:00Z"
}
```

  Campos exactos (`domain.TicketComment`): `id, ticket_id, user_id, user_name, content,
  is_internal, created_at`. ⚠️ **NO existen `author_id`/`author_name`** (el supuesto del BFF):
  son **`user_id`/`user_name`**. `user_name` se rellena en memoria desde la sesión (`ticket.go:242`).
- 404 `{"error":"ticket not found"}` si el ticket no existe en el tenant (`ticket.go:218-221`).

### 5.2 ¿Cómo se obtienen los comentarios?

**[CONFIRMADO en código]** — repo `FindByID :257-260`, `ListComments :319-350`.

- **Vienen embebidos en el detalle** `GET /tickets/{id}` (array `comments`, ordenados por
  `created_at ASC`). **NO hay un `GET /tickets/{id}/comments` separado** (no está registrado en
  `cmd/api/main.go:386-392`). Para leer comentarios → traer el detalle del ticket.

---

## 6. Stats y otros

### 6.1 `GET /api/v1/tickets/stats`

**[CONFIRMADO en código]** — handler `ticket.go:249-264`, repo `CountByStatus :352-371`.

Devuelve un **mapa `status → count`** plano (solo los status presentes; sin envelope):

```json
{ "abierto": 12, "en_progreso": 5, "resuelto": 25 }
```

⚠️ Ruta registrada **antes** de `/tickets/{id}` (`cmd/api/main.go:388` vs `:389`) para que `stats`
no matchee como `{id}` — OK en Go 1.22+ ServeMux (patrones más específicos ganan).

### 6.2 Endpoints de clientes/servicios para resolver `customer_name`/`service_id`

**[CONFIRMADO en código]** — `cmd/api/main.go:301-327`.

- En general **no hace falta resolver `customer_name`**: ya viene **denormalizado** en list y
  detalle del ticket (§2.3, JOIN repo `ticket.go:144`). Igual existen:
  - `GET /api/v1/customers` (lista), `GET /api/v1/customers/{id}` (detalle) — `main.go:302-303`.
  - `GET /api/v1/customers/{id}/services` — `main.go:325`.
- **Customer (response snake_case)** — `internal/domain/customer.go`: `id, tenant_id, first_name,
  last_name, dni_cuit, phone, email, billing_day, status, address_fiscal, fiscal_condition, notes,
  service_count, created_at, updated_at`. ⚠️ El **request** de customer es camelCase
  (`firstName, lastName, dniCuit, billingDay, addressFiscal, fiscalCondition`, `handler/customer.go:23-33`).
- **`service_id` NO viene resuelto a un nombre** en el ticket (solo el UUID). Si el BFF necesita el
  detalle del servicio, debe pegarle a `GET /customers/{id}/services`. **[INFERIDO]** no hay
  `GET /services/{id}` de lectura individual (solo PATCH/DELETE, `main.go:326-327`).

---

## 7. Enums (valores EXACTOS en DB + CHECK)

**[CONFIRMADO en código]** — `init-db.sql:221-226` (CHECK constraints de la tabla `tickets`).

### 7.1 `status` (`init-db.sql:225-226`)
`'abierto'`, `'en_progreso'`, `'esperando'`, `'resuelto'`, `'cerrado'` — default `'abierto'`.
✅ Coincide con el supuesto del BFF.

### 7.2 `category` (`init-db.sql:221-222`)
`'general'`, `'instalacion'`, `'averia'`, `'corte'`, `'reconexion'`, `'reclamo'`, `'consulta'`,
`'mantenimiento'` — default `'general'`.
✅ Mismo set que el supuesto (orden distinto, irrelevante).

### 7.3 `priority` (`init-db.sql:223-224`)
`'baja'`, `'media'`, `'alta'`, `'urgente'` — default `'media'`. ✅ Coincide.

### 7.4 Constraints / dónde están fijados
**[CONFIRMADO]** — son **CHECK constraints a nivel DB** (no un enum de Go ni de PG). `init-db.sql`:
- `category VARCHAR(30) ... CHECK (category IN (...))` — `:221-222`
- `priority VARCHAR(20) ... CHECK (priority IN (...))` — `:223-224`
- `status   VARCHAR(20) ... CHECK (status IN (...))` — `:225-226`

⚠️ El código Go **no valida** estos valores antes del INSERT/UPDATE: un valor fuera del set → la DB
rechaza y v4 devuelve **500** con el error de pgx (handler `ticket.go:72-74` y `:177-180`). El BFF
debe validar enums client-side para no comer un 500.

---

## 8. Multitenant

**[CONFIRMADO en código]** — `middleware/tenant.go:31-53`, `middleware/auth.go:43-47`,
`middleware/schema.go`, repos (`WHERE tenant_id=$…`).

- **Aislamiento por query:** cada repo de tickets filtra **`WHERE tenant_id = $1`** (repo `:97`,
  `:243`, `:355`, etc.). El `tenant.ID` sale del contexto que setea el resolver.
- **Doble candado:** (1) el resolver toma el tenant del `X-Tenant-ID`/host (`tenant.go:34-37`); (2)
  el auth middleware exige que **`tenant.ID == sess.TenantID`** o tira **401 "session does not match
  tenant"** (`auth.go:43-47`). → **Un técnico NO puede ver OTs de otro tenant manipulando el
  header**: su cookie está atada a su tenant, y si manda otro `X-Tenant-ID` recibe 401, no datos
  ajenos. ✅
- **Schema isolation:** además hay `schemaIsolated` (`middleware/schema.go`, aplicado en
  `cmd/api/main.go:448-455`) que setea el search_path por tenant; en el stack demo la data vive en
  `upico_shared` (ver memoria de repo-layout). **[CONFIRMADO]** el filtro efectivo de tickets es el
  `tenant_id` en cada query.

---

## 9. Ingesta a v5 (Company Brain) — contrato REAL

> El BFF de Upico-Flow encola "comunicación de campo" (comentarios de OT) para empujarla a v5.
> Este es el contrato del endpoint de ingesta del Core.

### 9.1 ¿v5 expone endpoint de ingesta? Ruta, método, auth

**[CONFIRMADO en código]** — `upico-brain/internal/handler/handler.go:48`, auth
`upico-brain/internal/middleware/middleware.go` (`Auth.Wrap`).

- **Ruta/método:** **`POST /api/v1/ingest`** (`handler.go:48`). Detrás del edge TLS de ARG queda
  expuesto como **`POST https://upico.io/brain/api/v1/ingest`** (Caddy strippea `/brain`, ver
  memoria docker-stack).
- **Auth (shared-secret, no cookie):** header **`X-Brain-Secret: <BRAIN_SECRET>`** **o**
  **`Authorization: Bearer <BRAIN_SECRET>`** (`middleware.go`, `validSecret`). Sin secreto → **401**.
- **`X-Tenant-ID` OBLIGATORIO:** el `Auth.Wrap` exige el header `X-Tenant-ID` no vacío → **400
  "falta X-Tenant-ID"** si falta (`middleware.go`). ⚠️ El tenant del **body se ignora**: el handler
  lo sobreescribe con el del header (`handler.go:91` `p.TenantID = middleware.Tenant(...)`). → El
  worker del BFF debe mandar el tenant **por header**, no (solo) en el JSON.

### 9.2 Payload esperado

**[CONFIRMADO en código]** — struct `domain.IngestPayload` (`upico-brain/internal/domain/brain.go:79-89`),
validación `handler.go:85-102`.

```json
{
  "tenant": "isp-demo",          // IGNORADO (lo pisa X-Tenant-ID) — mandalo igual por prolijidad
  "source": "soporte-campo",     // canal/grupo de origen; ayuda a mapear lóbulo (ver 9.5)
  "lobe": "terreno",             // OPCIONAL: fuerza el lóbulo; si está, sobreescribe `source`
  "conv_id": "ticket-7",         // OBLIGATORIO: id de hilo/conversación (agrupa la ventana ETL)
  "sender": "Juan Pérez",        // opcional: autor del mensaje
  "source_msg_id": "comment-uuid-123",  // OBLIGATORIO: clave de idempotencia
  "raw": "Reiniciamos la ONU, quedó OK", // OBLIGATORIO: texto crudo
  "msg_ts": "2026-06-02T12:30:00Z"       // opcional: si falta/zero, v5 usa now() (handler.go:96-98)
}
```

- **Campos obligatorios:** `conv_id`, `source_msg_id`, `raw` (400 "faltan campos…" si falta alguno,
  `handler.go:92-94`).
- Metadata persistida: el ETL guarda `source` y `conv_id` como metadata de la memoria, más
  `cliente/problema/resolucion` que **extrae Haiku** (`service/ingest.go:125-137`). → El BFF **no**
  necesita pre-extraer esos; sí conviene mandar `source`/`conv_id`/`sender` ricos.
- **Respuesta 202:** `{"staged": true}` si la fila es nueva, `{"staged": false}` si era duplicado
  (`handler.go:104-109`). Body máx **1 MB** (`handler.go:87`).

### 9.3 ¿v5 hace embedding/chunking, o el productor debe pre-procesar?

**[CONFIRMADO en código]** — `service/ingest.go:35-108`.

- **v5 hace TODO internamente y de forma asíncrona** (el `POST /ingest` solo **stagea** en
  `inbox_raw` y responde 202). Un worker por ticks: ventanea por conversación → prefiltro trivial
  → **limpieza con Haiku 4.5** → **embedding con Ollama** (`search_document:`) → upsert/supersede
  semántico por lóbulo (`ingest.go:41-107`). → **El BFF manda texto crudo, sin chunkear ni
  embeber.** ✅

### 9.4 Idempotencia / dedup para reintentos del worker

**[CONFIRMADO en código]** — `repository/inbox.go:21-32`, migración
`upico-brain/migrations/0001_init.sql:16,22`.

- **SÍ.** La clave de idempotencia es **`source_msg_id`** (único por tenant): tabla `inbox_raw` con
  `CONSTRAINT inbox_raw_idem UNIQUE (tenant_id, source_msg_id)` (`0001_init.sql:22`) e
  `INSERT … ON CONFLICT (tenant_id, source_msg_id) DO NOTHING` (`inbox.go:24-27`). Reentregar el
  mismo `source_msg_id` → `{"staged": false}`, sin duplicar. → El worker puede **reintentar sin
  miedo** usando un `source_msg_id` estable (p.ej. el UUID del comentario de v4). ✅

### 9.5 Granularidad recomendada

**[CONFIRMADO en código]** + **[INFERIDO]** — `domain/brain.go:48-77` (`MapSourceToLobe`),
`ingest.go` (ventaneo por `conv_id`).

- El contrato es **agnóstico al tipo de evento**: cualquier texto de campo entra como un mensaje
  (`raw`) de una conversación (`conv_id`). v5 los **agrupa por `conv_id`** y los ventanea, así que
  conviene usar un **`conv_id` estable por OT** (p.ej. `ticket-{ticket_number}` o el UUID del
  ticket) para que todo el hilo de una OT caiga en la misma ventana semántica.
- **Lóbulo:** mandá `source` descriptivo (`MapSourceToLobe` mapea `calle/terreno/campo/tecnicos →
  terreno`; `soporte/abonado/cliente → operativo`, `brain.go:59-75`) **o** forzá `lobe` explícito
  (`"terreno"` para comunicación de cuadrillas de calle). **[INFERIDO]** para Upico-Flow (técnicos
  de campo) el lóbulo natural es **`terreno`**.
- **Qué ingestar [INFERIDO]:** hoy lo natural son **comentarios de OT** (1 mensaje por comentario,
  `source_msg_id` = id del comentario). También encajan, como texto crudo, **cierres de OT**
  (resumen al resolver), **captions de fotos** y **materiales usados** (mandá el texto; v5 no
  procesa binarios). Fotos como imagen y transcripciones de audio **[NO ENCONTRADO]**: el endpoint
  solo acepta `raw` (texto) — habría que transcribir/captionar antes.

---

## Tabla — Diferencias vs. supuestos del BFF

| # | Supuesto del BFF | Realidad en v4/v5 | Severidad | Evidencia |
|---|---|---|---|---|
| A | Todo snake_case | **Requests camelCase, responses snake_case** | 🔴 Alta | `handler/ticket.go:22-32` vs `domain/ticket.go` |
| B | Envelope `GET /tickets` = `{data,…}` | Es **`{tickets, total, page, limit}`** | 🔴 Alta | `handler/ticket.go:124-129` |
| C | Comentario campo `body` + `is_internal` | Request: **`content`** + **`isInternal`** | 🔴 Alta | `handler/ticket.go:203-206` |
| D | Comentario response `author_id/author_name` | Es **`user_id`/`user_name`** | 🔴 Alta | `domain/ticket.go` (TicketComment) |
| E | PATCH parcial / con COALESCE | **Full-overwrite SIN COALESCE**; omitir campos los borra o viola CHECK (500) | 🔴 Alta | `repository/ticket.go:266-278` |
| F | `resolved_at` lo manda el cliente | Lo setea **v4 solo** al pasar a `resuelto` (CASE) | 🟡 Media | `repository/ticket.go:271` |
| G | Status en Create lo decide el cliente | v4 **fuerza `abierto`** en Create | 🟡 Media | `handler/ticket.go:68` |
| H | Modelo de ticket (13 campos) | Faltaban `ticket_number`, `created_by(_name)`, `assigned_to_name`, `origin_conversation_id`; `customer_name` es JOIN, no columna | 🟡 Media | `domain/ticket.go`, `repository/ticket.go:143-151` |
| I | Comentarios por GET aparte | **Solo embebidos** en `GET /tickets/{id}` (no hay `/comments` GET) | 🟡 Media | `cmd/api/main.go:386-392`, `repository/ticket.go:257-260` |
| J | `X-Tenant-ID` obligatorio (400 si falta) | Si falta → **cae a `isp-demo`** (default), no 400; pero sesión validada contra tenant (401 si no matchea) | 🟡 Media | `middleware/tenant.go:38-40`, `middleware/auth.go:43-47` |
| K | Sin TTL claro / quizá refresh | Cookie `upico_session`, **TTL 24h**, **401 al expirar, sin refresh** (solo re-login) | 🟡 Media | `handler/auth.go:17,80-87`, `middleware/auth.go:37-41` |
| L | Login quizá no trae userId | Login **sí** trae `user.id`; además existe `GET /auth/me` | 🟢 Baja | `handler/auth.go:89-97,119-135` |
| M | Stats con envelope | Mapa **plano** `status→count`, solo status presentes | 🟢 Baja | `repository/ticket.go:352-371` |
| N | Ingesta v5: tenant en body | v5 **ignora** el body y usa **`X-Tenant-ID`**; auth por **`X-Brain-Secret`/Bearer**, no cookie | 🔴 Alta | `brain/handler/handler.go:48,91`, `brain/middleware/middleware.go` |
| O | (no definido) idempotencia ingesta | **`source_msg_id`** único por tenant (ON CONFLICT DO NOTHING); reintentos seguros | 🟢 Baja | `brain/repository/inbox.go:24-27`, `migrations/0001_init.sql:22` |
| P | (no definido) pre-procesar texto v5 | **NO**: v5 chunkea/limpia(Haiku)/embebe(Ollama) async; mandar `raw` crudo, 202 | 🟢 Baja | `brain/service/ingest.go:35-108` |

---

### Apéndice — cómo v5 ya consume v4 (patrón validado para el BFF)

Dos clientes Go en producción confirman el modelo de sesión que el BFF debe replicar:
**login → cachear cookie `upico_session` → reusar → re-login ante 401**, siempre con
`X-Tenant-ID`:
- `upico4/demo/backend/internal/v4client/v4client.go:77-102` (login), `:156` (re-login 401),
  `:147-148` (header tenant + cookie).
- `upico-brain/internal/executor/v4.go:207-232` (login), `:186-188` (re-login 401),
  `:176-178` (header tenant + cookie).
