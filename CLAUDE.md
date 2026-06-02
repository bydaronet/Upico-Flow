# CLAUDE.md — Upico-Flow (ISP-Flow)

> App de campo para técnicos de un ISP. Contexto permanente para cualquier subagente.
> Leé este archivo antes de tocar nada.

## Qué es esto
Monorepo de **Upico-Flow**: una app Flutter para técnicos de campo + un BFF en Go que la conecta
con el ERP **UPICO**. Offline-first: el técnico trabaja sin señal y sincroniza cuando hay red.

- **App** (`app/`): Flutter + Riverpod + drift (SQLite) + dio.
- **BFF** (`bff/`): Go + PostgreSQL.

## Reglas globales (innegociables)

1. **Integración EXCLUSIVA con UPICO.** Nunca con software de terceros (ISPBrain, ISPCube, etc.).
   - **UPICO v4** = ERP operativo (tickets/OTs, clientes, pagos, multitenant). API REST `/api/v1`.
     Es lo que consume el BFF en Sprints 0–3.
   - **UPICO v5** = "The Company Brain" (IA/RAG, pgvector). Solo destino de ingesta en Sprint 4+.
2. **Auth de v4:** cookie de sesión `upico_session` + header `X-Tenant-ID` en **CADA** request a v4.
   NO hay token ni API-key. La única forma de autenticar es email+clave+tenant → cookie (dura ~24h).
3. **El móvil habla SOLO JWT con el BFF.** Nunca ve la cookie de v4. El BFF traduce JWT ↔ sesión v4.
4. **Identidad: Opción A** — cada técnico es su propio usuario de v4 (su email/clave/tenant).
5. **Offline-first:** patrón **outbox**. La app funciona 100% sobre SQLite local; la red solo refresca el cache. (Motor offline desde Sprint 1.)
6. **Geolocalización SOLO con jornada abierta.** Nada en background fuera de jornada. (Sprint 3.)
7. **No romper UPICO v4 (es producción).** Por defecto solo consumir su API.
   - Excepción permitida por el dueño: *extender v4 desde adentro* cuando haga falta (p. ej. un PATCH
     parcial real con COALESCE). Si se va a hacer, marcarlo y confirmar antes — no es el modo por defecto.
8. **Repo:** `github.com/bydaronet/Upico-Flow`. Todo el trabajo va acá.
9. Antes de integrar contra una instancia real de v4, asegurarse de que tenga aplicadas todas las
   `bff/migrations/000*.sql`.

## ⚠️ Gotcha crítico de v4 — PATCH de tickets
`PATCH /api/v1/tickets/{id}` **NO es parcial**: pisa TODAS las columnas con lo que se mande.
Si el BFF manda solo `{"status":"resuelto"}`, borra título/cliente/categoría/etc.
**Solución obligatoria en el BFF: read-modify-write** (GET el ticket → mergear el cambio → PATCH el objeto completo).
Detalle en [`docs/UPICO_V4.md`](docs/UPICO_V4.md).

## Contrato v4 (resumen — detalle en docs/UPICO_V4.md)
Todo bajo `/api/v1`, con cookie `upico_session` + `X-Tenant-ID`:
- `POST /auth/login` → setea `upico_session`
- `GET /tickets?assignedTo=<userId>&status=&category=&priority=&customerId=&search=&page=&limit=`
- `GET /tickets/{id}` · `POST /tickets` · `PATCH /tickets/{id}` (¡full-overwrite!) · `POST /tickets/{id}/comments` · `GET /tickets/stats`
- OT: `status` {abierto, en_progreso, esperando, resuelto, cerrado} · `category` {instalacion, averia, corte, reconexion, mantenimiento, reclamo, consulta, general} · `priority` {baja, media, alta, urgente}

## Convenciones
- Contrato app ↔ BFF documentado en [`docs/API_CONTRACT.md`](docs/API_CONTRACT.md) — fuente de verdad; no driftear.
- BFF: paquetes en `bff/internal/...`. Errores hacia el móvil en JSON `{error:{code,message}}`.
- App: feature-first (`app/lib/features/<feature>/`), estado con Riverpod, red con dio.
- Secretos por env (nunca hardcodear). Ver `bff/.env.example`.

## Roadmap (por sprint)
- **S0 (este):** auth + proxy + esqueleto. Login real, JWT+refresh, re-login transparente a v4, "Mis OTs".
- **S1:** loop offline (drift + outbox + worker de sync). Detalle OT, cambio de estado, comentarios.
- **S2:** inventario + fotos (viven en el BFF, linkeados por `ticket_id`; v4 no los tiene).
- **S3:** jornada + geolocalización (solo con jornada abierta; consentimiento).
- **S4+:** ingesta de comunicación de campo al Company Brain de v5.
