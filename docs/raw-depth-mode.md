# Modo "Nube de puntos (LiDAR crudo)" — investigación y diseño

_Estado: experimental (v1), 2026-07-05. Autor: Claude Mac._

Objetivo pedido por Mateo: **empezar desde lo más crudo del LiDAR** para evaluar si vale reescribir
la reconstrucción de mesh desde cero. Se sumó como **modo aditivo** (no reemplaza malla ni RoomPlan).

## 1. Los niveles de "crudo" en iOS

| Nivel | API | Qué es | ¿Lo usamos? |
|---|---|---|---|
| Malla reconstruida | `ARMeshAnchor` (`sceneReconstruction`) | Triángulos ya fusionados + clasificados por Apple | Modo **malla** (existente) |
| **Depth por frame** | `ARFrame.smoothedSceneDepth` → `ARDepthData` | Imagen de profundidad métrica 256×192 @ ~60fps + `confidenceMap` | **Modo crudo (nuevo)** |
| Fotones / ToF | — | Time-of-flight real del sensor | No expuesto por Apple |

El `depthMap` es **lo más crudo usable**. `smoothedSceneDepth` es la variante temporalmente
estabilizada (menos ruido frame a frame) — se prefiere sobre `sceneDepth` a secas.

## 2. Retro-proyección (depth pixel → punto 3D del mundo)

Núcleo en `ios-scanner/Geometry/DepthBackprojector.swift` (puro, sin ARKit, testeable). Para cada
píxel `(col,row)` con profundidad `d`:

1. **Escalar intrínsecos** de la resolución de imagen (`camera.imageResolution`) a la del depth map
   (256×192): `fx,fy,cx,cy × (depthW/imgW, depthH/imgH)`.
2. **Rayo en espacio de intrínsecos** (imagen: +x derecha, +y ABAJO, +z hacia la escena):
   `x = (col+0.5 − cx)·d/fx`, `y = (row+0.5 − cy)·d/fy`.
3. **A espacio de cámara ARKit** (+x derecha, +y ARRIBA, −z adelante): flip de y y z → `(x, −y, −d)`.
4. **A mundo**: `world = origin + axisX·x + axisY·(−y) + axisZ·(−d)`, con `axisX/Y/Z/origin` = columnas
   de `camera.transform`.

El wrapper ARKit (`AR/DepthBackprojector+ARKit.swift`) lee los `CVPixelBuffer` (Float32 depth, UInt8
confidence) y arma la pose. Validado off-device con pose identidad/trasladada/rotada + gates.

## 3. Acumulación y memoria

`Geometry/DepthPointCloud.swift`: grilla de **voxels de 2 cm**, un punto por celda (primer hit gana).
Sin esto, ~12k puntos/frame × cientos de frames = millones de puntos redundantes. Con voxels, un
cuarto queda en ~100–500k puntos acotados. Se procesa **1 de cada 4 frames** (`frameStride`) y se
muestrea **1 de cada 2 píxeles** (`pixelStride`) para bajar CPU; el solape se dedup igual por voxel.

Filtros de calidad: confianza ≥ media, profundidad ∈ [0.15 m, 5.0 m] (el LiDAR miente cerca y lejos).

## 4. Flujo en la app (aditivo)

`ScanReviewView` muestra un tercer card **"Nube de puntos (LiDAR crudo)"** (gateado por
`DeviceCapabilityService.supportsSceneDepth`) → `DepthScanView` (cámara + contador de puntos vivo) →
al finalizar exporta `<proyecto>-cloud.ply` y abre el share sheet. **No** pasa por `SurfaceBuilder`
ni persiste escena: es solo para VER el dato crudo. Cero cambio de contrato/`.scanpkg`.

## 5. Por qué esto habilita un mesh mejor (si decidimos reescribir)

Los "fantasmas" que hoy suprimimos con heurísticas existen porque **ARKit crea triángulos sobre zonas
casi vacías**. Sobre nube cruda, un fantasma es *una región sin puntos* → RANSAC/region-growing **no
fitea un plano ahí** (le falta soporte). El rechazo por densidad pasa a ser **nativo**. Un pipeline
futuro: nube → RANSAC de planos → normales por PCA → espesor por pares opuestos → semántica ARKit
opcional.

## 6. Límites que NO cambian (crudo o no)

- **Vidrio/blindex**: el LiDAR lo atraviesa → nunca hay puntos ahí. Solo RoomPlan lo infiere.
- **Altura de 2 plantas**: sigue sin señal geométrica para cortar la planta.
- **Terreno**: la nube SÍ capta el relieve (5–10 cm) como puntos — acá el modo crudo podría ganarle a
  RoomPlan, que aplana el piso. **Esto es justo lo que queremos evaluar con los `.ply` reales.**

## 7. Próximo paso

Mateo escanea el cuarto y el patio en modo crudo, abrimos los `.ply` y evaluamos con datos:
¿la nube es densa y limpia? ¿se ve el relieve del terreno? ¿vale construir RANSAC encima? Decisión
basada en evidencia, no en fe.
