# frozen_string_literal: true

module ScanToSketchUp
  # Extension version (SemVer). 0.2.0 = nube (escaneos + biblioteca de componentes
  # por cuenta) + login email/pass y Google SSO. 0.5.0 = fin de los cuelgues
  # "Not Responding" (sync/insert/delete/export ya no bloquean el hilo
  # principal) + tema claro profesional + login con Google más rápido +
  # "Add Selection as Assembly". 0.6.0 = fix de una regresión de 0.5.0 (login
  # con Google roto por un mutex sostenido durante I/O bloqueante; se revirtió
  # el uso de background threads para red, ya no confiables en este entorno)
  # + borrar escaneos (nube y local) + borrar componentes locales. 0.7.0 =
  # arreglo real de "Borrar" (window.confirm/prompt no funcionan dentro de
  # UI::HtmlDialog — reemplazados por un modal propio) + latencia real del
  # login reducida (loadScans en paralelo, status de escaneos locales
  # memoizado, warm_backend eliminado por no cumplir su propósito).
  # Independiente del formatVersion del .scanpkg (contrato), que sigue en su
  # propia numeración.
  # 0.8.0 = Carpetas (CP-0002): agrupar escaneos, mover/renombrar/borrar, UI
  # con secciones colapsables. Expansión CP-0003: mover en lote, contador de
  # escaneos, orden manual (subir/bajar), sub-carpetas anidadas con
  # selección múltiple. openings[] (CP-0001): ventanas/puertas cortan un
  # agujero real en la pared (host-lookup con fallback geométrico).
  # 0.8.1 = fix: volver a la pestaña Escaneos recargaba todo de la nube cada
  # vez (gasto de red + UI lageada). Ahora carga una sola vez por sesión y
  # queda en RAM; "Actualizar" y cualquier mutación (crear/borrar/mover/
  # importar carpeta o escaneo) siguen forzando una recarga real.
  # 0.9.0 = CP-0005: surface.polygonM (schema 0.1.2) — superficies no
  # rectangulares se recrean como cara poligonal real, con fallback al
  # rectángulo si el polígono es inválido.
  # 0.10.0 = BLG-14: ventanas y puertas literales (marco + vidrio / marco en
  # U + hoja + manija) sobre el hueco ya cortado; fix del corte al ras del
  # borde de pared (OpeningBounds, clamp 1mm). BLG-13: los objetos
  # clasificados por RoomPlan (objects[].type desde 0.1.2) se construyen como
  # muebles paramétricos con las dimensiones reales (mesa, silla, sofá, cama,
  # storage, TV, electrodomésticos); confidence < 0.5, type desconocido o
  # build fallido caen a la caja proxy naranja.
  # 0.10.1 = fix con datos reales (Cuarto Completo): los objetos RoomPlan
  # reales vienen con Y local = arriba y dims [ancho, ALTO, prof] — los
  # muebles salían volcados 90° (mesa echada, cama partida). upright_frame
  # remapea cualquier convención a Z-up. + sink/toilet/bathtub como muebles,
  # umbral de confidence 0.5 → 0.25 (los .low de RoomPlan suelen estar bien
  # clasificados; decisión de producto), e íconos SVG propios en la toolbar.
  # 0.10.2 = BLG-17: los GET de la nube (lista de escaneos/carpetas) corren
  # async vía Sketchup::Http::Request — abrir "Escaneos" ya no congela
  # SketchUp esperando la red. Bridge del diálogo con respuesta diferida;
  # login y POST/PATCH siguen sincrónicos a propósito (cicatriz de 0.6.0).
  # 0.11.0 = sin backend compilado. La extensión ya no trae un servidor por
  # defecto: cada instalación apunta a la suya (Configuración -> Servidor, guía en
  # docs/selfhost/), y sin servidor configurado el diálogo lo explica en vez de
  # ofrecer un login imposible. Es un bump MENOR y no de parche a propósito: el
  # comportamiento por defecto cambia para quien actualiza. 0.10.2 llegó a
  # distribuirse con el backend hardcodeado, así que reusar ese número habría
  # dejado a esos installs sin oferta de actualización.
  VERSION = "0.11.0"

  # Major of the .scanpkg formatVersion this build understands. The contract is
  # frozen at 0.1.0; a consumer must reject a package whose major it does not
  # understand (see shared/docs/SCANPKG_SPEC.md, versioning policy).
  SUPPORTED_FORMAT_MAJOR = 0
end
