# Dirección visual — ScanToSketchUp

Estética real del producto (no plantilla): **blueprint técnico sobre grafito casi negro, wireframe cian
steel, glow ambiental sutil, geometría de precisión**. Coincide con la identidad in-app ("Studio", pero
en su cara oscura) y con el ícono (cubo hexagonal de nodos con glow).

## Paleta (tema oscuro del app — `Theme.swift .studio`)
- Fondo base: `#080D16` (background dark) · canvas `#0B111C`
- Acento cian/steel: **`#38BDF8`** (accent dark)
- Gradiente marca: `#22D3EE` → `#60A5FA` (cian→azul, ↘)
- Superficie/tarjeta: `#161E2E`
- Texto primario: `#EEF3FA` · secundario/muted: `#93A4BF`
- Éxito (check verde): `#34D399`

Acentos por tipo de escaneo (para variar concepto a concepto sin salir de marca):
pared `#6E8BFF`·`#22B8E6` / esquina `#A98BFF`·`#C44BE0` / técnica `#3AD6C2`·`#2FB35C` / libre `#F8B267`·`#F25C4D`.

## Tipografía — **Inter** (la real del app, bundled)
- Titular: Inter ExtraBold, ~8.2% del ancho, `#EEF3FA`
- Eyebrow: Inter SemiBold, mayúsculas con tracking, color acento
- Subtítulo: Inter Regular, `#93A4BF`
- Wordmark: Inter SemiBold junto al ícono

## Composición
- Fondos: generados con **codex** (`image_gen`) — solo atmósfera (grilla en perspectiva, partículas,
  glow). Sin texto, sin UI. Near-black para que las ilustraciones se fundan sin costura.
- Foco: **una** ilustración oficial (onb1-4) o el ícono, centrada-baja, con edge-feather (sin marco:
  todo es near-black y funde). Máx 1-2 focos por imagen.
- Texto SIEMPRE determinista (Pillow `compose.py`). La IA nunca escribe texto.
- Lockup logo arriba-izquierda (ícono squircle + "ScanToSketchUp").
- Espaciado: margen lateral 7.5% del ancho; mitad superior respirando para el titular.

## Reglas de consistencia
1. Mismo fondo grafito y mismo acento cian en toda la campaña.
2. Un solo titular ≤8 palabras + subtítulo opcional ≤12.
3. Ícono-lockup en misma posición y tamaño relativo en todos los formatos.
4. Contraste alto: legible como miniatura.
5. Nada de neón excesivo, nada de tarjetas SaaS blancas, nada de estética gamer.
