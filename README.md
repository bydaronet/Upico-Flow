# Upico-Flow

App de campo **offline-first** para técnicos de un ISP + un **BFF** en Go que la conecta con el ERP
**UPICO v4**. El técnico trabaja sin señal y sincroniza cuando hay red.

- **`app/`** — Flutter + Riverpod + sqflite + dio. ([README](app/README.md))
- **`bff/`** — Go + PostgreSQL. ([README](bff/README.md))
- **`docs/`** — contrato app↔BFF ([API_CONTRACT](docs/API_CONTRACT.md)) y contrato de v4 ([UPICO_V4](docs/UPICO_V4.md)).

> Reglas y contexto permanente: [`CLAUDE.md`](CLAUDE.md). Integración **exclusiva con UPICO**.
> El móvil habla **solo JWT** con el BFF; nunca ve la cookie de v4.

## Sprints

| Sprint | Qué entrega |
|--------|-------------|
| **S0** | Auth real (JWT + refresh rotativo), re-login transparente a v4, proxy "Mis OTs". |
| **S1** | Motor **offline** (cache SQLite + outbox + worker de sync). Detalle de OT, cambio de estado (**read-modify-write** por el PATCH full-overwrite de v4), comentarios. Idempotencia en mutaciones. |
| **S2** | **Fotos** (cámara/galería) y **materiales** por OT — viven en el BFF, linkeados por `ticket_id`. Offline vía outbox. |
| **S3** | **Jornada** (abrir/cerrar con consentimiento) y **geolocalización** solo con jornada abierta (regla 6). |
| **S4** | **Ingesta** de comunicación de campo (comentarios) al **Company Brain de v5** (RAG/pgvector) vía worker. |

## Cómo correr

```bash
# BFF (Postgres + mock v4 + BFF) con Docker:
docker compose -f bff/docker-compose.yml up -d --build

# App Flutter apuntando al BFF (emulador Android):
cd app && flutter create . && flutter pub get
flutter run --dart-define=BFF_BASE_URL=http://10.0.2.2:8080
```

Credenciales del mock: `tecnico@isp.com` / `secret`, tenant cualquiera (p. ej. `isp-norte`).

## Verificar

```bash
# BFF: build + vet + tests (los de integración necesitan TEST_DATABASE_URL → Postgres)
cd bff && go vet ./... && go build ./... && go test ./...

# App: análisis + tests
cd app && flutter analyze && flutter test
```
