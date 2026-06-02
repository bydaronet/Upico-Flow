# UPICO v4 — contrato operativo conocido (lo que consume el BFF)

> ℹ️ **Contrato CONFIRMADO contra el código real de v4/v5.** Ver
> [`UPICO_V4_V5_CONTRATO_REAL.md`](./UPICO_V4_V5_CONTRATO_REAL.md) (diagnóstico con evidencia) y
> [`UPICO_V4_FLOW_CAMBIOS.md`](./UPICO_V4_FLOW_CAMBIOS.md) (cambios aplicados a v4 para Flow). Lo más
> importante que cambió respecto de los supuestos iniciales: **el PATCH de tickets es PARCIAL real
> (COALESCE), ya NO full-overwrite**; v4 usa **snake_case** en la superficie Flow; los comentarios
> usan `content`; el login anida el perfil en `user`.

> Fuente: confirmado por el dueño del proyecto. UPICO v4 es **producción**; por defecto solo se consume.
> v5 ("Company Brain") es la capa IA/RAG y es otro target (Sprint 4+), no esta API.

## Auth
- Base: `/api/v1`. Header **obligatorio en cada request**: `X-Tenant-ID: <tenant>`.
- `POST /api/v1/auth/login` — body `{email, password}` + `X-Tenant-ID` → respuesta con `Set-Cookie: upico_session=...`.
- Sin token ni API-key. La cookie `upico_session` dura ~**24h**; luego v4 responde **401**.
- Cada request siguiente: `Cookie: upico_session=...` **y** `X-Tenant-ID`.
- **CONFIRMADO:** el login devuelve el perfil **anidado en `user`**: `{ "user": { id, email, name, role } }`.
  El BFF toma `user.id` como `assignedTo`. También existe `GET /api/v1/auth/me` (mismo shape).
  `X-Tenant-ID`: si falta, v4 cae al tenant por defecto `isp-demo`; la sesión queda atada a su tenant
  (mandar otro `X-Tenant-ID` → 401, no da acceso cruzado). Cookie 24h, 401 al expirar, **sin refresh**.

## Tickets (OT) — `/api/v1/tickets`
| Acción (app) | Endpoint v4 |
|---|---|
| Listar / "mis OTs" | `GET /tickets?assignedTo=<userId>&status=&category=&priority=&customerId=&search=&page=&limit=` |
| Abrir una OT | `GET /tickets/{id}` |
| Crear OT | `POST /tickets` |
| Cambiar estado / reasignar | `PATCH /tickets/{id}` — **parcial real (COALESCE)** |
| Comentar | `POST /tickets/{id}/comments` |
| Stats | `GET /tickets/stats` |

### Modelo de OT (campos relevantes, snake_case en v4)
- `id`, `title`, `description`
- `status` ∈ {`abierto`, `en_progreso`, `esperando`, `resuelto`, `cerrado`}
- `category` ∈ {`instalacion`, `averia`, `corte`, `reconexion`, `mantenimiento`, `reclamo`, `consulta`, `general`}
- `priority` ∈ {`baja`, `media`, `alta`, `urgente`}
- `assigned_to` (→ "mis OTs"), `customer_id`, `service_id`
- `scheduled_date` (agenda de visita), `resolved_at` (se setea solo al pasar a `resuelto`)
- comentarios con flag `is_internal` (nota interna del técnico vs. visible al cliente)

### PATCH parcial (cambiar estado) — ✅ resuelto en v4
~~El PATCH era full-overwrite~~. **v4 ya hace PATCH PARCIAL real (COALESCE)**: solo se pisan las
columnas presentes en el body; lo omitido no se toca. El BFF **forwarda el cambio parcial directo**
(snake_case), sin read-modify-write. `{ "status": "resuelto" }` cierra la OT sin tocar nada más;
v4 setea `resolved_at` solo. Enum inválido → **400**. (Detalle: `UPICO_V4_FLOW_CAMBIOS.md` §4.2.)
> Limitación: COALESCE **no blanquea** — mandar `"assigned_to": ""` se ignora (no desasigna).
> UUID/fecha mal formados → 500: el BFF valida enums client-side; conviene validar UUIDs/fechas también.

## Lo que v4 NO captura nativamente (vive en el BFF, linkeado por `ticket_id`)
- Fotos / adjuntos de la OT (evidencia antes/después, foto de cierre). → **Sprint 2**
- Firma / conformidad del cliente al cerrar. → Sprint 2/3
- Check-in en sitio / geo (lat-lng, hora entrada/salida). v4 solo tiene `scheduled_date` + `resolved_at`. → **Sprint 3**
- Materiales / insumos usados. → **Sprint 2**
- Cola offline + sync (la app pierde señal; BFF→v4 es siempre online). → **Sprint 1**

## Mapeo de estados (app ↔ v4) — para Sprint 1
| UI (técnico) | v4 `status` |
|---|---|
| Pendiente | `abierto` |
| En curso | `en_progreso` |
| Finalizada | `resuelto` |

(`esperando` y `cerrado` existen en v4; se mapearán cuando la UI los exponga.)
