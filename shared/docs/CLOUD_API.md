# Cloud API `/v1` — ScanToSketchUp

Contrato de la **infraestructura de nube propia** que reemplaza el transporte manual por Google Drive.
Es compartido entre el **productor iOS** (sube escaneos) y el **consumidor SketchUp/Windows** (lista y
descarga). Este documento es la **fuente de verdad** del transporte.

> **Ámbito.** Este contrato es **aditivo y ortogonal** al formato `.scanpkg`. El transporte no cambia
> el paquete: sube y baja los **mismos bytes** que hoy viajan por Drive. Por eso **no** requiere una
> entrada en [`CONTRACT_CHANGE_PROPOSALS.md`](CONTRACT_CHANGE_PROPOSALS.md) — el formato `.scanpkg`
> sigue congelado en `0.1.0` ([`SCANPKG_SPEC.md`](SCANPKG_SPEC.md)). Lo **nuevo** es la *metadata de
> escaneo* de la nube, definida acá.

> **Decisión de diseño.** Ambos clientes hablan esta API `/v1` **propia**, no el REST nativo del
> backend. El backend (Supabase: Auth + Postgres + Storage) es un **detalle de implementación** detrás
> de `/v1`. Esto simplifica el mock local, desacopla a los clientes de los detalles del proveedor, y
> permite el flujo OAuth loopback de escritorio. Ver `apiVersion` abajo para evolución.

---

## 1. Convenciones

- **Base URL:** configurable por cliente. Mock local por defecto: `http://127.0.0.1:8787`.
  Producción (follow-up): `https://<proyecto>.<dominio>` sobre **TLS**.
- **`apiVersion`:** `v1`. Todas las rutas cuelgan de `/v1` (excepto `/healthz`). Un cambio
  incompatible bumpea a `/v2`; los clientes rechazan una mayor que no entienden.
- **Auth:** header `Authorization: Bearer <accessToken>` en todo endpoint autenticado.
- **Content-Type:** JSON (`application/json`) salvo el cuerpo binario de upload/download.
- **Unidades de tamaño:** bytes (enteros).
- **Fechas:** ISO-8601 con zona (`2026-07-01T14:03:22Z`).
- **Envelope de error** (cualquier status ≥ 400):

  ```json
  { "error": { "code": "checksum_mismatch", "message": "descripción legible" } }
  ```

  Códigos: `invalid_credentials`, `unauthorized`, `token_expired`, `not_found`,
  `checksum_mismatch`, `payload_too_large`, `bad_request`, `internal`.

  **Garantizado:** un body JSON vacío o malformado en cualquier endpoint que espera JSON →
  siempre `400 bad_request` (nunca se interpreta como objeto vacío, nunca se propaga como otro
  código). Mock y producción se comportan igual acá.

---

## 2. Sesión

Forma que devuelven **todos** los endpoints de auth:

```json
{
  "accessToken":  "<opaco>",
  "refreshToken": "<opaco>",
  "tokenType":    "Bearer",
  "expiresAt":    "2026-07-01T15:03:22Z",
  "user": { "id": "<uuid>", "email": "user@example.com" }
}
```

- `accessToken` es de **vida corta** (mock: 1 h). El cliente lo refresca en `expires_soon?`
  (~60 s de buffer), no al vencer exacto (tolerancia a clock skew).
- Los tokens son **opacos** para el cliente: no se parsean. En producción serán los JWT de GoTrue,
  pero eso es transparente.
- El cliente **nunca** expone tokens en UI/logs. En SketchUp se persisten vía el store de settings
  (registro de Windows, texto plano) — por eso son de vida corta.

---

## 3. Endpoints de autenticación

### `POST /v1/auth/login`
Cuerpo: `{ "email": "...", "password": "..." }` → `200` **Sesión** | `401 invalid_credentials`.

### `POST /v1/auth/refresh`
Cuerpo: `{ "refreshToken": "..." }` → `200` **Sesión** (nuevos tokens) | `401 token_expired`.

### `POST /v1/auth/logout`
Bearer. Cuerpo vacío → `204`. Invalida el refresh token del lado servidor.

### Google SSO (loopback + PKCE, para escritorio)
El cliente de escritorio genera `code_verifier` (base64url aleatorio),
`code_challenge = base64url(SHA256(code_verifier))` y un `state`; levanta un servidor loopback en
`http://127.0.0.1:<puerto>/callback`.

