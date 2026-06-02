# Contrato app ↔ BFF (Sprint 0)

> Fuente de verdad del contrato entre la app Flutter y el BFF Go. No driftear sin actualizar este doc.
> El móvil habla SOLO JWT con el BFF; nunca ve la cookie de v4.

Base URL del BFF (dev): `http://localhost:8080`. Prefijo: `/v1`.
Errores en JSON: `{ "error": { "code": "string", "message": "string" } }`.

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

## `GET /healthz`
Liveness. `200 { "status": "ok" }`.

## Notas de auth (comportamiento esperado por la app)
- La app guarda `accessToken`/`refreshToken` en `flutter_secure_storage`.
- Interceptor dio: adjunta `Authorization: Bearer`; ante `401` del BFF llama `/v1/auth/refresh` una vez y reintenta; si el refresh falla → logout.
- El **re-login transparente a v4** (cookie de 24h vencida) ocurre dentro del BFF y es invisible para la app.
