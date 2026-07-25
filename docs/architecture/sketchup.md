# ARCHITECTURE — Extensión SketchUp (ScanToSketchUp)

Extensión de SketchUp (Windows, Ruby embebido) que consume paquetes `.scanpkg` producidos por el
scanner iOS y recrea la sección escaneada (pared, piso, esquina) como **geometría nativa de
SketchUp**, conservando escala y orientación. Contrato de datos: `../shared` (`formatVersion 0.1.0`,
congelado).

## Principio rector: lógica pura separada de SketchUp

El código se divide en dos mitades:

- **Pura (sin `Sketchup::`)** — parseo, validación, lectura de ZIP, conversión de unidades y
  matemática vectorial. Se prueba con un intérprete Ruby normal (`rake test`) sin abrir SketchUp.
- **Dependiente de SketchUp** — construcción de geometría, comandos, menú/toolbar, logging a
  consola. Es una capa delgada que sólo traduce los resultados puros a la API de SketchUp.

```
src/scan_to_sketchup.rb                # registrador (mínimo al arrancar SketchUp)
src/scan_to_sketchup/
├── loader.rb                          # menú + toolbar (carga bajo demanda)   [SketchUp]
├── version.rb                         # VERSION, SUPPORTED_FORMAT_MAJOR
├── scanpkg/
│   ├── zip_reader.rb                  # ZIP central-dir + Zlib::Inflate        [puro]
│   ├── cache_manager.rb               # copia a caché (nunca tocar Drive)      [puro]
│   ├── manifest_validator.rb          # reglas del manifest 0.1.0              [puro]
│   ├── scene_parser.rb                # scene.json -> Surface/ProxyObject      [puro]
│   └── package_reader.rb              # pipeline sidecar->zip->parse->validate [puro]
├── geometry/
│   ├── vector_math.rb                 # cross/normalize/esquinas               [puro]
│   ├── coordinate_converter.rb        # metros -> pulgadas (única fuente)      [puro]
│   └── surface_builder.rb            # caras + grupos + metadata               [SketchUp]
├── commands/
│   ├── import_scan.rb                 # vertical slice: pared+piso+pared        [SketchUp]
│   └── diagnostics.rb                 # self-check de dimensiones              [SketchUp]
└── logging/
    └── logger.rb                      # niveles a archivo de usuario
```

## Pipeline de importación

```
carpeta/fixture.scanpkg
  └─ CacheManager.copy_to_cache      → copia local (atómica vía .part + rename)
       └─ PackageReader.read(copia)
            ├─ pre-flight: existe, .scanpkg, tamaño > 0
            ├─ verify_sidecar: SHA-256 si hay <pkg>.scanpkg.sha256 (advisory)
            ├─ ZipReader.open: abre ZIP, exige los 4 miembros obligatorios
            ├─ manifest.json → ManifestValidator (format/units/status/major)
            └─ scene.json    → SceneParser (coordinateSystem const, basis check)
                 └─ Package{ manifest, scene, warnings }
                      └─ ImportScan.run
                           ├─ model.start_operation("Import Scan Package")
                           ├─ jerarquía de grupos 00..03
                           ├─ SurfaceBuilder.build por superficie
                           └─ model.commit_operation   (abort_operation en error)
```

**Nunca se trabaja sobre el archivo original de Google Drive.** Siempre se copia a caché primero
(`%LOCALAPPDATA%\ScanToSketchUp\cache`) y se valida/descomprime la copia, porque el original puede
estar sincronizándose.

## Sistema de coordenadas y conversión de unidades

El `.scanpkg` está en **metros, sistema derecho, Z arriba** — el **mismo** marco que el modelo de
SketchUp. Por eso los ejes/normales pasan sin transformar; sólo hay que convertir **escalares de
longitud** (metros → pulgadas, la unidad interna de SketchUp).

Toda conversión vive en **`CoordinateConverter`** (`METERS_TO_INCHES = 1/0.0254`). Ningún otro
archivo mezcla unidades. La UI podrá mostrar metros/cm/pies-pulgadas, pero la geometría interna es
siempre consistente.

## Jerarquía de grupos creada

```
ScanToSketchUp - <projectName>
├── 00 Scan Reference     (vacío en este slice; malla PLY llega después)
├── 01 Walls              (wall_main, wall_second)
├── 02 Floor              (floor)
└── 03 Ceiling            (vacío en el fixture)
```