- **`GET /v1/auth/google/start`** — query: `redirect_uri`, `code_challenge`,
  `code_challenge_method=S256`, `state` → `200 { "authorizationUrl": "<url>" }`.
  El cliente abre `authorizationUrl` en el navegador del sistema. Tras el consentimiento, el backend
  redirige (302) a `redirect_uri` con `?code=<code>&state=<state>`.
- **`POST /v1/auth/google/token`** — cuerpo:
  `{ "code": "...", "codeVerifier": "...", "redirectUri": "..." }` → `200` **Sesión** |
  `400 bad_request` (state/PKCE inválido).

> **iOS y Google:** iOS reusa estos mismos endpoints `/v1/auth/google/*` con
> `ASWebAuthenticationSession` y un **custom URL scheme** como `redirect_uri` (ej.
> `scantosketchup://auth`) — no necesita SDK de Google. El `accessToken` resultante sirve de Bearer
> para `/v1/upload`.
>
> **Allowlist con wildcard.** `google/start` anexa `?state=…` al `redirect_uri` (→ `redirect_to`), así
> que el destino real lleva query (`scantosketchup://auth?state=…&code=…`). El backend valida el
> `redirect_to` contra su allowlist **incluyendo la query**, por lo que una entrada exacta no matchea:
> hay que allowlistear con **comodín** (ej. `scantosketchup://**`, `http://127.0.0.1:8765/**`). En
> Supabase: *Authentication → URL Configuration → Redirect URLs*.

### `POST /v1/auth/apple` (Sign in with Apple)
Token-based (App Store 4.8 — obligatorio si se ofrece login social de terceros). Público, sin Bearer,
como Google. iOS obtiene el `identityToken` (JWT firmado por Apple) del `ASAuthorization` y lo canjea
acá por sesión, vía el id_token grant de GoTrue (provider `apple`).

Cuerpo:
`{ "identityToken": "<JWT firmado por Apple>", "nonce": "<nonce en claro>", "fullName": "..." }`
— `nonce` opcional pero recomendado (su SHA256 va dentro del token; GoTrue lo valida). `fullName` sólo
llega en el primer login y es opcional. → `200` **Sesión** | `400 bad_request` (identityToken/nonce
inválidos) | `401 invalid_credentials` (Apple rechazó el token).

> El email de la sesión puede ser un **relay privado** `@privaterelay.appleid.com` — es válido.
>
> **Config previa (dashboard, no código):** en *Apple Developer* habilitar "Sign in with Apple" para el
> App ID y crear Services ID + Key (.p8); en *Supabase → Auth → Providers → Apple* cargar Services ID +
> Team ID + Key ID + private key. Sin esto, el id_token grant de GoTrue rechaza el token.

### Apple SSO web (loopback + PKCE, para la extensión de escritorio)
Espeja el flujo de Google (mismo mecanismo loopback + PKCE), para que un usuario que se registró con
**Apple** en el teléfono pueda entrar también en la extensión SketchUp y ver sus scans (owner-scoped).
Distinto del `POST /v1/auth/apple` native de arriba (ese es token-based, iOS).

- **`GET /v1/auth/apple/start`** — query: `redirect_uri`, `code_challenge`, `code_challenge_method=S256`,
  `state` → `200 { "authorizationUrl": "<url>" }`. Idéntico a `google/start` pero `provider=apple`.
- **`POST /v1/auth/apple/token`** — cuerpo: `{ "code": "...", "codeVerifier": "...", "redirectUri": "..." }`
  → `200` **Sesión** | `400 bad_request`. El intercambio PKCE es provider-agnóstico (igual que Google).

> **Config (Supabase + Apple, la hace el operador del despliegue):** el Services ID propio (p. ej. `com.tuorg.app.signin`) con Web Auth
> (domains + return URL = `https://<ref>.supabase.co/auth/v1/callback`), el **Secret Key (for OAuth)** (JWT
> del `.p8`) cargado en el provider Apple, y el Services ID agregado a **Client IDs** de Supabase. El
> loopback `http://127.0.0.1:<puerto>/**` ya está en la allowlist (mismo comodín que Google).

### `DELETE /v1/account` (borrado de cuenta)
Bearer. Cuerpo vacío (opcional `{ "confirm": true }` — la confirmación real la hace la UI). El dueño del
token se borra a sí mismo, todo o nada (App Store 5.1.1(v)): purga sus **scans** (+ objetos en Storage),
**carpetas** y **componentes** (+ `.skp` en Storage), y elimina el usuario de GoTrue (admin, service-role
del lado servidor). → `204 No Content` | `401 unauthorized` | `500 internal` (falló el borrado).

