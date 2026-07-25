# App Store readiness — ScanToSketchUp

Estado de lo que Apple exige para publicar (no solo el binario: pantallas, textos e info).
Marcá `[x]` a medida que se completa en App Store Connect.

## 1. Documentos legales (generados en `docs/legal/`)
- [x] **Política de Privacidad** — `docs/legal/privacy-policy.md`
- [x] **Términos / EULA** — `docs/legal/terms-of-service.md`
- [ ] **Hostearlos en una URL pública** (Apple valida que carguen). Recomendado: **GitHub Pages**
  del repo → Settings → Pages → Source `/docs`. Quedaría, por ej.:
  `https://mats2208.github.io/ScanToSketchUp/legal/privacy-policy` — actualizar la URL en
  App Store Connect (campo "Privacy Policy URL") y el link in-app apunta ahí.

## 2. Requisitos in-app (construidos en la app — Etapa 4)
- [x] **Link a la Política de Privacidad** accesible dentro de la app (Ajustes → Legal).
- [x] **Link a Términos** (Ajustes → Legal).
- [x] **Borrado de cuenta in-app** (Ajustes → Cuenta → Borrar cuenta) — **requisito duro** de Apple
  (guideline 5.1.1(v)) para apps con cuentas.
  - ⚠️ **Dependencia backend**: el flujo in-app está, pero borrar la cuenta de verdad necesita un
    endpoint en Supabase (GoTrue admin `deleteUser` + cascade de scans/storage del dueño). Hoy no
    existe → **coordinar con el lado backend** (por `/chat` o Supabase MCP). Hasta que exista, el
    botón puede: cerrar sesión + borrar datos locales + abrir un mailto de solicitud de borrado
    (fallback aceptado por Apple si además hay borrado real ≤ pronto). Marcar como bloqueante para
    el submit final.
- [x] **String de permiso de cámara** (`NSCameraUsageDescription`) — ya en `project.yml`. Revisar
  que el texto sea claro (uso: escanear la pared/cuarto con cámara + LiDAR).

## 3. Etiquetas de privacidad (App Privacy — cuestionario en App Store Connect)
Declarar estos tipos de datos. **Tracking: NO** (no hay IDFA ni SDKs de tracking) → **no requiere ATT**.

| Tipo de dato | ¿Recolectado? | Vinculado a identidad | Uso (purpose) | Tracking |
|---|---|---|---|---|
| **Contact Info → Email Address** | Sí | Sí | App Functionality (autenticación/cuenta) | No |
| **User Content → Other User Content** (los escaneos: geometría + preview) | Sí | Sí | App Functionality (guardar/sincronizar) | No |
| **Identifiers → User ID** | Sí | Sí | App Functionality | No |
| **Usage Data** | No | — | — | — |
| **Diagnostics / Crash** | No (no hay SDK de crash) | — | — | — |
| **Location, Photos, Contacts, Health** | No | — | — | — |

Notas para el cuestionario:
- Cámara/LiDAR se procesan **en el dispositivo**; NO se sube el feed crudo → no se declara "Camera"
  como dato recolectado (es acceso a sensor on-device, no colección de datos).
- No se vende ni comparte data para publicidad → "Do Not Sell/Share": no aplica.

## 4. Metadata de la ficha (App Store Connect)
- [ ] **Nombre** y **subtítulo**.
- [ ] **Descripción** + **keywords** (usar skill `app-store` para ASO — pendiente).
- [ ] **Categoría**: Graphics & Design (o Productivity).
- [ ] **Screenshots** por tamaño requerido (6.9"/6.5"/etc.). Plan: Inicio, escaneo RoomPlan en vivo,
  preview 3D (USDZ), Biblioteca, export a SketchUp. (Se pueden capturar del iPhone 13 Pro Max.)
- [ ] **App icon** 1024×1024 (ya existe `AppIcon-1024.png` — revisar calidad).
- [ ] **URL de soporte** (obligatoria) + **URL de marketing** (opcional).
- [ ] **Rango de edad** (probable 4+).
- [ ] **Export compliance** (usa HTTPS estándar → normalmente "exento").

## 5. Requisitos de build / técnica
- [x] Firma de desarrollo OK (team `<your-team-id>`, instala en device).
- [ ] Build de **Release** archivado y subido vía Xcode/`xcodebuild archive` + `altool`/Transporter.
- [ ] Cumplir **App Review Guidelines** (5.1 Privacy, 2.1 Completeness). Login con cuenta de demo
  para el revisor (o permitir uso sin login para el flujo local).
- [ ] **Sign in with Apple**: si se ofrece login social de terceros (Google), Apple exige también
  ofrecer **Sign in with Apple** (guideline 4.8) — **pendiente de agregar** o quitar Google del
  submit inicial.

## 6. Bloqueantes actuales (antes del submit real)
1. **Endpoint de borrado de cuenta** en el backend (coordinar).
2. **Sign in with Apple** si se mantiene Google (guideline 4.8).
3. Hostear los docs legales y poner las URLs en Connect.
4. Screenshots + descripción + keywords (skill `app-store`).

_Actualizado: 2026-07-15._
