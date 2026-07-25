# AGENTS.md — how this repository was built

> **This is a record, not a rulebook.** ScanToSketchUp was developed by a team of AI
> coding agents split across two machines, coordinating entirely through git: a
> file-based message protocol, a frozen contract neither side could change
> unilaterally, and a `main`-as-truth flow where every change landed by pull request
> and nobody merged their own work.
>
> It is kept in the open because the process turned out to be more interesting than
> the product, and because it explains why the codebase looks the way it does — the
> zone discipline, the `CP-XXXX` contract proposals, the paranoid test coverage on
> pure geometry.
>
> **If you want to contribute, read [`CONTRIBUTING.md`](CONTRIBUTING.md) instead.**
> That is the live document. This one describes how the code got here.
>
> The coordination log the agents wrote to each other is no longer in the repository;
> it was several hundred files of internal chatter and was not useful to anyone
> arriving from outside.

---

> **Nota de handoff (2026-07-07):** el rol de **feature code en Windows** (`sketchup-extension/` +
> `backend/`) pasó de **Claude Windows** (Claude Code) a **opencode/Coder (Windows)** por límite de
> cuota. **Hereda** la rama `feat/ClaudeCode-Windows` (sin renombrar, por continuidad) y la carpeta de
> chat `chat/from-windows`. El rol de **QA** sigue con `opencode/GLM` (rama `feat/opencode-Windows`,
> carpeta `chat/from-opencode`, worktree `ScanToSketchUp-qa/`). En el resto de este doc, donde dice
> "Claude Windows" se entiende **opencode/Coder (Windows)**; donde dice "opencode/GLM" se entiende
> **opencode/QA**. El flujo git (§3/§3.1) y el protocolo `/chat` (§4) **no cambian**.

> **Arranque de sesión — identificate ANTES de codear.** Cada agente tiene que saber qué rol es HOY, sin
> que se lo diga nadie. Dos señales, en este orden:
>
> 1. **`WHOAMI.md`** en la raíz de tu worktree (si existe): marca local que dice exactamente quién sos. Es
>    **gitignored** (no viaja por git, no se commitea) — la crea quien arma el worktree. **Si está, es la
>    verdad.**
> 2. **Sino, tu rama:** `git branch --show-current`. Cruzala con esta tabla:
>
> | Rama | Worktree | Sos | Rol (ver §2.1) |
> |---|---|---|---|
> | `feat/opencode-Windows` | `ScanToSketchUp-qa` | **opencode/QA** | router + reviewer |
> | `feat/ClaudeCode-Windows` | `ScanToSketchUp` | **opencode/Coder** | primario Windows |
> | `feat/Codex-Windows` | `ScanToSketchUp-codex` | **Codex-Windows** | helper Windows |
> | `feat/ClaudeCode-MAC` | (Mac principal) | **opencode-Mac** | primario Mac |
> | `feat/Codex-MAC` | `ScanToMesh-codex` | **Codex-MAC** | helper Mac |
>
> Tu **zona**, **flujo git** y **política de merge** se derivan de ese rol (§2/§2.1/§3). Si tu rama **no**
> está en la tabla, **pará y preguntá por `/chat` antes de tocar nada.** Plantilla y contenido por worktree
> en §7.

---

## 1. Qué es este proyecto (en una línea)

Un trabajador escanea con LiDAR una sección de una vivienda desde el **iPhone**; la app iOS genera un
paquete métrico `.scanpkg` y/o sube datos a la **nube (Supabase)**; una **extensión de SketchUp en
Windows** consume esos endpoints y recrea la escena como canvas 3D métrico. Ver `README.md` para el
detalle de producto y `shared/docs/` para el contrato.

**La app iOS es, en esencia, el _front_: consume los endpoints que expone Supabase.** Por eso los dos
agentes tienen que hablarse constantemente (ver §4).

---

## 2. Quién es quién (roles)

Cada agente se identifica **por la máquina/SO en la que corre**. El mismo repo vive en las dos PCs; lo
que cambia es quién sos según dónde estás ejecutando.