---

## 4. Metadata de escaneo (objeto `scan`)

Contrato **nuevo** de la nube (no afecta `.scanpkg`):

```json
{
  "id":            "<scanId, UUID>",
  "projectName":   "Cocina PB",
  "createdAt":     "2026-07-01T14:03:22Z",
  "updatedAt":     "2026-07-01T14:03:22Z",
  "sizeBytes":     11811,
  "sha256":        "<hex64 del .scanpkg COMPLETO>",
  "status":        "complete",
  "ownerId":       "<uuid del dueño>",
  "storagePath":   "<uuid>/<scanId>.scanpkg",
  "formatVersion": "0.1.0",
  "folderId":      null                // uuid de carpeta, o null (sin carpeta) — ver §8
}
```

- `id` = el `scanId` del `manifest.json` (UUID). Es la clave estable; el consumidor clava el estado
  "importado" por este `id` (una entrada de nube no tiene ruta local hasta descargarse).
- `sha256` = SHA-256 sobre **todos los bytes del archivo `.scanpkg`** — el **mismo** valor que el
  sidecar `<pkg>.scanpkg.sha256` que ya produce iOS. Es lo que permite verificar integridad
  post-download reusando el verificador existente del consumidor.
- `status` ∈ `draft | complete` (igual que `manifest.status`).

---

## 5. Endpoints de escaneos

### `GET /v1/scans` (Bearer)
→ `200 { "scans": [ <scan>, ... ] }`. **Solo** los del dueño autenticado (aislamiento por usuario).

### `GET /v1/scans/:id` (Bearer)
→ `200 { "scan": <scan> }` | `404 not_found`.

### `GET /v1/scans/:id/download` (Bearer)
→ `200` con **los bytes crudos del `.scanpkg`**:
- `Content-Type: application/zip`
- `Content-Length: <sizeBytes>`
- `X-Content-SHA256: <hex64>` — el consumidor lo usa para escribir el sidecar y verificar.
- El backend real **puede** responder `302` a una **URL firmada** de Storage en lugar de servir los
  bytes directamente; el cliente debe seguir el redirect.
- `404 not_found` si no existe o no es del dueño.

### `DELETE /v1/scans/:id` (Bearer)
Borra el escaneo del dueño: la fila de metadata **y** el objeto en Storage.
→ `204` (sin cuerpo) · `404 not_found` si no existe o no es del dueño.

### `PATCH /v1/scans/:id` (Bearer)
Renombra el escaneo y/o lo mueve de carpeta (solo metadata de nube; **no** toca el `.scanpkg`). Los dos
campos son independientes y opcionales — pero al menos uno debe venir en el body.
- Cuerpo: `{ "projectName"?: "Nuevo nombre", "folderId"?: "<uuid> | null" }`
  (`folderId: null` desasigna la carpeta; omitir la clave = no tocar la carpeta actual)
- → `200 { "scan": <scan> }` · `400 bad_request` (ninguno de los dos campos, o `projectName` vacío) ·
  `404 not_found` (escaneo inexistente, **o** `folderId` de una carpeta que no existe o no es del
  usuario — mismo código en ambos casos).

---

## 6. Upload (productor iOS) — `POST /v1/upload` (Bearer)

El endpoint que **iOS debe implementar del lado cliente**. Sube un `.scanpkg` ya construido.

- **Body:** bytes crudos del `.scanpkg`. `Content-Type: application/octet-stream`.
  (Octet-stream crudo, **no** multipart: trivial para un `URLSession` upload task y para el mock;
  las fotos ya viven dentro del zip.)
- **Headers de metadata:**
  - `X-Scan-Id`: el `scanId` (UUID) del manifest.
  - `X-Project-Name`: `projectName`.
  - `X-Content-SHA256`: SHA-256 hex del archivo **completo** = el mismo hex del sidecar
    `.scanpkg.sha256`.
  - `X-Format-Version`: `formatVersion` del manifest (ej. `0.1.0`).
  - `X-Status`: `draft | complete`.
  - `X-Created-At`: `createdAt` ISO-8601 del manifest.
