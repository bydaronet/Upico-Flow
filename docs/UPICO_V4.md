# UPICO v4 — contrato operativo conocido (lo que consume el BFF)

> Fuente: confirmado por el dueño del proyecto. UPICO v4 es **producción**; por defecto solo se consume.
> v5 ("Company Brain") es la capa IA/RAG y es otro target (Sprint 4+), no esta API.

## Auth
- Base: `/api/v1`. Header **obligatorio en cada request**: `X-Tenant-ID: <tenant>`.
- `POST /api/v1/auth/login` — body `{email, password}` + `X-Tenant-ID` → respuesta con `Set-Cookie: upico_session=...`.
- Sin token ni API-key. La cookie `upico_session` dura ~**24h**; luego v4 responde **401**.
- Cada request siguiente: `Cookie: upico_session=...` **y** `X-Tenant-ID`.
- **A confirmar contra v4 real:** ¿la respuesta de `/auth/login` devuelve el `userId`/perfil del técnico?
  Si no, buscar `GET /api/v1/auth/me` (o equivalente). El `userId` es necesario para `assignedTo`.

## Tickets (OT) — `/api/v1/tickets`
| Acción (app) | Endpoint v4 |
|---|---|
| Listar / "mis OTs" | `GET /tickets?assignedTo=<userId>&status=&category=&priority=&customerId=&search=&page=&limit=` |
| Abrir una OT | `GET /tickets/{id}` |
| Crear OT | `POST /tickets` |
| Cambiar estado / reasignar | `PATCH /tickets/{id}` ⚠️ **full-overwrite** |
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

### ⚠️ Gotcha del PATCH (crítico para "cambiar estado")
`PATCH /tickets/{id}` **pisa TODAS las columnas**:
```sql
UPDATE tickets SET customer_id=$1, service_id=$2, assigned_to=$3,
  title=$4, description=$5, category=$6, priority=$7, status=$8, scheduled_date=$9 ...
```
Si el BFF manda solo `{ "status": "resuelto" }`, **borra** título, cliente, categoría, etc.
**Solución obligatoria: read-modify-write** en el BFF (GET → mergear el cambio → PATCH objeto completo).
Si en el futuro se tocan muchos tickets, vale extender v4 desde adentro con un PATCH parcial real
(COALESCE) — pero eso es modificar v4, requiere confirmación explícita (ver regla 7 de CLAUDE.md).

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