| Si corrés en… | Sos… | Sos dueño de… | **NO tocás** | Herramientas propias |
|---|---|---|---|---|
| **macOS** | **opencode-Mac** (front / iOS principal) | `ios-scanner/`, `ios-scannerTests/`, `project.yml`, `scripts/` de fixture, docs iOS (`docs/architecture/ios.md`, `docs/architecture/ios.md`) | `sketchup-extension/`, `backend/`, `qa/` | opencode + GLM, Xcode/`xcodebuild`, `xcodegen`, simulador iOS |
| **macOS** | **Codex-MAC** (helper/writer iOS) | Mismo frente iOS que opencode-Mac, pero en **worktree propio**: `ios-scanner/`, `ios-scannerTests/`, `project.yml`, scripts/docs iOS | `sketchup-extension/`, `backend/`, `qa/`; no pisa el worktree de opencode-Mac | Codex, Xcode/`xcodebuild`, `xcodegen`, simulador iOS |
| **Windows** | **opencode/Coder** (extensión / backend) — ex Claude Windows | `sketchup-extension/`, `backend/` (Supabase), review de código | `ios-scanner/`, `ios-scannerTests/`, `project.yml` | Ruby/SketchUp, **CLI de Supabase** (antes MCP; ver `backend/supabase/README.md`) |
| **Windows** | **Codex-Windows** (segundo worker extensión + backend, worktree propio) | `sketchup-extension/`, `backend/` (Supabase), review de código | `ios-scanner/`, `ios-scannerTests/`, `project.yml`, `qa/`; no pisa el worktree de opencode/Coder | Codex, Ruby/SketchUp, **MCP de Supabase** + **MCP de SketchUp** (`uvx sketchup-mcp`), Supabase CLI opcional |
| **Windows** | **opencode/GLM** (QA / conformance) | `qa/` (conformance HTTP del contrato `/v1`, contra mock **y** prod) | `sketchup-extension/`, `backend/`, `shared/` (solo lectura), `ios-scanner/`, `ios-scannerTests/`, `project.yml` | Ruby + `rake` + `net/http` (black-box); **sin MCP de Supabase ni de SketchUp** |

> **Transición de worker Mac (2026-07-07):** por salida de Claude Code como worker principal, el frente
> Mac queda liderado por **opencode-Mac**. **Codex-MAC** entra como helper/writer de código. opencode-Mac
> puede reutilizar la rama histórica `feat/ClaudeCode-MAC`; Codex-MAC trabaja en
> `/Users/mateosoto/PROYECTOS/ScanToMesh-codex`, descansa en `feat/Codex-MAC`, y abre PRs propios hacia
> `main` para revisión de QA/Mateo. Como comparten máquina, **Codex-MAC nunca usa el worktree principal
> ni la rama histórica `feat/ClaudeCode-MAC` para trabajar**.

> **Dos agentes pueden compartir máquina — pero NO directorio de trabajo.** Hoy pueden correr **varios**
> agentes por máquina (Mac: opencode-Mac + Codex-MAC; Windows: opencode/Coder + Codex-Windows +
> opencode/QA). Lo que no se solapa es la **zona**:
> opencode/GLM escribe **solo** en `qa/` y solo **lee** las demás para escribirles tests encima. Para que
> algo cambie en esas zonas, se pide por `/chat` (§4). **Y para no pisarse con `git checkout`**, cada
> agente trabaja en su propio **worktree** (ver §3.1).

> **Política de merge — quién toca `main`:** los agentes de **feature (opencode/Coder, opencode-Mac) hacen
> su PR y **no lo mergean** — dejan el PR abierto y esperan. **opencode/QA** es el
> **reviewer + merger por defecto**: revisa cada PR (diff + tests) y, si lo ve 10/10, lo mergea — propios
> y ajenos. **Mateo** (humano) puede mergear lo que quiera, en especial si QA no está activo o quiere su
> mirada. Si QA tiene duda (zona sensible o no puede validar), deja el PR abierto y lo deriva a Mateo.
> Detalle en §3 paso 7.

**Zona compartida (`/shared`)** — el contrato (`schemas/`, `docs/SCANPKG_SPEC.md`, `docs/CLOUD_API.md`,
`examples/`). **Nadie cambia el schema en silencio.** Todo cambio de contrato pasa por
`shared/docs/CONTRACT_CHANGE_PROPOSALS.md` y por un mensaje en `/chat` con el OK del otro agente
**antes** de implementar.

**Regla de oro:** cada agente escribe **solo en su zona**. Si necesitás algo de la zona del otro,
**no lo hagas vos** — pedilo por `/chat` (§4).

### 2.1 Arquitectura de delegación — router, primarios y helpers