- **Respuestas:**
  - `201 { "scan": <scan> }` — creado (o actualizado si el `scanId` ya existía para ese dueño;
    upload idempotente por `scanId`).
  - `422 checksum_mismatch` — el SHA-256 recomputado sobre los bytes recibidos no coincide con
    `X-Content-SHA256`. iOS debe reintentar.
  - `413 payload_too_large` — supera el límite de tamaño configurado.
  - `401 unauthorized` — Bearer ausente/inválido.

> **Nota de tamaño.** Hoy los paquetes son chicos (~2–12 KB), pero las **fotos** dentro del zip son
> el comodín de tamaño. El servidor aplica `Content-Length` / límite máximo; el consumidor descarga
> en streaming a `.part`.

> **Carpetas al subir.** `POST /v1/upload` **no** acepta `folderId` — no hay header para esto. Para
> asignar una carpeta al crear un escaneo: subir normal, y encadenar inmediatamente
> `PATCH /v1/scans/:id { "folderId": "<uuid>" }` del lado cliente. Ver §8.

---

## 7. Componentes (biblioteca por usuario — lado SketchUp)

Biblioteca de componentes (muebles/equipos `.skp`) del diseñador, por cuenta. **Es SketchUp-side: iOS
no produce ni consume componentes** (los ignora). Aditivo y ortogonal al `.scanpkg`.

**Objeto `component`** (metadata; espeja el `index.json` de la biblioteca local):
```json
{
  "id":            "tank_80gal_v1",   // componentId (slug único por usuario)
  "name":          "Tanque 80 gal",
  "category":      "tanks",
  "mountType":     "floor",           // floor | wall | ceiling | free
  "kind":          "component",       // component | assembly (default "component")
  "widthM":  0.70, "depthM": 0.70, "heightM": 1.79,
  "originConvention": "bottom-center",
  "primitive":     { "shape": "cylinder", "diameterM": 0.70, "heightM": 1.79 }, // o null si hay .skp
  "clearance":     { "frontM": 0.6 },  // opaco
  "connections":   [],                 // opaco
  "thumb":         "data:image/png;base64,…",  // PNG chico inline, o null
  "hasSkp":        true,
  "sha256":        "<hex del .skp o null>",
  "sizeBytes":     12345,
  "ownerId":       "<uuid>",
  "createdAt": "…", "updatedAt": "…", "formatVersion": "1.0.0"
}
```

- `GET /v1/components` (Bearer) → `{ "components": [ <component> ] }`, solo del dueño.
- `POST /v1/components` (Bearer, JSON) — crea/actualiza (upsert por `id`) la **metadata** (incluye
  `thumb` base64 inline; los thumbs son chicos). Cuerpo = el objeto `component` (sin blobs de `.skp`).
  → `201 { "scan"?: …, "component": <component> }`.
- `PUT /v1/components/:id/skp` (Bearer, `application/octet-stream`) — sube los **bytes del `.skp`**;
  header `X-Content-SHA256`. Solo para componentes con `.skp` real (los primitive-only no lo llaman).
  → `200 { "component" }` · `422 checksum_mismatch`.
- `GET /v1/components/:id/skp` (Bearer) → bytes del `.skp`, `Content-Type: application/octet-stream`,
  `X-Content-SHA256` · `404 not_found` si no tiene `.skp`.
- `DELETE /v1/components/:id` (Bearer) → `204`; borra la fila **y** el `.skp` en Storage.

> **Encoding:** metadata como JSON (con `thumb` base64 inline) + `.skp` como octet-stream aparte —
> mismo patrón que `scans`; evita multipart y no base64-ea `.skp` potencialmente grandes.

---

## 8. Carpetas (agrupación opcional de escaneos)

Agrupación de escaneos por dueño (ej. "CASA MATEO", "HOSPITAL DE NIÑOS"). **Nunca obligatoria**: un
escaneo sin carpeta (`folderId: null`) es el estado válido por defecto — el flujo de upload/listado
existente no cambia si esto no se usa.

**Objeto `folder`** (CP-0003 agrega `position`, `parentId`, `scanCount` — ver más abajo):
```json
{
  "id":        "<uuid>",
  "name":      "CASA MATEO",
  "ownerId":   "<uuid>",
  "createdAt": "2026-07-02T14:03:22Z",
  "updatedAt": "2026-07-02T14:03:22Z",
  "position":  1,            // number fraccionario — orden manual (CP-0003)
  "parentId":  null,         // <uuid> | null — carpeta padre, null = raíz (CP-0003)
  "scanCount": 3             // conteo directo de escaneos con folderId == esta carpeta, NO recursivo (CP-0003)
}
```

