# Upico-Flow — App (Flutter)

App de campo **offline-first** para técnicos de un ISP.

- **Sprint 0**: login real contra el BFF (JWT + refresh) y pantalla **"Mis OTs"**.
- **Sprint 1**: **motor offline** (cache SQLite + outbox + worker de sync), detalle de OT,
  cambio de estado y comentarios — todo funciona sin señal y sincroniza al volver la red.
- **Sprint 2**: **fotos** (cámara/galería, viven en el BFF) y **materiales** por OT, offline vía outbox.
- **Sprint 3**: **jornada** (abrir/cerrar con consentimiento) y **geolocalización** solo con jornada
  abierta; los pings van por el outbox (la jornada open/close es online).

> El móvil habla **solo JWT** con el BFF; nunca ve la cookie de UPICO v4.
> Contrato app ↔ BFF: [`../docs/API_CONTRACT.md`](../docs/API_CONTRACT.md).

## Stack

- Flutter (stable, null-safe), Material 3.
- `flutter_riverpod` (estado), `dio` (red), `flutter_secure_storage` (tokens), `go_router` (navegación).
- `sqflite` (cache + outbox local), `connectivity_plus` (online/offline), `uuid` (claves de idempotencia).
- **Sin codegen.** No hay `freezed`, `json_serializable`, `riverpod_generator` ni archivos `.g.dart`.
  Toda la (de)serialización JSON y todos los providers están escritos a mano.
  Corre con solo `flutter pub get` (no hace falta `build_runner`).
  > Nota: se usa **`sqflite` (SQL a mano) en lugar de `drift`** justamente para no depender de
  > `build_runner`/codegen — misma semántica offline-first (cache local + outbox), sin paso de generación.

## Motor offline (Sprint 1)

Patrón **outbox**: la UI siempre lee del cache local (SQLite); la red solo lo refresca.

- **Lecturas** (`TicketsRepository`): `cached*()` sirven la UI al instante; `refresh*()` traen del BFF y
  actualizan el cache. La lista y el detalle muestran el cache aunque no haya señal.
- **Mutaciones** (cambio de estado, comentarios): se aplican **optimistamente** al cache y se encolan en
  la tabla `outbox` (nunca se mandan inline). El técnico sigue trabajando offline.
- **Worker de sync** (`SyncService`/`SyncController`): drena el outbox en orden FIFO cuando vuelve la red
  (escucha `connectivity_plus`), estampando cada request con `Idempotency-Key` para que un reintento tras
  un ACK perdido **no duplique** nada (el BFF replaya la respuesta — ver `API_CONTRACT.md`).
- **Affordances**: banner de estado (`SyncBanner`), punto ámbar en OTs con cambios sin enviar, y badge
  **"sin enviar"** en comentarios optimistas.

## Requisitos

- Flutter SDK stable (≥ 3.19, Dart ≥ 3.3). Verificá con `flutter --version`.

## Cómo correr

```sh
# 0. (Una sola vez) Generar las carpetas de plataforma (android/ ios/ etc.).
#    Este repo trae solo lib/ + test/ + pubspec.yaml. `flutter create .` es
#    NO destructivo: respeta lib/, test/ y pubspec.yaml existentes.
flutter create .

# 1. Dependencias
flutter pub get

# 2. Ejecutar apuntando al BFF.
#    La URL base se inyecta por --dart-define=BFF_BASE_URL=<url> (sin barra final, sin /v1).
flutter run --dart-define=BFF_BASE_URL=http://10.0.2.2:8080
```

> `flutter pub get`, `flutter analyze` y `flutter test` **no** requieren las carpetas
> de plataforma; solo `flutter run` (que necesita un dispositivo/emulador) las pide.

### Probar en el navegador — demo web SIN instalar nada

Si no tenés el SDK de Flutter ni un emulador, podés ver la app en el navegador: se compila
**Flutter Web dentro de Docker** y se sirve con nginx. Solo abrís una URL.

```powershell
.\bff\dev-up.ps1            # 1) BFF arriba (Postgres + mock v4) en :8080
.\app\web-demo.ps1          # 2) compila + sirve la web en http://localhost:8082
# abrí http://localhost:8082 · login: tecnico@isp.com / secret · tenant: isp-norte
docker rm -f upico-web      # bajar la web
```

La app web habla con el BFF en `localhost:8080` (CORS habilitado). En web la DB local usa
SQLite-wasm (IndexedDB) y la captura de fotos usa el selector de archivos del navegador. Para la
experiencia completa offline/cámara/GPS, lo ideal sigue siendo un **móvil real**.

### Permisos de plataforma (tras `flutter create .`)

