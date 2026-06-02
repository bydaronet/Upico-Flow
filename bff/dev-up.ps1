# dev-up.ps1 — local dev stack (Postgres + mock v4 + BFF) WITHOUT the Docker
# image build. It compiles static binaries with the golang image and runs them
# in tiny alpine containers. Handy when `docker compose --build` can't run (e.g.
# a TLS-intercepting corporate proxy blocks module/apk downloads inside the
# build): if a CA bundle exists at ../.docker-ca/corp-ca.crt it is mounted so
# `go build` trusts the proxy; otherwise it builds normally.
#
# Usage:   .\bff\dev-up.ps1            # BFF on http://localhost:8080
#          .\bff\dev-up.ps1 -Port 9090
# Stop:    .\bff\dev-down.ps1
#
# Login (mock v4): tecnico@isp.com / secret · tenant: anything (e.g. isp-norte)
param(
  [int]$Port = 8080
)
$ErrorActionPreference = 'Stop'

$bff  = $PSScriptRoot
$root = Split-Path $bff -Parent
$bin  = Join-Path $bff 'bin'
$ca   = Join-Path $root '.docker-ca\corp-ca.crt'

# Mount the corp CA into the build container only if it's present.
$caMount = @()
$caEnv   = @()
if (Test-Path $ca) {
  $caMount = @('-v', "${ca}:/certs/corp-ca.crt:ro")
  $caEnv   = @('-e', 'SSL_CERT_FILE=/certs/corp-ca.crt')
  Write-Host "[dev-up] using corp CA bundle: $ca"
}

Write-Host "[dev-up] building binaries (server + mockv4)..."
docker run --rm @caEnv -e GOSUMDB=off @caMount `
  -v "${bff}:/app" -v upico_gomod:/go/pkg/mod -w /app golang:1.23 `
  sh -c "mkdir -p bin && CGO_ENABLED=0 go build -o bin/server ./cmd/server && CGO_ENABLED=0 go build -o bin/mockv4 ./cmd/mockv4"
if ($LASTEXITCODE -ne 0) { throw "build failed" }

Write-Host "[dev-up] starting containers..."
docker network create upico-dev 2>$null | Out-Null
docker rm -f upico-pg upico-mock upico-bff 2>$null | Out-Null

docker run -d --name upico-pg --network upico-dev `
  -e POSTGRES_USER=upico -e POSTGRES_PASSWORD=upico -e POSTGRES_DB=upico `
  postgres:16-alpine | Out-Null

docker run -d --name upico-mock --network upico-dev -v "${bin}:/bin2:ro" `
  -e MOCKV4_ADDR=":8081" alpine:3.20 /bin2/mockv4 | Out-Null

Write-Host "[dev-up] waiting for Postgres..."
foreach ($i in 1..30) {
  docker exec upico-pg pg_isready -U upico 2>&1 | Out-Null
  if ($LASTEXITCODE -eq 0) { break }
  Start-Sleep 1
}

docker run -d --name upico-bff --network upico-dev -p "${Port}:8080" -v "${bin}:/bin2:ro" `
  -e BFF_HTTP_ADDR=":8080" `
  -e DATABASE_URL="postgres://upico:upico@upico-pg:5432/upico?sslmode=disable" `
  -e JWT_SECRET="dev-secret-change-me-please-32bytes-min" `
  -e BFF_CRED_KEY="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" `
  -e UPICO_V4_BASE_URL="http://upico-mock:8081" `
  -e UPLOAD_DIR="/tmp/uploads" `
  alpine:3.20 /bin2/server | Out-Null

Start-Sleep 2
try {
  $health = (Invoke-WebRequest -UseBasicParsing "http://localhost:$Port/healthz").Content
  Write-Host "[dev-up] BFF up on http://localhost:$Port  healthz=$health"
  Write-Host "[dev-up] login: tecnico@isp.com / secret  ·  tenant: isp-norte"
} catch {
  Write-Host "[dev-up] BFF container started but health check failed; logs:"
  docker logs upico-bff 2>&1 | Select-Object -Last 15
}