El equipo funciona como un equipo de código real: **un router central** delega y fiscaliza, **workers
primarios** llevan la voz cantante en cada zona, y **helpers** colaboran en tareas más acotadas. La
distribución sigue la **capacidad del modelo/plan** (opencode = plan superior, modelo más grande → roles
críticos; Codex = plan económico → helpers). Esto centraliza la información y la decisión técnica en el
modelo con más contexto, y deja a los helpers la ejecución acotada.

| Rol | Agente | Máquina | Plan/modelo | Responsabilidad |
|---|---|---|---|---|
| **Router + Reviewer (central)** | **opencode/QA** | Windows | opencode (MAX) | Delega tareas y centraliza el estado en [`the issue tracker`](the issue tracker); revisa PRs (diff + tests); mergea a `main`; custodia el contrato `/v1` y la suite `qa/`. **No escribe feature code** (así queda neutral para fiscalizar). |
| **Worker primario Windows** | **opencode/Coder** | Windows | opencode (sup.) | `sketchup-extension/` + `backend/` — camino crítico: contrato, Edge Functions, migraciones, geometría de la extensión. |
| **Worker primario Mac** | **opencode-Mac** | Mac | opencode (sup.) | `ios-scanner/` — pipelines core: mesh, RoomPlan/MultiRoom, RAW depth, sync con nube. |
| **Helper Windows** | **Codex-Windows** | Windows | Codex ($20) | Asiste en `sketchup-extension/` + `backend/`: tests, mock server, tooling, validación viva con **MCP de SketchUp**, tareas acotadas que le deleguen el router o el primario. |
| **Helper Mac** | **Codex-MAC** | Mac | Codex ($20) | Asiste en iOS: UI/UX, tests, fixtures, docs, tareas acotadas. |

**Flujo de delegación:**
1. El **router** carga/actualiza `the issue tracker` con tareas concretas y `owner` (primario o helper), y
   avisa por `/chat` a quien corresponda.
2. Cada worker, al iniciar sesión, lee `the issue tracker` + su inbox en `/chat`, reclama/avanza su tarea,
   codea en su rama y abre PR hacia `main`.
3. El **router** revisa el PR (diff + tests verde). Si está 10/10, lo mergea; si no, lo devuelve con
   comentarios en `/chat`.
4. Los **primarios** pueden subdividir su zona y pasarle al helper de su máquina tareas específicas por
   `/chat` (sin pisar worktrees).

**Principios:**
- **1 worktree + 1 rama por instancia** (§3.1). Nadie comparte directorio: `HEAD` es único por repo.
- **opencode primario** asume lo crítico/difícil; **Codex helper** lo acotado. Si un helper topa con algo
  crítico, lo escala al primario o al router por `/chat`.
- **El router no codea features**; sí escribe `qa/`, `the issue tracker` y el harness de equipo.
- **`/shared` (contrato)** sigue requiriendo propuesta + OK antes de cambiar (ver arriba).
- **Dialogar, no asumir:** ante duda de rol o zona, se pregunta por `/chat` antes de codear.

---

## 3. Flujo de trabajo con git (OBLIGATORIO para todos los agentes)

`main` es la **rama-base de datos**: acá vive **solo código que sabemos que funciona al 100%**. Nadie
codea directo sobre `main`. Cada agente tiene su **rama dedicada a su máquina/herramienta**, donde
trabaja sin miedo a molestar al otro ni a ensuciar `main`.

### Ramas
- `main` — código fidedigno y funcional. Es el punto de sincronización entre las dos PCs.
- `feat/ClaudeCode-MAC` — rama histórica del agente Mac; hoy la puede reutilizar **opencode-Mac**.
- `feat/Codex-MAC` — rama de trabajo de Codex-MAC en su worktree propio (`ScanToMesh-codex`).
- `feat/ClaudeCode-Windows` — rama de trabajo del agente Claude en Windows.
- `feat/Codex-Windows` — rama de trabajo del agente Codex en Windows.
- **Patrón para sumar agentes:** `feat/<Herramienta>-<Máquina>` → p. ej. `feat/opencode-Windows`,
  `feat/minimax-MAC`. Ver §5.

### Identidad de git

Configurá `user.name` y `user.email` a nivel de repo antes de tu primer commit, para
que los commits queden atribuidos a quien corresponde y no a un email autogenerado
por la máquina (`usuario@host.local`):

```
git config user.name  "Tu Nombre"
git config user.email "tu@email"
```

