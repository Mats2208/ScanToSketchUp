# backend/supabase — backend real (plan gratis)

Realiza el contrato [`/v1`](../../shared/docs/CLOUD_API.md) con Supabase. Es el mismo contrato que el
mock (`backend/mock`), así que pasar de uno a otro es **solo cambiar la Base URL** del cliente
(`Settings.server_url`).

## Proyecto

- **Organización:** MeshToSketch
- **Proyecto ref:** `<your-project-ref>` · región `us-east-2` · **plan Free**
- **Base URL del contrato `/v1`:** `https://<your-project-ref>.supabase.co/functions/v1/api`
- Gestionado con el **MCP de Supabase** (no con la CLI): migraciones vía `apply_migration`, función
  vía `deploy_edge_function`.

## Piezas

- `migrations/0001_create_scans_and_storage.sql` — tabla `public.scans` + RLS por dueño + bucket
  privado `scans` + políticas de Storage (cada usuario ve solo lo suyo).
- `migrations/0002_harden_set_updated_at.sql` — fija `search_path` de la función (advisor).
- `migrations/0003_create_components.sql` — tabla `public.components` (biblioteca por usuario) + RLS +
  bucket privado `components` + políticas de Storage. Espeja `0001`.
- `functions/api/index.ts` — Edge Function que enruta todo `/v1`: auth por proxy a GoTrue, `scans` y
  `components` por RLS del usuario, blobs por Storage. Desplegada con `verify_jwt=false` porque la
  auth se valida en el cuerpo (login/refresh/google son públicos).

## Cómo se realiza cada endpoint

| Contrato | Implementación |
|---|---|
| `POST /v1/auth/login` / `refresh` | proxy a GoTrue `/auth/v1/token` (password / refresh_token) |
| `POST /v1/auth/logout` | `supa.auth.signOut()` |
| `GET /v1/scans` / `:id` | `select` sobre `public.scans` con el JWT del usuario (RLS filtra por dueño) |
| `GET /v1/scans/:id/download` | `storage.download` del objeto → bytes + `X-Content-SHA256` |
| `POST /v1/upload` | verifica SHA-256, `storage.upload` a `<uid>/<scanId>.scanpkg`, upsert de la fila |
| `DELETE /v1/scans/:id` · `PATCH` | borra fila+objeto · renombra `project_name` (RLS por dueño) |
| `GET/POST /v1/components` | lista / upsert metadata (thumb base64 inline) sobre `public.components` |
| `PUT/GET /v1/components/:id/skp` | sube/baja el `.skp` a `components/<uid>/<id>.skp` + `X-Content-SHA256` |
| `DELETE /v1/components/:id` | borra fila + `.skp` en Storage |

## Auth: email/contraseña y Google

- **Email/contraseña:** funciona ya (GoTrue). El validador de Supabase **rechaza dominios de test**
  (`.local`, `example.com`) en el signup público; para usuarios reales se usa un email válido, o se
  crea el usuario por SQL/admin (ver abajo).
- **Google SSO (loopback + PKCE):** **habilitado**. El provider Google está activo (client ID de
  Google Cloud), el callback registrado en Google es `https://<ref>.supabase.co/auth/v1/callback`.
  El flujo de escritorio:
  1. La extensión genera PKCE + state y levanta un loopback en `http://127.0.0.1:8765/callback`.
  2. `GET /v1/auth/google/start` → URL de `authorize` de Supabase (con nuestro `code_challenge` y
     `redirect_to` = loopback). La extensión la abre en el navegador (`UI.openURL`).
  3. Google → Supabase callback → Supabase redirige al loopback con `?code&state`.
  4. `POST /v1/auth/google/token` (`{code, codeVerifier, redirectUri}`) → `grant_type=pkce` → sesión.

  > **Requisito de config (una vez):** agregar `http://127.0.0.1:8765/callback` en
  > **Authentication → URL Configuration → Redirect URLs** del dashboard, o Supabase rechaza el
  > `redirect_to` al loopback. En iOS el SSO de Google es nativo y no usa este loopback.

## Crear un usuario de prueba (sin depender del mail)

El signup público valida el dominio. Para dev, crear un usuario confirmado por SQL (usa pgcrypto para
el hash bcrypt), como se hizo con `demo@example.com` / `demo1234`. Ver el bloque `do $$ ... $$` en el
historial de migraciones/ejecuciones, o crearlo desde Authentication → Users en el dashboard.

## Verificado end-to-end

`healthz`, login, `upload` (201), `scans` (RLS), `download` (SHA-256 coincide) y `checksum_mismatch`
(422) probados por curl **y** con el cliente Ruby de la extensión apuntando a la Base URL real, sin
cambios de código.

## Seguridad / notas

- El **service role key** nunca sale del entorno de la Edge Function (Supabase lo inyecta); no está en
  el repo. La **anon key** es pública por diseño.
- Los tokens son JWT de GoTrue (access corto + refresh), opacos para el cliente.
- Advisors de seguridad revisados; queda un warning pre-existente (`rls_auto_enable`) del proyecto base.
- Plan Free: suficiente para desarrollo. Al crecer, se paga o se migra (el contrato no cambia).
