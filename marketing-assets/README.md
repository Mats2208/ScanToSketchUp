# marketing-assets — campaña promocional de ScanToSketchUp

Campaña visual regenerable. **Fondos por codex (solo atmósfera); texto/logo/arte deterministas
(Pillow). La IA nunca escribe texto ni toca la UI.**

## Regenerar todo con un comando

```bash
python3 marketing-assets/build.py          # compone todo (genera fondos con codex si faltan)
python3 marketing-assets/build.py --bg     # además fuerza regenerar los 2 fondos de codex
```

### Requisitos
- **codex CLI** logueado (suscripción ChatGPT u `OPENAI_API_KEY`) — solo para (re)generar fondos.
- **Pillow** (`pip install Pillow`) — ya presente.
- Fuentes **Inter** en `ios-scanner/Resources/Fonts/` (las del app) — ya en el repo.

## Qué produce (`exports/`)
```
appstore/es/  01..06 (1290x2796) ilustración + 01b/03b/05b UI REAL + 00-showcase.png
appstore/en/  idem en inglés
social/es/    og.png(1200x630) hero.png(1920x1080) desktop-16x9.png desktop-4x3.png(1600x1200)
social/en/    idem
```
Variantes `*-real.png` = screenshots reales del simulador (device flotante). Ilustración vs UI real
= las 2 variantes por concepto (Fase 7); elegí la mejor por slot.

## Branding (`python3 marketing-assets/branding.py` → `branding/`)
`readme-banner.png` (1280x640) · `wordmark-dark/light.png` (transparente) · `favicon-16..512.png` ·
`avatar-512.png`. Logo y wordmark deterministas desde el ícono real + Inter.

## Screenshots reales (repetible)
Automatizados con XCUITest `ios-scannerUITests/CaptureUITests.swift` (target añadido a `project.yml`,
solo afecta test builds). Regenerar: build+install en un sim con LiDAR-less UI en modo oscuro, luego
`xcodebuild test -only-testing:ScanToSketchUpUITests/CaptureUITests` y extraer con
`xcrun xcresulttool export attachments`. Ver `capture-manifest.json`.
Conceptos: 01 overview · 02 captura por secciones · 03 medidas verificadas · 04 RoomPlan ·
05 export a SketchUp · 06 showcase/marca. Copy y arte por concepto en `build.py` (`CONCEPTS`).

## Cómo cambiar cosas
- **Copy / titulares**: editá `CONCEPTS` en `build.py` (tuplas `es=(...)`, `en=(...)`) → re-corré.
- **Idioma**: `LANGS` en `build.py`. **Formatos**: `LFORMATS`.
- **Look del fondo**: editá los prompts en `gen_bgs()` → `build.py --bg`.
- **Layout/tipografía/colores**: `.claude/skills/promo-campaign/scripts/compose.py` (Inter, paleta
  `#080D16`/`#38BDF8`, portrait apila texto→arte, landscape texto-izq/arte-der).

## Entregables
`brief.json` · `visual-direction.md` · `copy.md` · `capture-manifest.json` ·
`generation-manifest.json` · `build.py` · `compose.py`+`gen_asset.sh` (en la skill) ·
`generated/` (fondos codex) · `exports/` (finales + showcase).

## Notas
- Nombre público **ScanToSketchUp** (el repo se llama ScanToMesh; es solo working name).
- v1 usa el arte oficial del app (ícono + onboarding onb1-4) como foco — auténtico del producto.
  Para sumar screenshots de UI real, ver `capture-manifest.json > upgrade_path` y dejarlos en
  `captures/raw/`.
- Verificá specs de tienda vigentes antes de subir (cambian): App Store 1290x2796, OG 1200x630.