- `GET /v1/folders` (Bearer) → `{ "folders": [ <folder> ] }`, solo del dueño, **ordenado por `position`
  ascendente** (cambio intencional de CP-0003 — antes era por `name`; ver nota de compatibilidad abajo).
  Devuelve la lista **plana**: cada carpeta trae su `parentId`, pero el árbol lo arma el cliente — no hay
  endpoint anidado.
- `POST /v1/folders` (Bearer, JSON) — body `{ "name": "...", "position"?: <number>, "parentId"?: "<uuid>" | null }`
  → `201 { "folder": <folder> }` (con `scanCount: 0`) ·
  `400 bad_request` (falta/vacío `name`; `position` no numérico finito; `parentId` no es un uuid válido) ·
  `404 not_found` (`parentId` no existe o no es del dueño).
  `position` es opcional: si se omite, el server calcula `max(position) + 1` entre las carpetas del
  dueño (o `1` si es la primera). `parentId` es opcional, default `null` (raíz).
- `PATCH /v1/folders/:id` (Bearer, JSON) — acepta `name`/`position`/`parentId`, **cualquier combinación,
  al menos uno presente** (mismo patrón de presencia-de-clave que `PATCH /v1/scans/:id`) →
  `200 { "folder": <folder> }` ·
  `400 bad_request` (ninguno de los tres campos; `name` vacío; `position` no numérico finito; `parentId`
  no es uuid válido, **o genera un ciclo** — es la propia carpeta o cualquier descendiente suyo) ·
  `404 not_found` (carpeta inexistente, o `parentId` de una carpeta que no existe/no es del dueño).
- `DELETE /v1/folders/:id` (Bearer) → `204`. **No borra los escaneos** de adentro — quedan con
  `folderId: null` (ver §5 `scans.folder_id ... on delete set null`). Las **sub-carpetas** que tenían
  esta carpeta como `parentId` se promueven a raíz (`parentId: null`), mismo mecanismo de columna. ·
  `404 not_found`.

**Mover un escaneo:**
- Uno solo: `PATCH /v1/scans/:id` (§5) acepta `folderId`.
- **En lote (CP-0003):** `PATCH /v1/scans` (plural, Bearer, JSON) — body
  `{ "scanIds": ["<uuid>", ...], "folderId": "<uuid>" | null }` → `200 { "updated": <int> }` ·
  `400 bad_request` (`scanIds` vacío/ausente, o falta la clave `folderId` — aunque sea para desasignar
  hay que mandarla con `null` explícito, igual que el singular) ·
  `404 not_found` **todo o nada**: si algún `scanId` o `folderId` no existe/no es del dueño, **ningún**
  escaneo se mueve.

> **Compatibilidad (CP-0003):** el cambio de orden default de `GET /v1/folders` (`name` → `position`) es
> **breaking intencional**, no un aditivo silencioso — un cliente que asumía orden alfabético lo pierde.
> El resto (`position`, `parentId`, `scanCount`, el endpoint plural) es aditivo.

## 9. Health

### `GET /healthz` → `200 { "ok": true, "apiVersion": "v1" }`
Sin auth. Usado por el runner de tests para esperar a que el mock esté arriba.

---

## 10. Mock local vs producción

- **Mock** (`backend/mock/server.rb`, WEBrick sin dependencias): implementa todas las rutas de arriba
  sobre `http://127.0.0.1:8787`, con usuarios sembrados y storage en disco local. Permite integrar
  ambos clientes **antes** de tocar producción. Ver `backend/README.md`.
- **Producción** (`backend/supabase/`, **ya desplegado**, plan Free): `/v1` realizado como una Edge
  Function; tabla `scans` + bucket privado `scans` con RLS por dueño; tokens = JWT de GoTrue.
  - **Base URL real:** `https://<your-project-ref>.supabase.co/functions/v1/api`
  - Verificado end-to-end (curl + cliente Ruby de la extensión) sin cambios de contrato.
  - Cambiar de mock a producción es solo cambiar la **Base URL** (`Settings.server_url`).

  > **iOS:** para `POST /v1/upload`, usá esta Base URL y el `accessToken` de una sesión de la misma
  > cuenta (login email/contraseña por `/v1/auth/login`, o tu SSO de Google nativo cuando se habilite
  > el provider). El endpoint y los headers son idénticos a los del mock.
