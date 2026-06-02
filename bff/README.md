# Upico-Flow BFF (Sprint 0)

Backend-for-frontend in Go for **Upico-Flow** — the offline-first field-tech app for an ISP.
Sprint 0 scope: **auth (JWT + rotating refresh) + a tickets proxy** in front of the UPICO v4 ERP.

The mobile app speaks **only JWT** with this BFF. The BFF translates JWT ↔ the v4
`upico_session` cookie (+ `X-Tenant-ID`) and performs a **transparent re-login** to v4 when
that cookie (~24 h) expires — invisible to the app.

Module path: `github.com/bydaronet/upico-flow/bff` · Go **1.23**.

---

## Layout

```
bff/
  cmd/server/main.go          # BFF entrypoint: config, db pool, migrations, router, graceful shutdown
  cmd/mockv4/main.go          # standalone mock of UPICO v4 (port 8081) for local dev
  internal/config/            # env load + validation (stdlib only)
  internal/store/             # pgxpool, embed.FS migration runner, repos (users, v4_sessions, refresh_tokens)
  internal/crypto/            # AES-256-GCM seal/open for v4 passwords at rest
  internal/auth/              # access JWT (HS256) + rotating refresh tokens with reuse detection
  internal/upico/             # v4 HTTP client: X-Tenant-ID + cookie; 401 -> one transparent re-login
  internal/session/           # per-user v4 session manager (singleflight re-login, persisted to DB)
  internal/httpapi/           # chi router, handlers, JWT middleware, JSON error envelope
  migrations/0001_init.sql    # schema (embedded)
  Dockerfile                  # multi-stage; targets `server` and `mockv4`
  docker-compose.yml          # postgres + mockv4 + bff
  .env.example                # documented env
```

---

## Environment variables

Copy `.env.example` → `.env` and fill real secrets. **Never commit a real `.env`.**

| Var                 | Example                                                       | Notes |
|---------------------|---------------------------------------------------------------|-------|
| `BFF_HTTP_ADDR`     | `:8080`                                                       | BFF listen address. |
| `DATABASE_URL`      | `postgres://upico:upico@postgres:5432/upico?sslmode=disable`  | pgx URL. Host is `postgres` under compose, `localhost` when running manually. |
| `JWT_SECRET`        | `change-me-…` (≥16 bytes)                                     | HS256 signing secret for access tokens. |
| `ACCESS_TOKEN_TTL`  | `15m`                                                         | Go duration. Drives `expiresIn`. |
| `REFRESH_TOKEN_TTL` | `720h`                                                        | Go duration (30 days). |
| `BFF_CRED_KEY`      | base64 of **exactly 32 bytes**                                | AES-256 key for v4 passwords at rest. Generate: `openssl rand -base64 32`. The sample in `.env.example` is 32 zero bytes — **DEV ONLY, regenerate**. |
| `UPICO_V4_BASE_URL` | `http://mockv4:8081`                                          | Base URL of UPICO v4 (the mock in dev). |
| `V4_SESSION_TTL`    | `24h`                                                         | Assumed cookie lifetime when v4 omits an explicit expiry. |

---

## Run with Docker Compose (Docker must be healthy)

```bash
docker compose -f bff/docker-compose.yml up -d --build
# tear down (including the pg volume):
docker compose -f bff/docker-compose.yml down -v
```

Brings up Postgres (16), the mock v4 (8081), and the BFF (8080). The BFF waits for both
dependencies to be healthy, then runs migrations on startup.

## Run manually (no Docker)

```bash
cd bff
go mod tidy                       # resolves + writes go.sum (not committed in the scaffold)

# 1) Postgres must be reachable at DATABASE_URL (e.g. a local docker run of postgres:16).
# 2) Start the mock v4:
MOCKV4_ADDR=":8081" go run ./cmd/mockv4

# 3) In another shell, start the BFF with env set (example):
export BFF_HTTP_ADDR=":8080"
export DATABASE_URL="postgres://upico:upico@localhost:5432/upico?sslmode=disable"
export JWT_SECRET="dev-secret-change-me-please-32bytes-min"
export ACCESS_TOKEN_TTL="15m"
export REFRESH_TOKEN_TTL="720h"
export BFF_CRED_KEY="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="   # dev only
export UPICO_V4_BASE_URL="http://localhost:8081"
export V4_SESSION_TTL="24h"
go run ./cmd/server
```

