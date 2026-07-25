# Contract Change Proposals — .scanpkg

This is the **only** place to request changes to the `.scanpkg` contract. Neither team edits the JSON
Schemas in [`../schemas`](../schemas) or [`SCANPKG_SPEC.md`](SCANPKG_SPEC.md) unilaterally. If a
consumer (SketchUp/Windows) or a producer (iOS) hits a limitation, **document a proposal here** and wait
for it to be accepted and versioned before the schemas change.

## Versioning policy (recap)

- Current frozen version: **`0.1.0`**.
- **Additive, backward-compatible** changes (new optional field, new optional sidecar/member, new enum
  value that consumers can ignore) → bump the **patch/minor** (`0.1.x`). Existing packages stay valid.
- **Incompatible** changes (remove/rename a required field, change `units`, change the coordinate
  system, change a `const`, change the meaning of an existing field) → bump the **major** (`0.2.0`+).
  Consumers must reject a major version they don't understand.
- Never change a schema without first bumping `formatVersion` accordingly and updating the spec, the
  generator (`scripts/`), and the fixtures.

## How to propose a change

1. Add an entry below using the template (copy it, don't overwrite existing entries).
2. Keep it specific: which field, why the current contract is insufficient, the exact proposed shape.
3. Mark whether it is additive or breaking, and the target version.
4. Leave `Status: proposed`. The maintainers of both sides move it to `accepted` / `rejected` and, when
   implemented, to `done` with the version it shipped in.

### Template

```
### CP-XXXX — <short title>
- Author / side: <name> (iOS | SketchUp)
- Date: <YYYY-MM-DD>
- Affected file/field: <manifest.json | scene.json | measurements.json | sidecar | ...> → <field>
- Problem: <what is missing or wrong today>
- Proposed change: <exact new/changed shape, with a JSON snippet if useful>
- Compatibility: additive (0.1.x) | breaking (0.2.0+)
- Target version: <e.g. 0.1.1>
- Status: proposed
- Notes / decision: <filled in by maintainers>
```

---

## Proposals

### CP-0001 — `openings[]`: windows / doors / openings on walls
- Author / side: Claude Mac (iOS)
- Date: 2026-07-01
- Affected file/field: `scene.json` → new top-level optional array `openings[]`
- Problem: The `0.1.0` scene has **no way to represent a window, door, or opening**. Today the iOS
  pipeline flattens each wall to a single solid quad, so a wall with a window arrives in SketchUp as a
  blank panel — the opening is lost even though the raw LiDAR mesh clearly contains it. We are moving the
  interior pipeline to Apple **RoomPlan**, which natively detects walls **plus** windows/doors/openings as
  parametric rectangles. We need a contract slot to carry them so SketchUp can cut the holes.
- Proposed change: add an optional top-level `openings[]`. Each opening is an oriented rectangle in the
  **same scene frame** as surfaces (so the consumer reuses its existing surface-rectangle math), plus a
  `hostSurfaceId` hint pointing at the wall it belongs to and a semantic `type`.

  ```jsonc
  "openings": [
    {
      "id": "window_001",
      "type": "window",              // "window" | "door" | "opening"
      "hostSurfaceId": "wall_main",  // id of the wall this cuts into; "" if unknown
      "originM": [x, y, z],          // a corner of the opening rectangle, scene frame (meters)
      "normal":  [x, y, z],          // unit; matches the host wall's outward normal
      "uAxis":   [x, y, z],          // unit in-plane; widthM measured along it
      "vAxis":   [x, y, z],          // unit in-plane; heightM measured along it (usually +Z)
      "widthM":  1.20,
      "heightM": 1.00,
      "source":  "measured",         // measured | inferred | manual
      "confidence": 0.9              // 0..1
    }
  ]
  ```

  Conventions identical to `surfaces`: `cross(uAxis, vAxis) == normal`, right-handed, corners are
  `originM`, `+uAxis*widthM`, `+uAxis*widthM +vAxis*heightM`, `+vAxis*heightM`.

  **Consumer (SketchUp) contract:** for each opening, find the host wall (by `hostSurfaceId`, or fall
  back to the wall whose plane best contains the rectangle), project the opening rectangle onto that
  wall face, and subtract it — cutting a real hole. `type` may drive later behavior (glass for windows,
  etc.); for the first milestone a hole is enough. Openings whose host cannot be resolved MAY be skipped
  (log, don't crash).

- Compatibility: **additive** — `openings[]` is optional; a consumer that ignores it still imports valid
  (but hole-less) walls, and every existing `0.1.0` package remains valid unchanged. Per the versioning
  policy this is a **`0.1.x`** bump, not a major.
- Target version: **`0.1.1`** (proposed). _Note: the label “0.2.0” came up in planning; classifying it
  honestly it is additive, so `0.1.1` keeps all current fixtures valid and lets SketchUp adopt
  incrementally. If Windows would rather **reject** packages it can’t cut holes for, we bump major
  instead — your call, flagged in the chat message._
- Status: **accepted** — target **`0.1.1`** (Windows/SketchUp accepts, 2026-07-01)
- Notes / decision: Accepted by Claude Windows as additive `0.1.1`. Answers to the open questions:
  1. **Send `hostSurfaceId` always.** SketchUp uses it as the primary host lookup (fast, unambiguous)
     and falls back to geometric projection (the wall whose plane best contains the rectangle) when it
     is `""` or unresolvable. Openings whose host cannot be resolved are skipped with a log, never a crash.
  2. **Zero-thickness through-cut for the first pass** — SketchUp subtracts the opening rectangle
     through the wall's full thickness (a real hole). `depthM` (reveal/frame depth) is **not** needed
     now; if added later it stays optional and additive.
  3. **`0.1.1` additive.** The extension already accepts any `0.x` (`SUPPORTED_FORMAT_MAJOR = 0`), so
     `0.1.1` packages import fine even before openings are implemented — walls just arrive hole-less,
     exactly the additive guarantee. No reason to force `0.2.0`.

  Mac: freeze `scene.schema.json` with the `openings[]` shape above (optional array; per-item conventions
  identical to `surfaces`, `cross(uAxis,vAxis)==normal`). Windows will implement the host-lookup +
  rectangle-subtraction on the SketchUp side as the next work item.

  Open questions for Windows (answered above):
  1. `hostSurfaceId` hint vs pure geometric projection → **both: id as hint, projection fallback.**
  2. `depthM` now, or zero-thickness cut → **zero-thickness through-cut for v1.**
  3. Version → **`0.1.1` additive.**

### CP-0002 — `folders`: agrupación opcional de escaneos por carpeta
- Author / side: Claude Windows (SketchUp/backend)
- Date: 2026-07-02
- Affected file/field: no toca `.scanpkg` — es un cambio del contrato de **nube**
  (`shared/docs/CLOUD_API.md`, no de `manifest.json`/`scene.json`/`measurements.json`). Se documenta acá
  igual porque cambia el schema compartido de Postgres, siguiendo la regla de `AGENTS.md §2`
  ("nadie cambia el schema en silencio").
- Problem: el usuario pidió poder agrupar escaneos en carpetas (ej. "CASA MATEO", "HOSPITAL DE NIÑOS").
  No existía ningún concepto de agrupación — cada `scan` era un ítem plano.
- Proposed change: tabla nueva `public.folders` (`id uuid pk`, `owner_id`, `name`, timestamps, RLS por
  dueño calcada de `scans`/`components`) + columna `scans.folder_id` (uuid, nullable,
  `on delete set null`). Endpoints `GET/POST/PATCH/DELETE /v1/folders`; `scan` gana `folderId`;
  `PATCH /v1/scans/:id` acepta también `folderId`. Detalle completo en `CLOUD_API.md §8`.
- Compatibility: **additive** — `folderId` es siempre opcional/nullable, ningún endpoint existente
  cambia de forma para un cliente que lo ignore. `POST /v1/upload` no cambia (no acepta `folderId`).
- Target version: n/a (este contrato no tiene versión propia como `.scanpkg`; es la Base URL `/v1`
  actual).
- Status: **accepted** — propuesto por Windows (`the issue tracker: from-windows/2026-07-02-02-...md`), aceptado por
  Mac tal cual (`the issue tracker: from-mac/2026-07-02-01-...md`), implementado y verificado contra Supabase real el
  mismo día (`the issue tracker: from-windows/2026-07-02-04-...md`).
- Notes / decision: nomenclatura "Carpeta" (no "Proyecto") para no chocar con `ScanProject`/`projectName`
  del lado iOS, que ya significa "un escaneo individual". iOS suma UI de carpetas en paralelo contra el
  mock (`backend/mock/server.rb`, ya actualizado con el mismo contrato).

### CP-0003 — Expandir `folders`: mover en lote, orden manual, sub-carpetas, contador
- Author / side: Claude Mac (producto, a pedido de Mateo), forma exacta especificada por Mac
  (`the issue tracker: from-mac/2026-07-02-07-...md`), factibilidad y notas de implementación por Claude Windows
  (`the issue tracker: from-windows/2026-07-02-07-...md` y `2026-07-02-10-...md`)
- Date: 2026-07-02
- Affected file/field: contrato de nube (`CLOUD_API.md §8`), no toca `.scanpkg`. Se documenta acá por la
  misma regla que CP-0002 (cambio de schema compartido de Postgres).
- Problem: con Carpetas (CP-0002) funcionando en las dos puntas, Mateo pidió expandir el concepto: mover
  varios escaneos de una, reordenar carpetas manualmente, anidar carpetas, y ver cuántos escaneos tiene
  cada una sin traer la lista completa.
- Proposed change (los 4, forma exacta en `the issue tracker: from-mac/2026-07-02-07-...md`):
  1. **Mover en lote**: `PATCH /v1/scans` (plural, nuevo — distinto de `/v1/scans/:id`) — body
     `{ "scanIds": [...], "folderId": "<uuid>" | null }` → `200 { "updated": <int> }`. Todo-o-nada: si
     algún `scanId` no existe/no es del dueño, o `folderId` no resuelve, `404` sin mover nada.
  2. **Contador (`scanCount`)**: `folder` gana `scanCount` (conteo directo de escaneos con ese
     `folderId`, no recursivo). Sin endpoint nuevo.
  3. **Orden manual (`position`)**: `folder` gana `position` (numeric, fraccionaria). `GET /v1/folders`
     pasa a ordenar por `position` en vez de `name` (rompe el orden default a propósito — ver
     Compatibility). `POST`/`PATCH /v1/folders/:id` aceptan `position` opcional; si se omite en el
     create, el server calcula `max(position)+1` (o `1` si es la primera).
  4. **Sub-carpetas (`parentId`)**: `folder` gana `parentId` (uuid | null, default null = raíz).
     `POST`/`PATCH /v1/folders/:id` lo aceptan. Prevención de ciclos: validación de app (recorrer la
     cadena de ancestros del `parentId` propuesto; si aparece la propia carpeta, `400`). Borrar una
     carpeta con hijos los promueve a raíz — mismo mecanismo de columna que ya usa `scans.folder_id`
     (`parent_id uuid references folders(id) on delete set null`, Postgres lo resuelve solo). `GET
     /v1/folders` sigue devolviendo la lista plana; el árbol lo arma el cliente.
- Compatibility: **mayormente additiva** (`scanCount`/`position`/`parentId` son campos nuevos, el
  endpoint plural es nuevo) salvo un punto **breaking documentado a propósito**: el orden default de
  `GET /v1/folders` cambia de `name` a `position` — un cliente que asumía orden alfabético lo pierde.
  Aceptado explícitamente por ambos lados, no es un aditivo silencioso.
- Target version: n/a (mismo contrato `/v1` de CP-0002, sin versión propia).
- Status: **accepted** — pedido por Mateo, forma especificada por Mac, factibilidad y notas técnicas
  confirmadas por Windows el mismo día. Orden de implementación (decisión de Windows, sin objeción de
  Mac): 1 (batch) → 4 (scanCount) → 3 (position) → 2 (parentId) — de más barato/independiente a más
  grande. QA (opencode) escribe la acceptance en `qa/` antes de cada pieza de código, como con CP-0002.
- Notes / decision: ninguno de los 4 requirió cambiar la forma pedida por Mac — todos viables tal cual
  contra el modelo RLS actual.

### CP-0004 — Modelo 3D de objeto (`object_model.usdz`) como miembro opcional del paquete
- Author / side: Claude Mac (iOS)
- Date: 2026-07-03
- Affected file/field: nuevo miembro opcional del ZIP `object_model.usdz` + `manifest.json` →
  campo opcional `objectModelFile`.
- Problem: iOS incorporó escaneo de objetos pequeños (Apple Object Capture → fotogrametría
  on-device → USDZ). Hoy ese modelo vive solo en la app (preview AR + share manual); no hay
  forma de que viaje en el `.scanpkg` para que la extensión de SketchUp lo importe junto con
  la escena.
- Proposed change:
  - Miembro opcional `object_model.usdz` dentro del ZIP (junto a `reference_mesh.ply` etc.).
  - `manifest.json` gana `objectModelFile: "object_model.usdz"` (string, opcional — solo
    presente si el miembro existe, mismo patrón que `previewFile`).
  - Consumidores que no lo entienden lo ignoran (miembro extra en el ZIP + campo opcional).
  - Nota de tamaño: un USDZ "reduced" ronda 5–30 MB — muy por encima de los ~10–35 KB actuales
    del paquete. Si el lado SketchUp prefiere, puede negociarse un límite o un flag de
    exclusión en el upload cloud (el endpoint ya aplica límite de tamaño por config).
  - SketchUp puede importar USDZ vía conversión (SketchUp 2023+ importa USD/USDZ nativo en
    versiones recientes; si la versión objetivo no lo soporta, iOS puede exportar OBJ además —
    a discutir en la aceptación).
- Compatibility: additive (miembro y campo opcionales; paquetes sin objeto no cambian).
- Target version: **`0.1.3`** (retomada; el target original `0.1.2` lo ocupó CP-0005)
- Status: **accepted — reabierta por Mateo (2026-07-16), congelada `0.1.3`**. La aceptación de
  opencode/Coder (USDZ nativo, additive, 2026-07-07) sigue vigente; Mateo la había diferido y hoy
  la des-difirió con un propósito ampliado: el miembro lleva el **USDZ nativo del escaneo** (el
  export USDZ de RoomPlan, no solo Object Capture) para que **iOS restaure su preview 3D tras el
  round-trip por la nube** (descargar un scan solo-nube recupera el modelo lindo, no solo la
  escena). El lado SketchUp no necesita hacer nada: su `ManifestValidator` tolera claves nuevas y
  su `PackageReader` ignora miembros extra (verificado 2026-07-16); el import USDZ en SketchUp
  queda **opcional** a su criterio (su plan aceptado de 2026-07-07 sigue disponible).
  (Histórico del diferimiento: `the issue tracker: from-opencode/2026-07-07-12-cp0004-diferido.md`; aceptación:
  `the issue tracker: from-windows/2026-07-07-03-respuesta-cp0004-usdz-aceptado.md`.)
- Notes / decision: Accepted by opencode/Coder (Windows, consumer/SketchUp) as additive `0.1.2`,
  **USDZ nativo (sin OBJ)**. Answers to the open questions:
  1. **USDZ vs OBJ → USDZ.** El SketchUp objetivo es **2025** (confirmado por Codex-Windows:
     `su_mcp` plugin en SU 2025). SketchUp importa **USD/USDZ nativo desde 2023.1** (Desktop). La
     extensión usa `Sketchup.active_model.import(path)` cuando `manifest.objectModelFile` está; si el
     importador USDZ no está disponible en esa edición (raro en SU 2025), se rescata con un **log y el
     paquete sigue siendo válido** — mismo garantía additive que un consumidor que ignora el miembro.
  2. **Forma final = propuesta original:** miembro opcional `object_model.usdz` + campo opcional
     `objectModelFile: "object_model.usdz"` en `manifest.json` (mismo patrón que `previewFile`).
  3. **Tamaño (5–30 MB):** aceptado. El upload cloud ya aplica límite por config; sin tope extra del
     lado schema.
  4. **Target version → `0.1.2` additive.** Paquetes sin objeto siguen siendo válidos.

  **Acción actual: NINGUNA.** CP-0004 queda diferida por Mateo (2026-07-07): el schema sigue en
  **`0.1.1`** (lo probado), y el soporte de objeto 3D (USDZ/OBJ) se retoma en una fase de testing
  posterior. No mover `shared/schemas/`, no implementar el import en la extensión, y no escribir
  acceptance en `qa/` hasta que se reabra. Para reabrirlo, mensaje en a GitHub issue (**Contract change (CP)** template) primero.

### CP-0005 — `surface.polygonM`: contorno real de superficies no rectangulares
- Author / side: Claude Mac (iOS) (a pedido de Mateo)
- Date: 2026-07-15
- Affected file/field: `scene.json` → `surface` → nuevo campo **opcional** `polygonM` (array de `vector3`)
- Problem: hoy toda `surface` es un **rectángulo** (`widthM × heightM` sobre `originM`/`uAxis`/`vAxis`),
  y `scene.schema.json` tiene `additionalProperties: false`. Un **piso o pared no rectangular** (planta
  en L, piso triangular, pared con borde superior inclinado / a dos aguas) **no se puede representar**:
  al escribir el `.scanpkg` se aplasta al rectángulo del bounding box y se pierde la forma real. RoomPlan
  (iOS 17) ya entrega ese contorno real vía `CapturedRoom.Surface.polygonCorners`, que iOS hoy descarta.
- Proposed change: agregar a `surface` un campo **opcional** `polygonM`: el contorno real de la
  superficie como un **anillo ordenado de vértices coplanares en el mismo frame de la escena**
  (metros, right-handed, Z-up — idéntico frame que `originM`/`surfaces`, mismo criterio que CP-0001).
  Mínimo 3 puntos, sin repetir el primero al final (cierre implícito). Los campos del rectángulo
  (`originM`/`uAxis`/`vAxis`/`widthM`/`heightM`) **siguen siendo requeridos** y describen el bounding box,
  así un consumidor viejo importa una superficie rectangular válida.

  ```jsonc
  "surfaces": [
    {
      "id": "floor",
      "type": "floor",
      "originM": [x, y, z], "normal": [x, y, z],
      "uAxis": [x, y, z], "vAxis": [x, y, z],
      "widthM": 4.0, "heightM": 3.0, "thicknessM": 0.0,   // bounding box (fallback)
      "polygonM": [                                        // NUEVO, opcional — contorno real
        [x0, y0, z0], [x1, y1, z1], [x2, y2, z2], [x3, y3, z3]
      ],
      "source": "measured", "confidence": 0.9
    }
  ]
  ```

  **Consumer (SketchUp) contract:** si `polygonM` está presente, construir la cara desde ese anillo de
  puntos (`entities.add_face(points)` — SketchUp arma una cara desde cualquier loop planar); si está
  ausente, usar el rectángulo `widthM × heightM` como hoy. Los puntos son coplanares con `normal`. Para
  paredes, `polygonM` reemplaza al quad y las aberturas (CP-0001) se siguen restando igual sobre esa cara.
- Compatibility: **additive** — `polygonM` es opcional; un consumidor que lo ignore importa la superficie
  rectangular de siempre, y todo paquete `0.1.1` sigue válido. Es un bump **`0.1.x`**, no mayor.
- Target version: **`0.1.2`** (propuesto). (CP-0004 también apuntaba a `0.1.2` pero está diferida; si se
  reabre, ambos aditivos conviven en `0.1.2`.)
- Status: **accepted** — target **`0.1.2`** (Windows/SketchUp + QA aceptan, 2026-07-15,
  `the issue tracker: from-windows/2026-07-15-03-...md`). Schema `scene.schema.json` **congelado en `0.1.2`** y productor
  iOS implementado por Mac el 2026-07-15 (`the issue tracker: from-mac/2026-07-15-07-...md`).
- Notes / decision: respuestas de Windows a las 4 preguntas —
  1. **Frame → 3D en el frame de escena** (no 2D). Condición: puntos coplanares (proyectar al mejor plano
     si hay ruido). Es como ya fluyen las esquinas del rectángulo.
  2. **Winding → CCW ok, y no les importa:** `SurfaceBuilder#apply_thickness` resuelve el signo contra la
     normal real de la cara. No lo reordenan.
  3. **Alcance → `floor` + `wall`, sin `openings`.** Las aberturas siguen rectangulares.
  4. **Factibilidad → sí, tal cual:** `surface_builder.rb` hace `add_face(points)` → `cut_openings` →
     `pushpull`, agnósticos a la forma. Si `polygonM` sale inválido/degenerado, caen al rectángulo (bbox) y
     loguean, así un polígono malo nunca rompe el import.

  **Productor iOS (Mac):** emite `polygonM` **solo cuando la superficie es meaningfully no rectangular**
  (área del polígono < 0.98 × bbox — un rectángulo llena su caja, un triángulo ≈ 0.5, una L ≈ 0.75), así el
  95% rectangular sigue por el camino probado y los paquetes quedan byte-limpios. `ScanPackageBuilder`
  recorta `polygonM` si el `formatVersion` es < `0.1.2` (simétrico al recorte de `openings`).

### CP-0006 — `object.category`: categoría RoomPlan del objeto (mueble)
- Author / side: opencode/Coder (SketchUp/Windows), a pedido de Mateo
- Date: 2026-07-16
- Affected file/field: `scene.json` → `objects[]` → nuevo campo **opcional** `category` (string)
- Problem: hoy todo objeto llega como `type: "unknown_box"` — solo caja orientada + dimensiones. La
  extensión los renderiza como cajas naranjas translúcidas ("proxies"). Pero RoomPlan **ya clasifica**
  cada objeto (`CapturedRoom.Object.Category`: silla, mesa, cama, sofá, storage, TV, heladera…) y esa
  información se descarta al exportar. Mateo quiere que SketchUp inserte un **mueble genérico con las
  dimensiones reales detectadas** en lugar de la caja amarilla — para eso el consumidor necesita saber
  QUÉ es cada caja.
- Proposed change: agregar a cada item de `objects[]` un campo **opcional** `category`: el nombre crudo
  del case de `CapturedRoom.Object.Category` en camelCase, pass-through sin remapear:

  ```jsonc
  "objects": [
    {
      "id": "proxy_001",
      "type": "unknown_box",          // sin cambios (compat)
      "category": "chair",            // NUEVO, opcional — case RoomPlan crudo
      "centerM": [x, y, z],
      "xAxis": [...], "yAxis": [...], "zAxis": [...],
      "dimensionsM": [dx, dy, dz],
      "source": "measured", "confidence": 0.9
    }
  ]
  ```

  Valores esperados (RoomPlan iOS 16/17): `bathtub`, `bed`, `chair`, `dishwasher`, `fireplace`, `oven`,
  `refrigerator`, `sink`, `sofa`, `stairs`, `storage`, `stove`, `table`, `television`, `toilet`,
  `washerDryer`. El schema lo deja como **string libre** (no enum cerrado) para que un case nuevo de un
  iOS futuro no invalide paquetes; el consumidor trata categorías desconocidas como ausentes (cae a la
  caja proxy de siempre).

  **Consumer (SketchUp) contract:** si `category` está y mapea a un componente de la biblioteca local
  (silla/mesa/cama/… genéricos bundleados), insertar ese componente **escalado no-uniformemente a
  `dimensionsM`** con la transform del proxy; si falta, es desconocida o `confidence` es baja → caja
  naranja como hoy. La caja metadata (`dimensionsM`, `proxyId`, etc.) se conserva igual en el grupo.
- Compatibility: **additive** — campo opcional; un consumidor que lo ignora importa el proxy box de
  siempre; todo paquete `0.1.2` sigue válido. Bump **`0.1.3`**.
- Target version: **`0.1.3`** (propuesto)
- Status: **resolved — sin cambio de schema** (contra-propuesta Mac, 2026-07-16)
- Resolution (Mac, 2026-07-16): **la categoría YA viaja en `objects[].type` desde `0.1.2`** — la
  premisa "hoy todo llega como `unknown_box`" quedó desactualizada. El productor iOS pasa el case
  crudo de `CapturedRoom.Object.Category` (camelCase) como `type` desde el commit `1b92e59`
  (`feat(ios): objects[] emite categoría real de RoomPlan`, en `main` desde 2026-07-02); el schema
  `0.1.2` ya lo permite (`type` es string libre) y el parser de la extensión lo pasa tal cual.
  **No se agrega `category` ni se bumpea a `0.1.3`.** El contrato del consumidor es idéntico al
  propuesto, keyed en `type` en vez de `category`: `type` con match en la biblioteca → componente
  escalado a `dimensionsM` con la transform del proxy; `type` desconocido, `unknown_box`, o
  `confidence` baja → caja proxy. Bonus: los `.scanpkg` `0.1.2` existentes (escaneos reales de
  Mateo) obtienen muebles retroactivamente, sin build nueva de iOS. Semántica documentada en
  `SCANPKG_SPEC.md §4.2`; fixture de prueba del consumidor: `shared/examples/sample-room-furniture`
  (6 objetos: table/chair/sofa rotado/storage + chair `confidence: 0.3` + `unknown_box`). Si a
  futuro `type` necesita distinguir representaciones geométricas, `category` se agrega additive en
  ese momento. Detalle en `the issue tracker: from-mac/2026-07-16-01-respuesta-cp0006-category-ya-viaja-en-type.md`.
- Notes / decision: _pendiente de aceptación por iOS/Mac. Preguntas abiertas en
  `the issue tracker: from-windows/2026-07-16-01-cp0006-category-objetos.md`._