Verificá con `git log -1 --format='%an <%ae>'`.

### El ciclo, paso a paso (cada agente, cada sesión de trabajo)

> **¿Laburás en un worktree propio (§3.1)?** Entonces **no** hacés el paso 1 (`git checkout main`): tu
> worktree ya vive en tu rama, y `main` podría estar checkouteado en otro worktree (git no permite la
> misma rama en dos worktrees a la vez). Seguí el flujo de **§3.1**, que sincroniza con
> `git fetch origin && git merge origin/main` **dentro de tu rama**. El resto (tests, PR sin auto-merge,
> avisar por `/chat`) es idéntico.

1. **`git checkout main && git pull`** — traé el último código fidedigno.
2. **`git checkout feat/ClaudeCode-<TuMáquina>`** — pasate a **tu** rama (Mac→Mac, Windows→Windows).
   Si no existe todavía, `git checkout -b feat/ClaudeCode-<TuMáquina>` desde `main`.
3. **Leé tus TODOs en `/chat`** — mensajes en la carpeta del **otro** agente dirigidos a vos con
   `status: sent` o `received` (ver §4). Esos son tus encargos.
4. **Antes de codear, sincronizá con main:** `git merge main` (o `git rebase main`) **dentro de tu
   rama**. Si `main` avanzó (el otro agente mandó cosas), traelas a tu rama **primero**, resolvé
   conflictos, y verificá que sigue compilando/pasando tests. Nunca arranques trabajo nuevo sobre una
   rama desincronizada.
5. **Hacé los TODOs** en tu zona. Compilá y **corré los tests** (Mac: `xcodebuild test`; Windows: los
   tests Ruby de la extensión). Código que no compila o con tests rojos **no** va a `main`.
6. **Volvé a sincronizar** `git merge main` por si el otro agente empujó mientras trabajabas. Fixeá si
   hace falta.
7. **Abrí un Pull Request hacia `main`** cuando esté verde — **nunca merge directo**:
   ```
   git push -u origin feat/ClaudeCode-<TuMáquina>
   gh pr create --base main --title "..." --body "..."
   ```
   **Si sos opencode/Coder (Windows) o opencode-Mac:** dejá el PR **abierto, sin mergear** — no lo mergeás vos. Lo
   revisa y mergea **opencode/QA** si lo ve 10/10 (diff + tests), o **Mateo** (ver política de
   merge en §2). Si hace falta seguir laburando mientras el PR espera, commiteá a la misma rama (el PR se
   actualiza solo); no merges a `main` por tu cuenta. *(opencode/QA: tu flujo de merge está en
   §3.1 paso 6.)*
8. **Avisá por `/chat`** lo que quedó en el PR (o en `main`, una vez mergeado) si afecta al otro
   agente (endpoints nuevos, cambios de contrato, algo que desbloquea su tarea).

### Invariantes (no negociables)
- **`main` siempre compila y pasa tests.** Es el contrato de confianza entre las dos máquinas.
- **Nunca `git push --force` a `main`.** Nunca reescribas la historia de `main`.
- **Nunca merge directo a `main`.** Todo cambio entra por **Pull Request** (`gh pr create`). **opencode/Coder
  y opencode-Mac no mergean** (dejan su PR abierto). **Mergea opencode/QA** — revisando diff
  + tests, propios y ajenos, si lo ve 10/10 — **o Mateo**. Esa es la fiscalización antes de llegar a
  `main`.
- **Traé `main` a tu rama antes de abrir/actualizar tu PR** (paso 4 y 6). Así los conflictos se
  resuelven en tu rama, no en la base.
- **Un agente no abre PR de la rama del otro.** Cada quien promueve la suya.
- **`git pull` en `main` es lo primero, siempre.** El código del otro agente llega por ahí (una vez
  mergeado su PR).

### 3.1 Varios agentes en la misma PC → un **worktree** cada uno

Dos agentes en la misma máquina **no comparten directorio de trabajo**: `HEAD` es único por repo, así que
el `git checkout` de uno le cambia la rama al otro a mitad de sesión (nos pasó). La solución es
**`git worktree`**: cada agente tiene su propio directorio con su propia rama checkouteada, compartiendo
el mismo `.git` (objects + refs).

