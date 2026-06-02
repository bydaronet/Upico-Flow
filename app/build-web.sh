#!/bin/sh
# Builds the Flutter Web bundle into build/web. Run inside the cirruslabs/flutter
# Docker image (see web-demo.ps1). Steps:
#   1. (optional) trust a corp CA mounted at /certs/corp-ca.crt
#   2. generate the web/ scaffolding + deps
#   3. copy the sqlite3 wasm/worker assets for the web DB
#   4. build with self-hosted CanvasKit (--no-web-resources-cdn) so the app needs
#      no CDN/cert at runtime
#   5. overwrite sqlite3.wasm with the version matching the resolved `sqlite3`
#      Dart package (the setup step ships an older wasm → ABI mismatch otherwise)
#
# Env: BFF_BASE_URL (default http://localhost:8080)
set -e

if [ -f /certs/corp-ca.crt ]; then
  cat /certs/corp-ca.crt >> /etc/ssl/certs/ca-certificates.crt
  export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
fi
: "${BFF_BASE_URL:=http://localhost:8080}"
cd /app
git config --global --add safe.directory /app 2>/dev/null || true

echo "[build-web] generating web scaffolding + deps"
flutter create --platforms=web --project-name upico_flow . >/dev/null 2>&1
# `flutter create` drops a template test that references a non-existent MyApp.
rm -f test/widget_test.dart
flutter pub get >/dev/null 2>&1
dart run sqflite_common_ffi_web:setup >/dev/null 2>&1

echo "[build-web] building (BFF_BASE_URL=$BFF_BASE_URL)"
flutter build web --release --no-web-resources-cdn --dart-define=BFF_BASE_URL="$BFF_BASE_URL" >/dev/null 2>&1

# Align the web SQLite wasm with the resolved Dart bindings.
V=$(flutter pub deps 2>/dev/null | grep -oE 'sqlite3 [0-9.]+' | head -1 | awk '{print $2}')
echo "[build-web] aligning sqlite3.wasm to dart bindings $V"
if curl -fsSL -o build/web/sqlite3.wasm "https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-$V/sqlite3.wasm"; then
  echo "[build-web] sqlite3.wasm OK ($(wc -c < build/web/sqlite3.wasm) bytes)"
else
  echo "[build-web] WARNING: could not fetch sqlite3-$V wasm; the web DB may fail"
fi
echo "[build-web] done -> build/web"