Cada superficie es un `Group` con nombre `NN <id>` y metadata en el diccionario de atributos
`ScanToSketchUp` (`scanId`, `surfaceId`, `type`, `source`, `confidence`), para depurar y para el
futuro reemplazo de proxy. `04 Proxy Objects`, `05 Measurements`, `06 Proposed Components` se añaden
en fases posteriores.

## Operaciones y Undo

Toda mutación del modelo va dentro de `model.start_operation(name, true)` /
`commit_operation`. Cualquier excepción hace `abort_operation`, muestra un mensaje comprensible y
lo registra. Así una sola pulsación de **Ctrl+Z** revierte la importación completa y nunca queda una
operación abierta ni un modelo a medio construir.

## Decisión: lectura de ZIP con Zlib (sin dependencias)

El Ruby embebido de SketchUp trae `zlib` pero **no** la gema `rubyzip`. Para no vendorizar terceros
en el `.rbz`, `ZipReader` parsea el End-Of-Central-Directory + central directory del ZIP e infla cada
miembro con `Zlib::Inflate.new(-Zlib::MAX_WBITS)` (DEFLATE crudo) o lo copia (STORED). Es Ruby puro,
multiplataforma y testeable contra el `.scanpkg` real. No soporta cifrado ni ZIP64 (innecesario para
un `.scanpkg`).

## API interna determinista (futura, no en este slice)

El motor Ruby expondrá operaciones deterministas que un futuro bridge/MCP podrá invocar — el agente
interpreta la intención, el motor **valida y ejecuta** la geometría. Nunca se ejecuta Ruby arbitrario
desde el LLM. Forma esperada:

```json
{ "operation": "place_component", "componentId": "tank_80gal_v1",
  "targetSurfaceId": "wall_main", "positionM": [2.2, 0.0, 0.0] }
{ "operation": "replace_proxy", "proxyId": "proxy_001", "componentId": "panel_main_v1" }
```

## Fuera del primer milestone

Google Drive API / OAuth, MCP con ejecución libre, importación pesada de PLY, renderizado y todo lo
listado como "FUERA DE ALCANCE" en el brief. Primero se demuestra que el fixture conserva escala y
orientación en SketchUp; recién después se añade HtmlDialog, navegador de proyectos, biblioteca de
componentes y, mucho más tarde, el bridge.

## Riesgos técnicos

1. **`zlib` en el Ruby de SketchUp** — asumido presente. `ZipReader` está aislado y probado fuera de
   SketchUp; si faltara, el fallback es leer el espejo desempaquetado o `Expand-Archive` (PowerShell,
   Windows).
2. **Ruby de sistema requerido para `rake test`** — el Ruby embebido de SketchUp no alcanza para correr
   los tests fuera del host (hace falta un `ruby.exe` de sistema instalado aparte; esta máquina de
   desarrollo ya lo tiene). El comando **Run Diagnostics (Fixture)** ejerce el camino real dentro de
   SketchUp como alternativa cuando no hay Ruby de sistema disponible.
3. **Orientación de caras / normales** — el orden de vértices `origin→+u→+u+v→+v` hace que la normal
   de la cara coincida con `cross(uAxis, vAxis)`. `SceneParser` avisa (warning) si `normal` no
   coincide; `SurfaceBuilder` extruye el espesor hacia `-normal` para dejar el cuerpo detrás de la
   cara visible.
4. **Precisión metros→pulgadas** — centralizada en `CoordinateConverter`; los tests fijan valores
   conocidos (1 m, 2.5 m, 4.82 m, 10 cm, 1 in) con tolerancia.
5. **Ruta del fixture en dev vs. producción** — el slice resuelve el fixture relativo al repo; en
   producción la carpeta la elige el usuario (Settings, fase C). No se hardcodea ninguna letra de
   unidad.

## Cambios al contrato

El contrato `0.1.0` se considera suficiente para este milestone. Si aparece una limitación real, se
documenta como propuesta **CP-XXXX** en `../shared/docs/CONTRACT_CHANGE_PROPOSALS.md`. **Nunca** se
edita el schema ni la spec de forma silenciosa, ni se toca `../ios-scanner`.
