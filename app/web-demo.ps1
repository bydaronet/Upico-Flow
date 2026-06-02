# web-demo.ps1 — builds the Flutter app for the WEB and serves it, so you can
# open it in a browser with NOTHING installed locally (Flutter runs inside
# Docker). The app talks to the BFF at $BffUrl (default http://localhost:8080),
# so start the BFF first (bff\dev-up.ps1).
#
# Usage:   .\app\web-demo.ps1                 # serves on http://localhost:8082
#          .\app\web-demo.ps1 -Port 3001 -BffUrl http://localhost:8080
# Stop:    docker rm -f upico-web
#
# Note: some host ports (e.g. 8090/8091) are grabbed by a corporate agent here;
# 8082 and 3001 are known-good. Login (mock v4): tecnico@isp.com / secret.
param(
  [int]$Port = 8082,
  [string]$BffUrl = "http://localhost:8080"
)
$ErrorActionPreference = 'Stop'

$app  = $PSScriptRoot
$root = Split-Path $app -Parent
$ca   = Join-Path $root '.docker-ca\corp-ca.crt'
$web  = Join-Path $app 'build\web'

# Mount the corp CA into the build container if present (TLS-intercepting proxy).
$caMount = @()
$caInject = ''
if (Test-Path $ca) {
  $caMount = @('-v', "${ca}:/certs/corp-ca.crt:ro")
  $caInject = 'cat /certs/corp-ca.crt >> /etc/ssl/certs/ca-certificates.crt && export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt &&'
  Write-Host "[web-demo] using corp CA bundle: $ca"
}

Write-Host "[web-demo] building Flutter Web (BFF=$BffUrl)... this takes a few minutes"
$build = "$caInject git config --global --add safe.directory /app; " +
         "flutter create --platforms=web --project-name upico_flow . >/dev/null 2>&1 && " +
         "flutter pub get >/dev/null 2>&1 && " +
         "dart run sqflite_common_ffi_web:setup >/dev/null 2>&1 && " +
         "flutter build web --release --dart-define=BFF_BASE_URL=$BffUrl"
docker run --rm @caMount -v "${app}:/app" -v upico_pubcache:/root/.pub-cache -w /app `
  ghcr.io/cirruslabs/flutter:stable sh -c $build
if ($LASTEXITCODE -ne 0) { throw "web build failed" }

Write-Host "[web-demo] serving build/web with nginx on port $Port"
docker rm -f upico-web 2>$null | Out-Null
docker run -d --name upico-web -p "${Port}:80" -v "${web}:/usr/share/nginx/html:ro" nginx:alpine | Out-Null
Start-Sleep 2
Write-Host ""
Write-Host "[web-demo] Open  http://localhost:$Port  in your browser." -ForegroundColor Green
Write-Host "[web-demo] Login: tecnico@isp.com / secret  ·  tenant: isp-norte"
Write-Host "[web-demo] (make sure the BFF is up: .\bff\dev-up.ps1)"