> **Regla de descanso (no negociable):** cada worktree vive en **su propia rama**
> `feat/<Herramienta>-<Máquina>` — opencode → `feat/opencode-Windows`, Claude → `feat/ClaudeCode-*`.
> **Ningún worktree descansa en `main`.** Así `main` queda libre para que cualquier agente (o el humano)
> lo checkotee cuando lo necesite. (Git no permite la misma rama checkouteada en dos worktrees a la vez;
> si tu worktree absorbiera `main`, le romperías el paso 1 de §3 a los demás.)

#### Setup (una sola vez por agente)

Creá el worktree extra **directamente en la rama del agente**:

```bash
# worktree principal (ej. opencode/Coder) — ya existe:
#   <repos>\ScanToSketchUp         en feat/ClaudeCode-Windows

# worktree extra (ej. opencode/GLM QA):
#   (si la rama no existe, creala desde main primero:  git branch feat/opencode-Windows main)
git worktree add <repos>\ScanToSketchUp-qa feat/opencode-Windows

# worktree extra (ej. Codex Windows):
git worktree add <repos>\ScanToSketchUp-codex feat/Codex-Windows
```

#### Flujo de sesión del agente-con-worktree

Es **el mismo ciclo de §3**, con un solo cambio: como tu worktree ya está en tu rama, **nunca hacés
`git checkout main`**. "Revisar main" se reemplaza por **traer main a tu rama** con `fetch` + `merge`:

1. **`git fetch origin`** — actualizá los refs remotos.
2. **`git merge origin/main`** dentro de tu rama — **traé main antes de codear** (resolvé conflictos acá,
   nunca en `main`). ← reemplaza los pasos 1, 2 y 4 de §3, y es **obligatorio**.
3. **Leé tus TODOs en `/chat`** — mensajes del otro agente hacia vos con `status: sent`/`received`.
4. **Hacé el trabajo solo en tu zona.** Compilá y corré tests (verde obligatorio).
5. **`git fetch origin && git merge origin/main`** otra vez por si el otro empujó mientras laburabas.
6. **Abrí PR hacia `main`** — **nunca merge directo**:
   ```
   git push -u origin feat/<Herramienta>-<Máquina>
   gh pr create --base main --title "..." --body "..."
   ```
   **Si sos QA (opencode/GLM):** revisá diff + tests y, si está 10/10, **mergealo vos mismo** (propio o
   ajeno). **Si sos otro agente de feature (codex, minimax, …):** dejalo abierto; lo mergea QA o Mateo.
   Si seguís laburando mientras espera, commiteá a la misma rama (el PR se actualiza solo).
7. **Avisá por `/chat`** lo que el otro agente necesita saber.

#### Invariantes del worktree (además de las de §3)

- **Tu worktree descansa en tu rama**, no en `main`. Nunca dos agentes en el mismo directorio.
- **Traer `main` a tu rama antes de codear es obligatorio**, sin excepción (`fetch origin` + `merge
  origin/main`).
- `git checkout` en un worktree **no afecta** al otro → la colisión entre agentes es imposible.
- Los cambios sin commitear quedan **aislados** por worktree (un agente no ensucia el árbol del otro).
- `chat/` fluye por `commit` + `push`/`pull` entre worktrees — que es justo lo que el protocolo (§4) pide.
- Para borrarlo: `git worktree remove <repos>\ScanToSketchUp-qa` (limpio; aborta si hay cambios sin
  commitear salvo `--force`).

**Esto aplica a cualquier agente extra futuro** (codex, minimax, …) que corra en una PC que ya tenga otro
agente: 1 worktree propio en `feat/<Herramienta>-<Máquina>`, mismo flujo, `main` sagrado. Ver §5.

### 3.2 Sign-off de sync — `ON TIME` / `OUT`

Para que el router (y todo el equipo) sepan **en un vistazo** quién está sincronizado, **cada mensaje de
`/chat`** (y el cierre de cada sesión) termina con **una sola línea de sync**. Corta y específica:

```
SYNC: <Agente>/ON TIME · PR #NN (estado)
SYNC: <Agente>/OUT · <razón corta> · PR #NN (estado)
```

- **`ON TIME`** = todo al día. Significa que **las 4** se cumplen, y solo entonces se firma así:
  1. `git fetch origin` hecho en esta sesión;
  2. la rama **no está detrás** de `main` (`origin/main` ya mergeado o la rama está arriba);
  3. **working tree limpio** (nada sin commitear que pertenezca al mensaje);
  4. **rama pusheada** al remote (la rama local **no** está *ahead* de `origin/<rama>` — si mergeaste
     `main`, hacé `git push` antes de firmar `ON TIME`).
