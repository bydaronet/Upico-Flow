# Upico-Flow — App (Flutter)

App de campo **offline-first** para técnicos de un ISP. **Sprint 0**: login real contra el
BFF (JWT + refresh) y pantalla **"Mis OTs"**.

> El móvil habla **solo JWT** con el BFF; nunca ve la cookie de UPICO v4.
> Contrato app ↔ BFF: [`../docs/API_CONTRACT.md`](../docs/API_CONTRACT.md).

## Stack

- Flutter (stable, null-safe), Material 3.
- `flutter_riverpod` (estado), `dio` (red), `flutter_secure_storage` (tokens), `go_router` (navegación).
- **Sin codegen.** No hay `freezed`, `json_serializable`, `riverpod_generator` ni archivos `.g.dart`.
  Toda la (de)serialización JSON y todos los providers están escritos a mano.
  Corre con solo `flutter pub get` (no hace falta `build_runner`).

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
- `status_chip_test.dart` — render del chip de estado y badge de prioridad.

## Estructura (feature-first)

```
lib/
  main.dart                       # ProviderScope + MaterialApp.router + tema
  core/
    config/app_config.dart        # BFF_BASE_URL vía --dart-define
    storage/token_storage.dart    # secure_storage: access/refresh
    network/dio_client.dart       # dio + AuthInterceptor (bearer + refresh single-flight)
    router/app_router.dart        # go_router con redirect de auth + splash
  features/
    auth/      (data / domain / application / presentation)
    tickets/   (data / domain / application / presentation)
  shared/
    widgets/status_chip.dart      # chip de estado alto contraste + badge de prioridad
    theme/app_theme.dart          # tema claro alto contraste, texto grande, targets ≥ 48dp
test/
  ticket_parse_test.dart
  status_chip_test.dart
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
