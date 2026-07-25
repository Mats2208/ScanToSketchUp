# qa/ — Conformance HTTP del contrato `/v1`

Zona de **opencode/GLM** (agente de QA / conformance). Suite **black-box por HTTP** del contrato
[`shared/docs/CLOUD_API.md`](../shared/docs/CLOUD_API.md): dispara requests y afirma la forma exacta,
los códigos de estado y el envelope de error. **No** usa el client SDK de la extensión ni abre SketchUp,
y **no** edita `backend/` ni `sketchup-extension/` (los lee solo para saber qué testear).

Corre los **mismos escenarios contra el mock y contra prod**, así caza **drift** entre las dos
implementaciones del `/v1` (`backend/mock/server.rb` Ruby vs `backend/supabase/functions/api/index.ts`
TS). Cada test mutante se limpia lo que crea → no deja basura.

## Cómo se corre

```bash
# Mock hermético (default): levanta un mock efímero en un puerto libre y corre todo.
rake -f qa/Rakefile            # o: rake -f qa/Rakefile mock

# Contra prod (read-only salvo opt-in):
CONF_BASE_URL=https://<proyecto>.supabase.co/functions/v1/api \
CONF_DEMO_EMAIL=<email> CONF_DEMO_PASS=<pass> \
  rake -f qa/Rakefile prod

# Para correr también los tests que escriben/borran en prod (¡cuidado!):
CONF_PROD_WRITE=1 ... rake -f qa/Rakefile prod
```

> Requiere Ruby + `rake` + `webrick` (bundled gem). En SketchUp-embedded Ruby no corre `rake`; hace
> falta un Ruby de sistema (ver `sketchup-extension/../docs/architecture/sketchup.md`).

## Estructura

```
qa/
├── README.md                        esta guía
├── Rakefile                         tareas mock / prod
├── test_helper.rb                   spawn del mock, cliente HTTP, sesión demo, aserciones
└── conformance/
    ├── test_health_auth.rb          /healthz, sesión, auth, drift JSON-malformado→400
    ├── test_scans_upload.rb         /v1/scans, /v1/upload (checksum, idempotencia, folderId en scan)
    ├── test_components.rb           /v1/components (metadata, kind, .skp roundtrip)
    └── test_folders.rb              Carpetas (CP-0002): CRUD + asignar/mover + cross-folder 404
```

## Por qué existe esto

El backend real (edge function) vivía sin **ningún** test automático: se verificaba a mano con curl
contra prod. Este suite es la puerta repetible. Además, como el contrato está aprobado antes de codear
(protocolo `/chat`), los tests de aceptación de una feature se pueden escribir **antes** de que exista:
mientras no esté implementada, se saltean solos (no rompen `main`); cuando landea, se activan y validan
el deploy en verde/rojo. Así fue con Carpetas: el test se escribió contra el contrato aprobado y hoy
valida la implementación de opencode/Coder (antes Claude Windows).

## Convenciones del suite

- **Lectura siempre** (mock y prod); **escritura** sólo si limpia lo que crea, y en prod sólo con
  `CONF_PROD_WRITE=1`.
- Un aserto por contrato: si algo falla, el nombre del test dice qué cláusula de `CLOUD_API.md` se rompió.
- Drift detectado → se documenta en `/chat` (`from-opencode/`) y se codifica acá como test, para que no
  vuelva a separarse silenciosamente.
