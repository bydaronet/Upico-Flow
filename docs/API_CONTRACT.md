# Contrato app ↔ BFF (Sprints 0–3)

> Fuente de verdad del contrato entre la app Flutter y el BFF Go. No driftear sin actualizar este doc.
> El móvil habla SOLO JWT con el BFF; nunca ve la cookie de v4.

Base URL del BFF (dev): `http://localhost:8080`. Prefijo: `/v1`.
Errores en JSON: `{ "error": { "code": "string", "message": "string" } }`.

## Idempotencia (offline-first)
Toda mutación (`PATCH`, `POST`) acepta el header **`Idempotency-Key: <uuid>`**. El outbox de la app
estampa un UUID por operación encolada; si la red se corta tras aplicar el cambio en v4 pero antes de
recibir el ACK, el worker reintenta la MISMA operación y el BFF **replaya** la respuesta guardada
(header `Idempotent-Replayed: true`) en vez de duplicar el comentario / reaplicar el cambio. Solo se
cachean respuestas 2xx; un error queda reintenable.

## `POST /v1/auth/login`
Login del técnico. El BFF se loguea contra v4 por detrás y devuelve tokens propios.

Request:
```json
{ "email": "tecnico@isp.com", "password": "•••", "tenantId": "isp-norte" }
```
Response `200`:
```json
{
  "tokenType": "Bearer",
  "accessToken": "<jwt>",
  "refreshToken": "<opaque>",
  "expiresIn": 900,
  "user": { "id": "<v4_user_id>", "name": "Juan Pérez", "email": "tecnico@isp.com", "tenantId": "isp-norte" }
}
```
Errores: `401 invalid_credentials` · `502 upstream_unavailable` (v4 inalcanzable) · `400 invalid_request`.

## `POST /v1/auth/refresh`
Rota el par de tokens. Refresh **rotativo**: emite uno nuevo y revoca el anterior; reuso → revoca la cadena.

Request: `{ "refreshToken": "<opaque>" }`
Response `200`:
```json
{ "tokenType": "Bearer", "accessToken": "<jwt>", "refreshToken": "<opaque>", "expiresIn": 900 }
```
Errores: `401 invalid_refresh` (inválido/expirado/revocado).

## `GET /v1/tickets`
Lista las OTs asignadas al técnico logueado. Proxya `GET /api/v1/tickets?assignedTo=<userId>&...` contra v4.

Headers: `Authorization: Bearer <accessToken>`.
Query (passthrough opcional): `status, category, priority, customerId, search, page, limit`.
Response `200`:
```json
{
  "items": [
    {
      "id": "T-1024",
      "title": "Sin internet en domicilio",
      "status": "abierto",
      "category": "averia",
      "priority": "alta",
      "customerId": "C-55",
      "customerName": "Ana Gómez",
      "scheduledDate": "2026-06-03T13:00:00Z",
      "assignedTo": "<v4_user_id>",
      "createdAt": "2026-06-02T09:00:00Z"
    }
  ],
  "page": 1, "limit": 20, "total": 1
}
```
Errores: `401 unauthorized` (JWT inválido/expirado → la app refresca) · `502 upstream_unavailable`.

> El BFF mapea snake_case de v4 (`assigned_to`, `customer_id`, `scheduled_date`) → camelCase del DTO.

## `GET /v1/tickets/{id}` — detalle de OT (Sprint 1)
Proxya `GET /api/v1/tickets/{id}` y mapea snake→camel. Incluye `description`, `serviceId`,
`resolvedAt` y el hilo de `comments`.

Headers: `Authorization: Bearer <accessToken>`.
Response `200`:
```json
{
  "id": "T-1024",
  "title": "Sin internet en domicilio",
  "description": "Cliente reporta corte total del servicio",
  "status": "abierto",
  "category": "averia",
  "priority": "alta",
  "customerId": "C-55",
  "customerName": "Ana Gómez",
  "serviceId": "S-9",
  "scheduledDate": "2026-06-03T13:00:00Z",
  "resolvedAt": "",
  "assignedTo": "<v4_user_id>",
  "createdAt": "2026-06-02T09:00:00Z",
  "comments": [
    { "id": "CM-1", "body": "Reparado en sitio", "isInternal": false,
      "authorId": "<v4_user_id>", "authorName": "Juan Pérez", "createdAt": "2026-06-02T16:00:00Z" }
  ]
}
```
Errores: `401 unauthorized` · `404 not_found` · `502 upstream_unavailable`.

## `PATCH /v1/tickets/{id}` — cambiar estado / campos (Sprint 1)
Request **parcial** (solo los campos a cambiar). El BFF lo traduce a snake_case y lo forwarda como
**PATCH parcial real a v4** (v4 hace COALESCE; solo pisa lo enviado — ver `docs/UPICO_V4.md`).
Campos opcionales: `status, priority, category, title, description, assignedTo, scheduledDate`.

Headers: `Authorization: Bearer <accessToken>` · `Idempotency-Key: <uuid>` (recomendado).
Request:
```json
{ "status": "resuelto" }
```
Response `200`: el `ticketDetail` completo y actualizado (mismo shape que `GET /v1/tickets/{id}`).
Errores: `400 invalid_request` (sin campos / enum inválido) · `401 unauthorized` · `404 not_found` · `502 upstream_unavailable`.

> Validación de enums en el BFF antes de tocar v4: `status` {abierto, en_progreso, esperando, resuelto, cerrado},
> `category` {instalacion, averia, corte, reconexion, mantenimiento, reclamo, consulta, general},
> `priority` {baja, media, alta, urgente}. `resolved_at` lo setea v4 solo al pasar a `resuelto`.