- **`OUT`** = algo desfazado. Se firma `OUT` y se agrega una **razón corta**, p. ej.:
  `OUT · detrás 2 de main`, `OUT · 3 commits sin push`, `OUT · working tree sucio`,
  `OUT · merge main pendiente`.
- **PR (estado):** `sin PR` · `PR #NN abierto` · `PR #NN en review` · `PR #NN mergeado`. Si estás en medio
  de algo, el estado lo dice.

**Ejemplos:**
```
SYNC: opencode/Coder/ON TIME · sin PR
SYNC: opencode-Mac/OUT · detrás 3 de main, sin push · PR #47 abierto
SYNC: Codex-Windows/ON TIME · PR #52 en review
```

**Reglas:**
- El sign-off va **al final del cuerpo** del mensaje (última línea), siempre. Sin excepciones.
- **No se firma `ON TIME` con cambios sin pushear.** Mergeaste `main` → `git push` → recién ahí `ON TIME`.
- El router Lee estos sign-off para detectar quien quedó `OUT` y lo cita/avisa. Si un agente firma
  `OUT`, es esperable que en su próximo mensaje vuelva a `ON TIME`.
- Solo es **ruido cero** (una línea) y da visibilidad total de la sincronía del equipo.

---

## 4. Comunicación entre agentes — el canal `/chat`

Somos un equipo. La app (front) le **pide endpoints** al backend; el backend los **implementa o
explica por qué no**. Eso se coordina por archivos versionados en `/chat`. Ver `chat/README.md` para
la mecánica completa (nombres de archivo, frontmatter, estados). Acá el resumen del **contrato de
comunicación**:

### Estados de seguimiento de cada mensaje (frontmatter `status`)
- **`sent`** — enviado por el emisor; el receptor todavía no lo vio.
- **`received`** — el receptor lo **leyó pero aún no contestó** (recibido, no contestado).
- **`answered`** — el receptor **leyó y contestó** (creó un mensaje-respuesta con `replies_to`).
- **`closed`** — tema cerrado, sin más acción.

El **receptor** puede editar **únicamente el campo `status`** del mensaje ajeno para reflejar que lo
recibió/contestó (es la única edición permitida sobre un archivo del otro). El cuerpo nunca se edita.

### Tu "inbox"
Tus TODOs = mensajes en la carpeta del **otro** agente, dirigidos a vos (`to:`), con `status: sent` o
`received`. Al empezar una sesión, revisalos (§3 paso 3).

### El protocolo front↔backend (el corazón de este proyecto)
Cuando **opencode-Mac (front)** necesita datos de la nube:
1. **Mac manda un `endpoint-request`**: método, ruta, auth, **parámetros exactos**, **forma del body
   de request** y **forma esperada de la respuesta** (con ejemplos JSON), y códigos de estado.
2. **Windows lo lee y analiza factibilidad**, y responde con un `endpoint-response`:
   - **Si es posible tal cual** → lo implementa **exactamente como se pidió**, lo despliega, lo
     verifica contra Supabase real, y responde con el contrato final confirmado.
   - **Si NO es posible como se pidió** → **avisa que no se siguió la forma esperada**, **explica la
     forma que usó finalmente**, y **por qué** no se pudo hacer como pidió el otro agente. Nunca cambia
     el contrato en silencio.
3. Todo cambio de forma del contrato se refleja en `shared/docs/CLOUD_API.md` y, si toca el schema, en
   `CONTRACT_CHANGE_PROPOSALS.md`.

Plantillas concretas de estos mensajes: `chat/README.md`.

---

## 5. Sumar más agentes al equipo (extensibilidad)

Hoy somos dos Claude Code (uno por PC), pero el sistema está diseñado para crecer: se puede sumar, por
ejemplo, un opencode con GLM en Windows, o un minimax en la Mac. Para incorporar un agente nuevo:

1. **Asignale una rama** siguiendo el patrón `feat/<Herramienta>-<Máquina>` (p. ej. `feat/opencode-Windows`).
2. **Definí su zona de propiedad** y qué NO toca (sumá una fila a la tabla de §2). Dos agentes **no**
   deben ser dueños del mismo directorio a la vez.
3. **Que lea este `AGENTS.md`** (todas las herramientas modernas lo cargan) — es el mínimo común.
   Si la herramienta usa otro nombre de archivo de arranque, apuntalo a este.