> Note: `go.sum` is intentionally **not** in the scaffold. `go.mod` pins explicit `require`
> versions; `go mod tidy` generates and verifies `go.sum`. The Docker build runs
> `go mod download all` and tolerates a missing `go.sum` via a glob `COPY`.

---

## LATER verification commands (you cannot run these here; run them once Go/Docker work)

### Build + vet + test

```bash
cd bff
go mod tidy && go vet ./... && go build ./... && go test ./...
```

- `internal/crypto`, `internal/auth`, `internal/upico` unit tests run with **no** external
  dependencies. The `upico` tests assert exactly **one** re-login under concurrent 401s.
- `internal/httpapi` has a DB-backed happy-path test that **skips** unless `TEST_DATABASE_URL`
  is set:
  ```bash
  TEST_DATABASE_URL="postgres://upico:upico@localhost:5432/upico?sslmode=disable" go test ./internal/httpapi/...
  ```
  Run `-race` for the concurrency tests: `go test -race ./...`.

### End-to-end curl flow (against the running stack)

The mock accepts `tecnico@isp.com` / `secret` and requires a non-empty `X-Tenant-ID`.

```bash
# 1) Login -> tokens
LOGIN=$(curl -s -X POST http://localhost:8080/v1/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"tecnico@isp.com","password":"secret","tenantId":"isp-norte"}')
echo "$LOGIN"

ACCESS=$(echo "$LOGIN"  | jq -r .accessToken)
REFRESH=$(echo "$LOGIN" | jq -r .refreshToken)

# 2) List my tickets (proxied to v4 with assignedTo + cookie)
curl -s http://localhost:8080/v1/tickets -H "Authorization: Bearer $ACCESS" | jq

# 3) Rotate the refresh pair (old token is revoked; reuse would revoke the chain)
curl -s -X POST http://localhost:8080/v1/auth/refresh \
  -H 'Content-Type: application/json' \
  -d "{\"refreshToken\":\"$REFRESH\"}" | jq

# 4) Force the v4 cookie to expire, then hit tickets again.
#    /__admin/expire is a MOCK-ONLY affordance (not part of real v4). It invalidates
#    all cookies so the next /v1/tickets makes v4 answer 401 -> the BFF re-logins
#    transparently (singleflight) and retries -> the app still gets 200.
curl -s -X POST http://localhost:8081/__admin/expire | jq
curl -s http://localhost:8080/v1/tickets -H "Authorization: Bearer $ACCESS" | jq
#    ^ Still 200: transparent re-login happened inside the BFF.

# Liveness
curl -s http://localhost:8080/healthz | jq
```

---

## API surface (Sprint 0)

| Method | Path                | Auth        | Purpose |
|--------|---------------------|-------------|---------|
| POST   | `/v1/auth/login`    | none        | Login via v4; returns access JWT + refresh + user. |
| POST   | `/v1/auth/refresh`  | none        | Rotate the token pair (reuse → chain revoke). |
| GET    | `/v1/tickets`       | Bearer JWT  | "My OTs" — proxied to v4 `GET /api/v1/tickets?assignedTo=…`. |
| GET    | `/healthz`          | none        | Liveness `{ "status": "ok" }`. |

Errors are JSON `{ "error": { "code": "...", "message": "..." } }` per `docs/API_CONTRACT.md`.

### Documented assumptions about v4 (open questions in `docs/UPICO_V4.md`)

1. **Login user id field:** v4's `POST /api/v1/auth/login` response body returns the
   technician's id under **`userId`** (the client also falls back to `id`). The mock returns
   `userId`. If real v4 differs (e.g. requires `GET /api/v1/auth/me`), only
   `internal/upico/client.go` `Login` needs to change.
2. **Tickets list envelope:** v4's `GET /api/v1/tickets` wraps the array under **`data`** with
   `page` / `limit` / `total` siblings. The mock returns this exact shape; the handler maps
   snake_case (`assigned_to`, `customer_id`, `scheduled_date`) → camelCase DTO.