## `POST /v1/tickets/{id}/comments` — comentar (Sprint 1)
Proxya `POST /api/v1/tickets/{id}/comments`. `isInternal` separa nota interna (técnico) de visible al cliente.

Headers: `Authorization: Bearer <accessToken>` · `Idempotency-Key: <uuid>` (recomendado).
Request:
```json
{ "body": "Reparado en sitio, señal OK", "isInternal": false }
```
Response `201`: el comentario creado (mismo shape que un item de `comments`).
Errores: `400 invalid_request` (body vacío) · `401 unauthorized` · `404 not_found` · `502 upstream_unavailable`.

## Fotos de OT (Sprint 2) — viven en el BFF
v4 NO tiene fotos; el BFF las guarda (disco) y las linkea por `ticket_id`, scopeadas por tenant.

### `POST /v1/tickets/{id}/photos` — subir foto
`multipart/form-data`: campo **`file`** (imagen jpeg/png/webp/heic) + opcionales `kind`
(`antes|despues|cierre|general`, default `general`) y `caption`.
Headers: `Authorization` · `Idempotency-Key` (recomendado). Límite: `MAX_UPLOAD_BYTES` (10 MiB default).
Response `201`:
```json
{ "id": "<uuid>", "ticketId": "T-1024", "url": "/v1/photos/<uuid>",
  "contentType": "image/png", "sizeBytes": 68, "kind": "cierre", "caption": "Trabajo terminado",
  "createdAt": "2026-06-02T16:00:00Z" }
```
Errores: `400 invalid_request` (sin file / tipo no soportado / muy grande) · `401 unauthorized`.

### `GET /v1/tickets/{id}/photos` — listar fotos
Response `200`: `{ "items": [ <photoDTO>, ... ] }` (metadata; los bytes se bajan por `url`).

### `GET /v1/photos/{photoId}` — bytes de la foto
Devuelve la imagen cruda con su `Content-Type` (auth + scopeada por tenant). `404 not_found` si no existe.

## Materiales de OT (Sprint 2) — viven en el BFF
Insumos usados en la visita. v4 no los tiene; el BFF los guarda linkeados por `ticket_id`.

### `POST /v1/tickets/{id}/materials` — agregar material
Headers: `Authorization` · `Idempotency-Key` (recomendado).
Request: `{ "sku": "RJ45", "name": "Conector RJ45", "quantity": 3.5, "unit": "u" }` (`name` requerido; `quantity` default 1, > 0).
Response `201`: `{ "id": "<uuid>", "ticketId": "T-1024", "sku": "RJ45", "name": "Conector RJ45", "quantity": 3.5, "unit": "u", "createdAt": "..." }`.

### `GET /v1/tickets/{id}/materials` — listar materiales
Response `200`: `{ "items": [ <materialDTO>, ... ] }`.

## Jornada + geolocalización (Sprint 3) — viven en el BFF
Geo SOLO con **jornada abierta** y **consentimiento** (CLAUDE.md regla 6). El BFF rechaza
ubicaciones contra una jornada cerrada o ajena.

### `POST /v1/jornada/open` — abrir jornada
Headers: `Authorization` · `Idempotency-Key` (recomendado).
Request: `{ "consent": true }` (consentimiento **obligatorio**).
Response `201`: `{ "id": "<uuid>", "startedAt": "...", "endedAt": "", "consent": true, "status": "open" }`.
Errores: `400 consent_required` (sin consentimiento). Reabrir (misma key o ya abierta) devuelve la jornada abierta.

### `GET /v1/jornada/current` — jornada actual
Response `200`: `{ "jornada": <jornadaDTO> | null }` (null si no hay jornada abierta).

### `POST /v1/jornada/{id}/close` — cerrar jornada
Headers: `Authorization` · `Idempotency-Key` (recomendado).
Response `200`: el `jornadaDTO` con `status: "closed"` y `endedAt`. `404 not_found` si no hay jornada abierta propia con ese id.

### `POST /v1/jornada/{id}/locations` — registrar ubicaciones (batch)
Headers: `Authorization` · `Idempotency-Key` (recomendado).
Request:
```json
{ "pings": [
  { "lat": -34.60, "lng": -58.40, "accuracy": 8.0, "capturedAt": "2026-06-02T17:00:00Z" }
] }
```
Response `201`: `{ "accepted": <n> }`.
Errores: `400 invalid_request` (sin pings) · `404 not_found` (jornada ajena/inexistente) ·
**`409 jornada_closed`** (la jornada está cerrada — no se aceptan ubicaciones).

## Ingesta a v5 "Company Brain" (Sprint 4) — interna, sin endpoint app-facing
No hay endpoint nuevo para la app. Al crear un comentario (`POST /v1/tickets/{id}/comments`),
el BFF además **encola** esa comunicación de campo en `ingest_events` y un worker en background la
empuja a v5 (RAG/pgvector), reintentando ante fallos. Si `V5_BASE_URL` está vacío, los eventos
quedan `pending` hasta configurarlo. La app no cambia.

## `GET /healthz`
Liveness. `200 { "status": "ok" }`.

## Notas de auth (comportamiento esperado por la app)
- La app guarda `accessToken`/`refreshToken` en `flutter_secure_storage`.
- Interceptor dio: adjunta `Authorization: Bearer`; ante `401` del BFF llama `/v1/auth/refresh` una vez y reintenta; si el refresh falla → logout.
- El **re-login transparente a v4** (cookie de 24h vencida) ocurre dentro del BFF y es invisible para la app.