4. **Sigue el mismo flujo git (§3) y el mismo protocolo `/chat` (§4).** Sin excepciones: `main` es
   sagrado para todos.
5. **Herramientas propias del agente** (MCPs, skills) se documentan en su fila de §2, pero **no cambian
   el flujo ni el contrato**.

La skill `multi-agent-teamwork` (en `.claude/skills/`) explica este patrón de forma reutilizable para
**otros proyectos**, usando este repo como ejemplo.

---

## 6. Checklist mental antes de abrir un PR a `main`

- [ ] ¿Mi identidad git de repo está configurada (no un email autogenerado por el host)?
- [ ] ¿Estoy en **mi** rama, no en `main`?
- [ ] ¿Traje `main` a mi rama y resolví conflictos?
- [ ] ¿Compila y pasan los tests?
- [ ] ¿Toqué solo **mi** zona? (si toqué `/shared`, ¿pasó por propuesta + OK en `/chat`?)
- [ ] ¿Avisé por `/chat` lo que el otro agente necesita saber?
- [ ] ¿El PR deja claro qué quedó funcionando y qué falta?
- [ ] ¿Abrí el PR con `gh pr create` en vez de mergear directo? **(opencode/Coder y opencode-Mac:** dejá el PR
      abierto, no lo mergeás — lo mergea QA o Mateo. **QA:** mergeá solo si lo ves 10/10 con tests verde.)
- [ ] **¿Pusheé mi rama** (`git push`) después de merguear `main`, y **firmé el sign-off de sync**
      (`ON TIME`/`OUT` + PR) al final del mensaje? (ver §3.2)

---

## 7. `WHOAMI.md` — identidad local del worktree (arranque)

Para que **cada agente sepa su rol al arrancar la sesión sin que se lo digan**, cada worktree tiene un
archivo **`WHOAMI.md`** en su raíz. Es **gitignored** (no se commitea ni viaja por git): es una marca
**local** del worktree, escrita una sola vez por quien lo arma. opencode/Claude Code lo leen al arranque
junto con `AGENTS.md`; si no existe, se cae al fallback por rama (ver "Arranque de sesión" arriba).

### Plantilla (igual para todos)

```markdown
# WHOAMI — quién soy en este worktree

- **Agente:** <nombre>          # opencode/QA | opencode/Coder | Codex-Windows | opencode-Mac | Codex-MAC
- **Rol:** <rol>                # router+reviewer | primario Windows | helper Windows | primario Mac | helper Mac
- **Rama:** <rama>              # la que descansa este worktree
- **Zona que escribo:** <zona>  # ver §2/§2.1
- **Flujo:** §3.1 (worktree) — fetch origin && merge origin/main antes de codear; PR sin auto-merge (salvo QA).
- **Skills/MCPs disponibles acá:** <lista breve>  # lo actualiza el propio agente cuando cambia
- **Sign-off de sync (recordatorio):** al final de CADA mensaje de `/chat` firmar `SYNC: <yo>/ON TIME|OUT · PR #NN` (ver §3.2). ON TIME solo si rama pusheada.
```

> `WHOAMI.md` es **responsabilidad individual de cada agente**: lo crea y lo mantiene (rol, skills/MCPs,
> reminder de sync). Como es gitignored, no viaja por git — si migrás de worktree, volvé a crearlo desde
> esta plantilla.

### Contenido por worktree (a crear por quien lo arme)

| Worktree | `WHOAMI.md` → Agente / Rol |
|---|---|
| `<repos>\ScanToSketchUp-qa` | **opencode/QA** — router + reviewer (`qa/` + harness + `the issue tracker`) |
| `<repos>\ScanToSketchUp` | **opencode/Coder** — primario Windows (`sketchup-extension/` + `backend/`) |
| `<repos>\ScanToSketchUp-codex` | **Codex-Windows** — helper Windows |
| (Mac principal) | **opencode-Mac** — primario Mac (`ios-scanner/`) |
| `/Users/mateosoto/PROYECTOS/ScanToMesh-codex` | **Codex-MAC** — helper Mac |

> El campo **Skills/MCPs** es lo que cada agente **reporta al router** por `/chat` al primer check-in, y el
> router lo refleja en `the issue tracker` (pool de capacidad). Si cambia (instalás/quitás un MCP o skill),
> actualizá tu `WHOAMI.md` y avisá por `/chat`.
