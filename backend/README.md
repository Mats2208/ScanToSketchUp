# backend/ — Infraestructura de nube de ScanToSketchUp

Implementa el contrato [`shared/docs/CLOUD_API.md`](../shared/docs/CLOUD_API.md) (`/v1`). Los clientes
(SketchUp/Windows y iOS) hablan esa API propia; el backend real es un detalle detrás de ella.

## `mock/` — servidor local para desarrollo (sin dependencias)

`mock/server.rb` es un mock **dependency-free** (solo stdlib de Ruby: `webrick`, `json`, `digest`,
`securerandom`) que implementa todo `/v1`. Permite integrar el flujo completo (login → upload/list →
download → verify → import) **antes** de tener una cuenta de Supabase.

```
# desde la raíz del repo
ruby backend/mock/server.rb --port 8787 --data backend/mock/data --seed
# o, desde sketchup-extension/:
rake mock:serve
```

- `--seed` precarga el fixture `shared/examples/sample-wall-corner.scanpkg` como un escaneo del
  usuario demo, así SketchUp puede listar/descargar sin iOS.
- Usuario sembrado: **`demo@scan.local` / `demo1234`**.
- Storage en `backend/mock/data/<userId>/<scanId>.scanpkg` (+ `.sha256`), índice `scans.json`.
  El directorio `data/` está en `.gitignore` (es estado local, no se commitea).

Smoke test rápido:

```
curl -s localhost:8787/healthz
curl -s -X POST localhost:8787/v1/auth/login -H 'Content-Type: application/json' \
  -d '{"email":"demo@scan.local","password":"demo1234"}'
# usar el accessToken devuelto:
curl -s localhost:8787/v1/scans -H "Authorization: Bearer <accessToken>"
```

> `webrick` es una bundled gem (no default) en Ruby ≥3.0 — viene dentro del Ruby de SketchUp, pero un
> Ruby de sistema puede necesitar `gem install webrick`.

## `supabase/` — backend real

**Desplegado y verificado** contra el proyecto real (`<your-project-ref>`, plan Free) —
`migrations/` (tabla `scans` + `components` + `folders`, cada una con bucket/RLS por dueño donde
corresponde) y la Edge Function `functions/api/index.ts` que realiza `/v1`. Pasar de mock a producción
es solo cambiar la Base URL del cliente (`Settings.server_url`); el contrato no cambia. Base URL real y
detalle de deploy en `shared/docs/CLOUD_API.md §10`.