Las funciones de Sprint 2/3 necesitan permisos que se declaran en las carpetas de plataforma:

- **Cámara / Galería** (`image_picker`, Sprint 2):
  - iOS `ios/Runner/Info.plist`: `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`.
  - Android: el plugin ya declara lo necesario; para cámara, `<uses-permission android:name="android.permission.CAMERA"/>` si se requiere.
- **Ubicación** (`geolocator`, Sprint 3):
  - iOS: `NSLocationWhenInUseUsageDescription` (y `NSLocationAlwaysAndWhenInUseUsageDescription` si se usa en background).
  - Android: `ACCESS_FINE_LOCATION` / `ACCESS_COARSE_LOCATION` (y `ACCESS_BACKGROUND_LOCATION` solo si hace falta).
  - **La app solo pide ubicación con jornada abierta**; nada en background fuera de jornada.

### URL del BFF por plataforma

| Plataforma                 | `BFF_BASE_URL`            | Por qué                                              |
| -------------------------- | ------------------------ | --------------------------------------------------- |
| **Emulador Android**       | `http://10.0.2.2:8080`   | `10.0.2.2` es el `localhost` del host (**default**). |
| **Simulador iOS / Desktop**| `http://localhost:8080`  | El simulador comparte la red del host.              |
| **Dispositivo físico**     | `http://<IP-de-tu-PC>:8080` | Tienen que estar en la misma red.                |

Si no pasás `--dart-define`, se usa el default `http://10.0.2.2:8080` (emulador Android).

```sh
# Ejemplo para iOS simulator / desktop:
flutter run --dart-define=BFF_BASE_URL=http://localhost:8080
```

## Verificar (análisis + tests)

```sh
flutter pub get
flutter analyze
flutter test
```

- `ticket_parse_test.dart` — parseo de `Ticket.fromJson` (incl. fallbacks).
- `ticket_detail_parse_test.dart` — campos de detalle, round-trip al row de DB, `copyWith`, comentarios.
- `outbox_item_test.dart` — serialización del item de outbox (round-trip DB) y mapeo de `kind`.
- `status_chip_test.dart` — render del chip de estado y badge de prioridad.

## Estructura (feature-first)

```
lib/
  main.dart                       # abre la DB + ProviderScope override + arranca sync
  core/
    config/app_config.dart        # BFF_BASE_URL vía --dart-define
    storage/token_storage.dart    # secure_storage: access/refresh
    network/dio_client.dart       # dio + AuthInterceptor (bearer + refresh single-flight)
    router/app_router.dart        # go_router: auth + splash + /tickets/:id
    database/                     # sqflite: AppDatabase (esquema versionado v1-v3) + provider
    connectivity/                 # connectivity_plus → online/offline
    sync/                         # outbox (item/dao) + SyncService (tickets/fotos/materiales/geo) + SyncController
    geo/                          # GeoTracker (Geolocator, solo con jornada abierta)
  features/
    auth/      (data / domain / application / presentation)
    tickets/   (data[/local dao] / domain / application / presentation) — OT, comentarios, fotos, materiales
    jornada/   (data / domain / application / presentation) — abrir/cerrar + geo
  shared/
    widgets/status_chip.dart      # chip de estado alto contraste + badge de prioridad
    widgets/sync_banner.dart      # banner de estado del motor offline
    theme/app_theme.dart          # tema claro alto contraste, texto grande, targets ≥ 48dp
test/
  ticket_parse_test.dart · ticket_detail_parse_test.dart · outbox_item_test.dart · status_chip_test.dart
```

## Comportamiento de auth (resumen)

- Tokens en `flutter_secure_storage` (`access_token`, `refresh_token`).
- `AuthInterceptor`:
  - Adjunta `Authorization: Bearer <access>` salvo en `/v1/auth/login` y `/v1/auth/refresh`.
  - Ante `401` (en endpoint no-auth, no reintentado): llama `POST /v1/auth/refresh` **una vez**
    con _single-flight lock_, guarda el par nuevo y reintenta la request original.
    Si el refresh falla → limpia tokens y pasa a `unauthenticated` (vuelve al login).
- `go_router`: sin auth → `/login`; autenticado en `/login` → `/`; estado `unknown` → splash.

## Notas / supuestos

- En el boot, si hay un access token guardado se asume sesión válida y se entra directo a
  "Mis OTs" **sin** persistir el perfil de usuario (el contrato de Sprint 0 no expone un endpoint
  `GET /me`). Si el token está vencido, el interceptor refresca o fuerza el logout en la primera
  llamada a `GET /v1/tickets`.
- Las fechas se formatean sin `intl` (`dd/MM HH:mm`, hora local) para mantener la lista de
  dependencias acotada.
```
