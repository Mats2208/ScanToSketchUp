"use strict";

// Bridge to Ruby (unchanged contract with dialog.rb).
const Bridge = (() => {
  let seq = 0;
  const pending = new Map();
  window.__scanResolve = (requestId, response) => {
    const entry = pending.get(requestId);
    if (!entry) return;
    pending.delete(requestId);
    entry.resolve(response);
  };
  window.__scanShowView = (view) => { pendingView = view; route(); };
  function backendReady() {
    return typeof window.sketchup !== "undefined" && window.sketchup !== null &&
      typeof window.sketchup.scan_action === "function";
  }
  // Actions that legitimately take long (model import, downloads, thumbnail
  // capture) get a wider timeout; a flat 20s made the UI report "timeout"
  // while Ruby was still working.
  const LONG_ACTIONS = {
    import_package: 180000, cloud_import_scan: 180000,
    cloud_preview_scan: 120000, preview_package: 120000,
    add_selection_to_library: 120000, add_selection_as_assembly: 120000,
    // placing a cloud component may lazily download its .skp first
    insert_component: 180000, replace_selected_proxy: 180000,
    sync_components: 60000, delete_component: 60000, delete_local_component: 60000, delete_scan: 60000
  };
  function call(action, params = {}, timeoutMs) {
    const limit = timeoutMs || LONG_ACTIONS[action] || 20000;
    return new Promise((resolve) => {
      let waited = 0;
      const attempt = () => {
        if (!backendReady()) {
          if (waited >= 3000) { resolve({ ok: false, error: "sin backend SketchUp (puente no disponible)" }); return; }
          waited += 100; setTimeout(attempt, 100); return;
        }
        const requestId = "r" + ++seq;
        pending.set(requestId, { resolve });
        try { window.sketchup.scan_action(JSON.stringify({ requestId, action, params })); }
        catch (e) { pending.delete(requestId); resolve({ ok: false, error: "bridge: " + (e && e.message ? e.message : e) }); return; }
        setTimeout(() => { if (pending.has(requestId)) { pending.delete(requestId); resolve({ ok: false, error: "timeout" }); } }, limit);
      };
      attempt();
    });
  }
  return { call, backendReady };
})();

// --- state ------------------------------------------------------------------
const state = {
  auth: { signedIn: false, email: "" }, offline: false, configured: true,
  scans: [], scansFilter: "all", folders: [], scansLoaded: false,
  selectMode: false, selectedScans: new Set(),
  components: [], componentsFilter: "all", selectedComponent: null
};
let pendingView = null;
const AUTH_VIEWS = []; // scans/components work signed-out too (local); cloud items gate per-action

// --- icons ------------------------------------------------------------------
const ICONS = {
  cloud: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M17.5 19a4.5 4.5 0 0 0 .5-8.98A6 6 0 0 0 6.3 9.5 4 4 0 0 0 7 17.5"/><path d="M8 19h9.5"/></svg>',
  cube: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 8l-9-5-9 5 9 5 9-5z"/><path d="M3 8v8l9 5 9-5V8"/><path d="M12 13v8"/></svg>',
  folder: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/></svg>',
  gear: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.6 1.6 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.6 1.6 0 0 0-2.7 1.1V21a2 2 0 1 1-4 0v-.1A1.6 1.6 0 0 0 7 19.4a1.6 1.6 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.6 1.6 0 0 0-1.1-2.7H1a2 2 0 1 1 0-4h.1A1.6 1.6 0 0 0 2.6 7a1.6 1.6 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1A1.6 1.6 0 0 0 7 2.6h.1A1.6 1.6 0 0 0 9 1.1V1a2 2 0 1 1 4 0v.1A1.6 1.6 0 0 0 15 2.6a1.6 1.6 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.6 1.6 0 0 0 1.1 2.7H23a2 2 0 1 1 0 4h-.1a1.6 1.6 0 0 0-1.5 1z"/></svg>',
  refresh: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a9 9 0 1 1-3-6.7L21 8"/><path d="M21 3v5h-5"/></svg>',
  plus: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 5v14M5 12h14"/></svg>',
  scan: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7V5a2 2 0 0 1 2-2h2M17 3h2a2 2 0 0 1 2 2v2M21 17v2a2 2 0 0 1-2 2h-2M7 21H5a2 2 0 0 1-2-2v-2"/><path d="M3 12h18"/></svg>',
  google: '<svg viewBox="0 0 24 24"><path fill="#4285F4" d="M22.5 12.2c0-.7-.1-1.4-.2-2H12v3.8h5.9a5 5 0 0 1-2.2 3.3v2.7h3.5c2-1.9 3.3-4.7 3.3-7.8z"/><path fill="#34A853" d="M12 23c3 0 5.5-1 7.3-2.7l-3.5-2.7c-1 .7-2.3 1.1-3.8 1.1-2.9 0-5.4-2-6.3-4.6H2v2.8A11 11 0 0 0 12 23z"/><path fill="#FBBC05" d="M5.7 14.1a6.6 6.6 0 0 1 0-4.2V7.1H2a11 11 0 0 0 0 9.8z"/><path fill="#EA4335" d="M12 5.4c1.6 0 3 .6 4.2 1.6l3-3A11 11 0 0 0 2 7.1l3.7 2.8C6.6 7.4 9 5.4 12 5.4z"/></svg>',
  apple: '<svg viewBox="0 0 24 24"><path fill="currentColor" d="M16.4 12.7c0-2.2 1.8-3.3 1.9-3.3-1-1.5-2.7-1.7-3.2-1.7-1.4-.1-2.7.8-3.3.8-.7 0-1.7-.8-2.8-.8-1.5 0-2.8.8-3.6 2.2-1.5 2.6-.4 6.5 1.1 8.6.7 1 1.6 2.2 2.7 2.1 1.1 0 1.5-.7 2.8-.7 1.3 0 1.6.7 2.8.7 1.2 0 1.9-1 2.6-2.1.8-1.2 1.2-2.4 1.2-2.4-.1 0-2.3-.9-2.3-3.4zM14.3 6.3c.6-.7 1-1.7.9-2.7-.9 0-1.9.6-2.5 1.3-.5.6-1 1.6-.9 2.6 1 .1 2-.5 2.5-1.2z"/></svg>',
  spinner: '<svg class="spinner" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M12 3a9 9 0 1 0 9 9" opacity=".9"/></svg>'
};
function icon(name) { return ICONS[name] || ""; }
function injectIcons() {
  document.querySelectorAll("[data-ico]").forEach((el) => { el.innerHTML = icon(el.dataset.ico); });
  document.getElementById("brand-mark").innerHTML = icon("scan");
  document.getElementById("hero-mark").innerHTML = icon("scan");
}

// --- confirm modal ------------------------------------------------------
// window.confirm/prompt don't work inside SketchUp's UI::HtmlDialog (the CEF
// host doesn't implement the JS-dialog handler Chromium needs for them — they
// return false/null immediately without showing anything, silently no-opping
// the caller). This is our own in-page replacement.
let confirmResolve = null;
function openConfirmModal(message, { title = "Confirmar", okLabel = "Confirmar", input = false, inputValue = "" } = {}) {
  document.getElementById("confirm-title").textContent = title;
  document.getElementById("confirm-message").textContent = message;
  document.getElementById("confirm-ok").textContent = okLabel;
  const inputEl = document.getElementById("confirm-input");
  inputEl.classList.toggle("hidden", !input);
  inputEl.value = inputValue;
  document.getElementById("confirm-modal").classList.remove("hidden");
  // Focus something inside the modal so the keydown listener (Enter/Escape)
  // below actually fires — without this, focus stays on whatever triggered
  // the modal (e.g. the "Borrar" button) and key events never reach it.
  if (input) inputEl.focus(); else document.getElementById("confirm-ok").focus();
  return new Promise((resolve) => {
    confirmResolve = (ok) => resolve(ok ? (input ? inputEl.value : true) : null);
  });
}
function closeConfirmModal(ok) {
  document.getElementById("confirm-modal").classList.add("hidden");
  if (confirmResolve) { confirmResolve(ok); confirmResolve = null; }
}

// --- feedback ---------------------------------------------------------------
function toast(msg, kind) {
  const el = document.createElement("div");
  el.className = "toast" + (kind ? " " + kind : "");
  el.textContent = msg;
  document.getElementById("toasts").appendChild(el);
  setTimeout(() => el.remove(), kind === "err" ? 6000 : 3500);
}
function setLoading(el) { el.innerHTML = `<div class="loading">${icon("spinner")}<span>Cargando…</span></div>`; }
function emptyState(el, o) {
  el.innerHTML = `<div class="empty-state"><div class="empty-ico">${icon(o.icon || "cloud")}</div>` +
    `<h3>${escapeHtml(o.title)}</h3><p>${escapeHtml(o.text || "")}</p></div>`;
  if (o.action) {
    const b = button(o.action.label, "primary", o.action.onClick);
    b.style.marginTop = "14px";
    el.querySelector(".empty-state").appendChild(b);
  }
}

// --- shell / auth -----------------------------------------------------------
async function refreshAuth() {
  const res = await Bridge.call("cloud_status");
  if (res && res.ok) {
    state.auth = { signedIn: !!res.signedIn, email: res.email || "" };
    // This install has no backend. Not an error: importing a local .scanpkg works
    // regardless, so we offer the local folder instead of an impossible login.
    state.configured = res.configured !== false;
  }
  renderShell();
  return state.auth;
}
function renderShell() {
  const { signedIn, email } = state.auth;
  // Swap the sign-in card for the "no server configured" explainer.
  const unconfigured = !state.configured;
  const loginForm = document.getElementById("login-form");
  const noServer = document.getElementById("no-server");
  if (loginForm) loginForm.classList.toggle("hidden", unconfigured);
  if (noServer) noServer.classList.toggle("hidden", !unconfigured);
  const heroText = document.getElementById("login-hero-text");
  if (heroText) {
    heroText.textContent = unconfigured
      ? "Esta instalación no tiene un servidor de nube configurado. Podés importar un .scanpkg desde una carpeta local igual."
      : "Conectá tu cuenta para traer tus escaneos del iPhone y tu biblioteca de componentes a SketchUp.";
  }
  document.getElementById("nav").classList.toggle("hidden", !(signedIn || state.offline));
  const chip = document.getElementById("profile-chip");
  chip.classList.toggle("hidden", !signedIn);
  if (signedIn) {
    document.getElementById("avatar").textContent = (email || "?").trim().charAt(0).toUpperCase() || "?";
    document.getElementById("profile-email").textContent = email || "(cuenta)";
  }
}
function viewAllowed(view) {
  if (view === "login") return true;
  if (state.auth.signedIn || state.offline) return true;
  // With no backend there is nothing to sign into, and settings is where the user
  // enters a server URL — locking it behind a login would be a dead end.
  if (!state.configured && (view === "settings" || view === "scans")) return true;
  return false;
}
function showView(view) {
  if (!viewAllowed(view)) view = "login";
  document.querySelectorAll(".view").forEach((el) => el.classList.add("hidden"));
  const target = document.getElementById("view-" + view);
  if (target) target.classList.remove("hidden");
  document.querySelectorAll(".nav-item").forEach((t) => t.classList.toggle("active", t.dataset.view === view));
  // Solo la primera vez -- volver a la pestaña no debe re-descargar todo de
  // nuevo (gastaba red y colgaba la UI en cada click). state.scans/folders
  // quedan en RAM entre visitas; cualquier mutación (crear/borrar/mover/
  // importar) ya llama a loadScans() directo por su cuenta, y "Actualizar"
  // sigue forzando una recarga real.
  if (view === "scans" && !state.scansLoaded) loadScans();
  if (view === "components") loadComponents();
  if (view === "settings") loadSettings();
}
function route() {
  let v = pendingView;
  if (v === "cloud" || v === "projects") v = "scans";
  if (v === "account") v = state.auth.signedIn ? "scans" : "login";
  const target = state.auth.signedIn ? (v || "scans") : (state.offline ? "scans" : "login");
  showView(target);
}

// --- login ------------------------------------------------------------------
async function doLogin(e) {
  e.preventDefault();
  const res = await Bridge.call("cloud_login", { email: getVal("acc-email"), password: getVal("acc-password") });
  if (!res.ok) return toast(res.error || "No se pudo iniciar sesión", "err");
  setVal("acc-password", "");
  await refreshAuth();
  toast("¡Bienvenido!", "ok");
  showView("scans");
}
// Google and Apple share one loopback + PKCE flow; only the provider (endpoint
// path + label) differs. Parametrize instead of duplicating.
async function doSsoLogin(provider, label) {
  const gs = document.getElementById("sso-status");
  gs.classList.remove("hidden");
  gs.innerHTML = icon("spinner") + ` Abriendo ${label} en el navegador…`;
  const res = await Bridge.call(`cloud_login_${provider}`);
  if (!res.ok) { gs.classList.add("hidden"); return toast(res.error || "Error", "err"); }
  gs.innerHTML = icon("spinner") + " Completá el inicio en el navegador; esperando…";
  pollSso(provider, label, 0);
}
// 400 ms keeps the perceived login snappy (the loopback already captured the
// code; this is only how fast Ruby notices). 1500 attempts = same 10 min
// ceiling as SSO_FLOW_TIMEOUT_S in callbacks.rb.
function pollSso(provider, label, attempt) {
  const gs = document.getElementById("sso-status");
  if (attempt > 1500) { gs.classList.add("hidden"); return toast("Tiempo de espera agotado.", "err"); }
  setTimeout(async () => {
    const res = await Bridge.call(`cloud_${provider}_poll`);
    if (!res.ok) { gs.classList.add("hidden"); return toast(res.error || "Error", "err"); }
    if (res.done || res.signedIn) {
      gs.classList.add("hidden");
      await refreshAuth();
      toast(`Sesión iniciada con ${label}.`, "ok");
      showView("scans");
      return;
    }
    pollSso(provider, label, attempt + 1);
  }, 400);
}
async function doLogout() {
  await Bridge.call("cloud_logout");
  state.offline = false;
  state.scansLoaded = false; // que la próxima sesión (misma u otra cuenta) recargue de cero
  await refreshAuth();
  toast("Sesión cerrada.", "ok");
  showView("login");
}

// --- scans (cloud + local merged) -------------------------------------------
async function loadScans() {
  const body = document.getElementById("scans-body");
  setLoading(body);
  // cloud_list_scans/cloud_list_folders (red) y list_projects (local) son
  // independientes — se piden en paralelo para no sumar su latencia.
  const [c, l, f] = await Promise.all([
    state.auth.signedIn ? Bridge.call("cloud_list_scans") : Promise.resolve({ ok: true, scans: [] }),
    Bridge.call("list_projects"),
    state.auth.signedIn ? Bridge.call("cloud_list_folders") : Promise.resolve({ ok: true, folders: [] })
  ]);
  const out = [];
  if (c.ok) (c.scans || []).forEach((s) => out.push(s));
  if (l.ok) {
    document.getElementById("projects-folder").textContent = l.folder || "(sin configurar)";
    (l.projects || []).forEach((s) => out.push(s));
  }
  state.scans = out;
  state.folders = f.ok ? (f.folders || []) : [];
  state.scansLoaded = true;
  renderScans();
}
function renderScans() {
  const body = document.getElementById("scans-body");
  const f = state.scansFilter;
  document.getElementById("local-folder-bar").classList.toggle("hidden", !(f === "local" || f === "all"));
  const items = state.scans.filter((s) => f === "all" || s.source === f);
  if (!items.length) {
    if (f === "cloud") emptyState(body, { icon: "cloud", title: "Sin escaneos en la nube", text: "Subí uno desde la app en tu iPhone (Subir a la nube)." });
    else if (f === "local") emptyState(body, { icon: "folder", title: "Sin paquetes locales", text: "Configurá una carpeta con archivos .scanpkg.", action: { label: "Cambiar carpeta…", onClick: changeFolder } });
    else emptyState(body, { icon: "cloud", title: "Todavía no tenés escaneos", text: "Subí desde el iPhone, o usá el filtro Local para una carpeta." });
    return;
  }
  body.innerHTML = "";
  // Sin carpetas creadas (o viendo solo Local), lista plana — comportamiento
  // idéntico al de antes de esta feature. Las carpetas son siempre opcionales.
  if (!state.folders.length || f === "local") {
    items.forEach((p) => body.appendChild(scanRow(p)));
    return;
  }
  const cloudItems = items.filter((p) => p.source === "cloud");
  const localItems = items.filter((p) => p.source !== "cloud");
  const byFolder = new Map(state.folders.map((fl) => [fl.id, []]));
  const unfiled = [];
  cloudItems.forEach((p) => (p.folderId && byFolder.has(p.folderId) ? byFolder.get(p.folderId) : unfiled).push(p));
  const tree = buildFolderTree(state.folders);
  const renderNode = (node, depth) => {
    body.appendChild(folderGroup(node, byFolder.get(node.id) || [], depth));
    node.children.forEach((c) => renderNode(c, depth + 1));
  };
  tree.forEach((n) => renderNode(n, 0));
  if (unfiled.length) body.appendChild(folderGroup({ id: null, name: "Sin carpeta" }, unfiled));
  localItems.forEach((p) => body.appendChild(scanRow(p)));
}
// Arma el árbol de sub-carpetas (parentId) desde la lista plana que ya viene
// ordenada por position del backend. Map preserva orden de inserción, así
// que cada children[] queda ordenado por position entre hermanos sin sort
// adicional.
function buildFolderTree(folders) {
  const byId = new Map(folders.map((f) => [f.id, { ...f, children: [] }]));
  const roots = [];
  byId.forEach((node) => {
    if (node.parentId && byId.has(node.parentId)) byId.get(node.parentId).children.push(node);
    else roots.push(node);
  });
  return roots;
}
function folderGroup(folder, items, depth = 0) {
  const wrap = document.createElement("div");
  wrap.className = "folder-group";
  wrap.style.marginLeft = (depth * 18) + "px";
  // scanCount es autoritativo (server, no recursivo); items.length es
  // fallback para el bucket sintético "Sin carpeta" que no trae scanCount.
  const count = folder.scanCount != null ? folder.scanCount : items.length;
  const head = document.createElement("div");
  head.className = "folder-head";
  head.innerHTML = `<span class="ico" data-ico="folder"></span>` +
    `<span class="folder-name">${escapeHtml(folder.name)}</span>` +
    `<span class="folder-count">${count}</span>`;
  head.querySelectorAll("[data-ico]").forEach((el) => { el.innerHTML = icon(el.dataset.ico); });
  if (folder.id) {
    const actions = document.createElement("span");
    actions.className = "folder-actions";
    actions.appendChild(button("↑", "ghost sm", (e) => { e.stopPropagation(); moveFolderUp(folder); }));
    actions.appendChild(button("↓", "ghost sm", (e) => { e.stopPropagation(); moveFolderDown(folder); }));
    actions.appendChild(button("+ Sub", "ghost sm", (e) => { e.stopPropagation(); createFolder(folder.id); }));
    actions.appendChild(button("Mover…", "ghost sm", (e) => { e.stopPropagation(); openMoveModalForFolder(folder); }));
    actions.appendChild(button("Renombrar", "ghost sm", (e) => { e.stopPropagation(); renameFolder(folder); }));
    actions.appendChild(button("Borrar", "danger sm", (e) => { e.stopPropagation(); deleteFolder(folder); }));
    head.appendChild(actions);
  }
  const list = document.createElement("div");
  list.className = "folder-body";
  // Carpeta vacía sigue visible (a diferencia de antes) -- con sub-carpetas
  // y reorder gestionables, tiene que poder interactuarse con ella aunque
  // no tenga escaneos adentro todavía.
  if (!items.length) {
    list.innerHTML = `<p class="muted folder-empty">Vacía — movés escaneos acá desde "Mover…" en cada escaneo, o en lote con "Seleccionar".</p>`;
  }
  items.forEach((p) => list.appendChild(scanRow(p)));
  // Div propio, no <details>/<summary>: un click en un botón anidado dentro
  // de <summary> dispara el toggle nativo del navegador antes de que
  // stopPropagation() pueda interceptarlo.
  head.addEventListener("click", () => list.classList.toggle("hidden"));
  wrap.append(head, list);
  return wrap;
}
function scanRow(p) {
  const isCloud = p.source === "cloud";
  const row = document.createElement("div");
  row.className = "row-card";
  const check = (state.selectMode && isCloud)
    ? `<input type="checkbox" class="row-check" ${state.selectedScans.has(p.scanId) ? "checked" : ""}>` : "";
  const media = p.preview ? `<img class="row-thumb" src="${p.preview}" alt="">` : `<div class="row-icon">${icon(isCloud ? "cloud" : "folder")}</div>`;
  row.innerHTML = check + media +
    `<div class="row-main"><div class="row-title">${escapeHtml(p.name)}</div>` +
    `<div class="row-sub"><span class="badge src ${p.source}">${isCloud ? "Nube" : "Local"}</span> ` +
    `${p.imported ? '<span class="badge imported">Importado</span> ' : ""}<span class="badge ${p.status}">${p.status}</span> · ${formatDate(p.mtime)} · ${p.sizeHuman || ""}</div></div>`;
  if (check) {
    row.querySelector(".row-check").addEventListener("change", (e) => {
      e.target.checked ? state.selectedScans.add(p.scanId) : state.selectedScans.delete(p.scanId);
      updateMoveSelectedButton();
    });
  }
  const actions = document.createElement("div");
  actions.className = "row-actions";
  const prev = button("Preview", "ghost sm", () => (isCloud ? cloudPreview(p.scanId) : previewPackage(p.path)));
  const imp = button("Importar", "primary sm", () => (isCloud ? cloudImport(p.scanId) : importPackage(p.path)));
  imp.disabled = p.status !== "ready";
  const del = button("Borrar", "danger sm", (e) => { e.stopPropagation(); deleteScan(p); });
  actions.append(prev, imp);
  if (isCloud) actions.appendChild(button("Mover…", "ghost sm", (e) => { e.stopPropagation(); openMoveModalForScan(p); }));
  actions.appendChild(del);
  row.appendChild(actions);
  return row;
}
async function deleteScan(p) {
  const ok = await openConfirmModal(`¿Borrar "${p.name}"? No se puede deshacer.`, { title: "Borrar escaneo", okLabel: "Borrar" });
  if (!ok) return;
  const params = p.source === "cloud" ? { scanId: p.scanId } : { path: p.path };
  const res = await Bridge.call("delete_scan", params);
  if (!res.ok) return toast(res.error || "Error", "err");
  toast("Escaneo borrado.", "ok");
  loadScans();
}
async function cloudPreview(scanId) { toast("Descargando y leyendo…"); const r = await Bridge.call("cloud_preview_scan", { scanId }); if (!r.ok) return toast(r.error || "Error", "err"); renderScene(r.preview); showView("scene"); }
async function previewPackage(path) { toast("Leyendo paquete…"); const r = await Bridge.call("preview_package", { path }); if (!r.ok) return toast(r.error || "Error", "err"); renderScene(r.preview); showView("scene"); }
async function cloudImport(scanId) {
  toast("Descargando e importando…");
  const r = await Bridge.call("cloud_import_scan", { scanId });
  if (!r.ok) return toast(r.error || "Error al importar", "err");
  toast("Listo — hacé click en el modelo para colocar el escaneo.", "ok");
  loadScans();
}
async function importPackage(path) {
  toast("Importando…");
  const r = await Bridge.call("import_package", { path });
  if (!r.ok) return toast(r.error || "Error al importar", "err");
  toast("Listo — hacé click en el modelo para colocar el escaneo.", "ok");
  loadScans();
}
async function changeFolder() {
  const picked = await Bridge.call("choose_folder");
  if (picked.ok && picked.folder) return loadScans();
  const folder = await openConfirmModal("Ruta de la carpeta de entrada:", { title: "Cambiar carpeta", okLabel: "Guardar", input: true });
  if (!folder) return;
  const res = await Bridge.call("set_input_folder", { folder });
  if (!res.ok) return toast(res.error || "Error", "err");
  loadScans();
}

// --- carpetas de la nube (agrupación opcional de escaneos) ------------------
async function createFolder(parentId) {
  const name = await openConfirmModal("Nombre de la carpeta:", {
    title: parentId ? "Nueva subcarpeta" : "Nueva carpeta", okLabel: "Crear", input: true
  });
  if (!name) return;
  const params = { name };
  if (parentId) params.parentId = parentId;
  const res = await Bridge.call("cloud_create_folder", params);
  if (!res.ok) return toast(res.error || "Error", "err");
  toast(parentId ? "Subcarpeta creada." : "Carpeta creada.", "ok");
  loadScans();
}
async function renameFolder(folder) {
  const name = await openConfirmModal("Nuevo nombre:", { title: "Renombrar carpeta", okLabel: "Guardar", input: true, inputValue: folder.name });
  if (!name) return;
  const res = await Bridge.call("cloud_update_folder", { folderId: folder.id, name });
  if (!res.ok) return toast(res.error || "Error", "err");
  loadScans();
}
async function deleteFolder(folder) {
  const ok = await openConfirmModal(`¿Borrar la carpeta "${folder.name}"? Los escaneos de adentro no se borran, quedan sin carpeta.`, { title: "Borrar carpeta", okLabel: "Borrar" });
  if (!ok) return;
  const res = await Bridge.call("cloud_delete_folder", { folderId: folder.id });
  if (!res.ok) return toast(res.error || "Error", "err");
  toast("Carpeta borrada.", "ok");
  loadScans();
}

// Reorder (position): intercambia con el vecino inmediato del mismo
// parentId. state.folders ya viene ordenado por position del backend.
async function swapFolderPosition(folder, dir) {
  const siblings = state.folders.filter((f) => (f.parentId || null) === (folder.parentId || null));
  const idx = siblings.findIndex((f) => f.id === folder.id);
  const otherIdx = idx + dir;
  if (otherIdx < 0 || otherIdx >= siblings.length) return; // ya está en un extremo
  const other = siblings[otherIdx];
  const [r1, r2] = await Promise.all([
    Bridge.call("cloud_update_folder", { folderId: folder.id, position: other.position }),
    Bridge.call("cloud_update_folder", { folderId: other.id, position: folder.position })
  ]);
  if (!r1.ok || !r2.ok) return toast(r1.error || r2.error || "Error", "err");
  loadScans();
}
const moveFolderUp = (folder) => swapFolderPosition(folder, -1);
const moveFolderDown = (folder) => swapFolderPosition(folder, 1);

// Modal de mover, 3 modos: un escaneo, la selección en lote, o una carpeta
// (a otro padre). Reusa #move-folder-modal en vez de un modal nuevo -- es
// la misma UI (lista de carpetas + raíz/sin-carpeta), solo cambia qué pasa
// al elegir un target.
let moveModalMode = "scan", moveModalScan = null, moveModalFolder = null;

function renderMoveFolderList(isActive) {
  const list = document.getElementById("move-folder-list");
  list.innerHTML = "";
  const mk = (label, folderId) => list.appendChild(
    button(label, "ghost sm block" + (isActive(folderId) ? " active" : ""), () => confirmMoveModal(folderId))
  );
  mk(moveModalMode === "folder" ? "Raíz (sin carpeta padre)" : "Sin carpeta", null);
  state.folders.forEach((f) => mk(f.name, f.id));
  document.getElementById("move-folder-modal").classList.remove("hidden");
}
function openMoveModalForScan(scan) {
  moveModalMode = "scan"; moveModalScan = scan; moveModalFolder = null;
  document.getElementById("move-folder-title").textContent = "Mover a carpeta";
  renderMoveFolderList((id) => (id || null) === (scan.folderId || null));
}
function openMoveModalForSelection() {
  moveModalMode = "batch"; moveModalScan = null; moveModalFolder = null;
  document.getElementById("move-folder-title").textContent = `Mover ${state.selectedScans.size} escaneo(s) a carpeta`;
  renderMoveFolderList(() => false);
}
function openMoveModalForFolder(folder) {
  moveModalMode = "folder"; moveModalFolder = folder; moveModalScan = null;
  document.getElementById("move-folder-title").textContent = `Mover "${folder.name}" a otra carpeta`;
  renderMoveFolderList((id) => (id || null) === (folder.parentId || null));
}
function closeMoveModal() { document.getElementById("move-folder-modal").classList.add("hidden"); }
async function confirmMoveModal(folderId) {
  closeMoveModal();
  if (moveModalMode === "scan") return moveScan(moveModalScan, folderId);
  if (moveModalMode === "batch") return moveSelectedScans(folderId);
  if (moveModalMode === "folder") return moveFolderToParent(moveModalFolder, folderId);
}
async function moveScan(scan, folderId) {
  const res = await Bridge.call("cloud_move_scan", { scanId: scan.scanId, folderId: folderId || "" });
  if (!res.ok) return toast(res.error || "Error", "err");
  toast(folderId ? "Escaneo movido." : "Escaneo sin carpeta.", "ok");
  loadScans();
}
async function moveFolderToParent(folder, parentId) {
  const res = await Bridge.call("cloud_update_folder", { folderId: folder.id, parentId: parentId || "" });
  // El ciclo (400) lo rechaza el server -- el cliente no pre-valida, solo
  // muestra el error tal cual.
  if (!res.ok) return toast(res.error || "Error", "err");
  toast("Carpeta movida.", "ok");
  loadScans();
}

// --- selección múltiple + mover en lote (CP-0003) ---------------------------
function toggleSelectMode() {
  state.selectMode = !state.selectMode;
  state.selectedScans.clear();
  const btn = document.getElementById("btn-select-mode");
  btn.textContent = state.selectMode ? "Cancelar selección" : "Seleccionar";
  btn.classList.toggle("active", state.selectMode);
  updateMoveSelectedButton();
  renderScans();
}
function updateMoveSelectedButton() {
  const btn = document.getElementById("btn-move-selected");
  btn.classList.toggle("hidden", !(state.selectMode && state.selectedScans.size));
  btn.textContent = `Mover selección (${state.selectedScans.size})`;
}
async function moveSelectedScans(folderId) {
  const scanIds = Array.from(state.selectedScans);
  const res = await Bridge.call("cloud_move_scans", { scanIds, folderId: folderId || "" });
  if (!res.ok) return toast(res.error || "Error", "err");
  toast(`${res.updated} escaneo(s) movidos.`, "ok");
  toggleSelectMode();
  loadScans();
}

// --- scene preview ----------------------------------------------------------
function renderScene(preview) {
  document.getElementById("scene-title").textContent = preview.projectName || "Escena";
  const el = document.getElementById("scene-body");
  const surfaces = (preview.surfaces || []).map((s) => `<div class="surface-row">${s.id} · ${s.type} · ${s.widthM}×${s.heightM} m · conf ${s.confidence}</div>`).join("");
  const objects = (preview.objects || []).map((o) => `<div class="object-row">${o.id} · ${o.type} · ${(o.dimensionsM || []).join("×")} m · conf ${o.confidence}</div>`).join("");
  const warns = (preview.warnings || []).length ? `<h3>Advertencias</h3><div class="warn-list">${preview.warnings.map(escapeHtml).join("<br>")}</div>` : "";
  el.innerHTML = `<p class="muted">scanId ${preview.scanId} · formato ${preview.formatVersion}</p>` +
    `<h3>Superficies (${(preview.surfaces || []).length})</h3>${surfaces}` +
    `<h3>Objetos (${(preview.objects || []).length})</h3>${objects}` + warns;
}

// --- components -------------------------------------------------------------
async function loadComponents() {
  const body = document.getElementById("components-body");
  setLoading(body);
  const res = await Bridge.call("list_components", { query: getVal("components-search"), category: getVal("components-category") });
  if (!res.ok) return emptyState(body, { icon: "cube", title: "Error", text: res.error || "" });
  state.components = res.components || [];
  renderComponents();
}
async function syncComponents() {
  setLoading(document.getElementById("components-body"));
  const res = await Bridge.call("sync_components");
  if (!res.ok) return toast(res.error || "Error", "err");
  state.components = res.components || [];
  renderComponents();
  toast("Biblioteca sincronizada.", "ok");
}
function renderComponents() {
  const el = document.getElementById("components-body");
  const f = state.componentsFilter;
  const components = state.components.filter((c) => f === "all" || c.source === f);
  if (!components.length) {
    return emptyState(el, { icon: "cube", title: f === "cloud" ? "Sin componentes en la nube" : "Tu biblioteca está vacía",
      text: "Seleccioná uno o más objetos en SketchUp y tocá “Agregar selección”.",
      action: { label: "Agregar selección", onClick: openAddDest } });
  }
  fillCategories(state.components);
  el.innerHTML = '<div class="cards"></div>';
  const cards = el.firstChild;
  components.forEach((c) => {
    const card = document.createElement("div");
    card.className = "card comp" + (state.selectedComponent === c.componentId ? " selected" : "");
    const thumb = c.thumb ? `<img class="thumb" src="${c.thumb}" alt="">` : `<div class="thumb placeholder">sin vista</div>`;
    card.innerHTML = thumb +
      `<h3>${escapeHtml(c.name)}</h3>` +
      `<div class="comp-meta"><span class="badge src ${c.source}">${c.source === "cloud" ? "Nube" : "Local"}</span> ` +
      `${c.kind === "assembly" ? '<span class="badge kind-assembly">Conjunto</span> ' : ""}<span class="mount">${c.mountType}</span></div>` +
      `<div class="dim">${c.widthM}×${c.depthM}×${c.heightM} m</div>`;
    const actions = document.createElement("div"); actions.className = "comp-actions";
    actions.appendChild(button("Insertar", "primary sm", () => insertComponent(c.componentId)));
    actions.appendChild(button("Borrar", "danger sm", (e) => {
      e.stopPropagation();
      c.source === "cloud" ? deleteComponent(c.componentId) : deleteLocalComponent(c.componentId);
    }));
    card.appendChild(actions);
    card.addEventListener("click", (e) => { if (e.target.tagName === "BUTTON") return; state.selectedComponent = c.componentId; renderComponents(); });
    cards.appendChild(card);
  });
}
function fillCategories(components) {
  const sel = document.getElementById("components-category");
  const current = sel.value;
  const cats = Array.from(new Set(components.map((c) => c.category))).sort();
  sel.innerHTML = '<option value="">Todas las categorías</option>' + cats.map((c) => `<option value="${c}">${c}</option>`).join("");
  sel.value = current;
}
async function insertComponent(componentId) { const r = await Bridge.call("insert_component", { componentId }); reportComponentResult(r, "Hacé click en el modelo para soltar el componente"); }
async function replaceSelectedProxy() {
  if (!state.selectedComponent) return toast("Seleccioná un componente primero.", "err");
  const r = await Bridge.call("replace_selected_proxy", { componentId: state.selectedComponent });
  reportComponentResult(r, "Proxy reemplazado");
}
function reportComponentResult(res, okMsg) {
  if (!res.ok) return toast(res.error || "Error", "err");
  if (res.comparison) { const c = res.comparison; toast(`${okMsg}. Δ ${c.absM} m (${c.percent}%). ${c.withinTolerance ? "OK" : "¡Fuera de tolerancia!"}`, c.withinTolerance ? "ok" : "err"); }
  else toast(okMsg, "ok");
}
async function deleteComponent(componentId) {
  const res = await Bridge.call("delete_component", { componentId });
  if (!res.ok) return toast(res.error || "Error", "err");
  state.components = res.components || [];
  renderComponents();
  toast("Componente borrado.", "ok");
}
async function deleteLocalComponent(componentId) {
  const res = await Bridge.call("delete_local_component", { componentId });
  if (!res.ok) return toast(res.error || "Error", "err");
  state.components = res.components || [];
  renderComponents();
  toast("Componente borrado.", "ok");
}
// Add-selection destination chooser
function openAddDest() {
  document.getElementById("add-as-assembly").checked = false;
  document.getElementById("add-dest-modal").classList.remove("hidden");
}
function closeAddDest() { document.getElementById("add-dest-modal").classList.add("hidden"); }
async function addSelection(destination) {
  const asAssembly = document.getElementById("add-as-assembly").checked;
  closeAddDest();
  toast(asAssembly ? "Guardando conjunto…" : "Agregando selección…");
  const action = asAssembly ? "add_selection_as_assembly" : "add_selection_to_library";
  const res = await Bridge.call(action, { destination });
  if (!res.ok) return toast(res.error || "Error", "err");
  if (res.cancelled) return;
  state.components = res.components || [];
  renderComponents();
  const what = asAssembly ? "Conjunto guardado" : "Componente agregado";
  toast(what + (res.addedTo === "cloud" ? "; subido a la nube." : " (local)."), "ok");
}

// --- settings ---------------------------------------------------------------
async function loadSettings() {
  const res = await Bridge.call("get_settings");
  if (!res.ok) return toast(res.error || "Error", "err");
  const s = res.settings;
  setVal("set-input-folder", s.input_folder || "");
  setVal("set-components-folder", s.components_folder || "");
  setVal("set-display-units", s.display_units);
  setVal("set-tolerance", s.dimension_tolerance_m);
  document.getElementById("set-polling").checked = !!s.polling_enabled;
  setVal("set-polling-interval", s.polling_interval_s);
  setVal("set-server-url", s.server_url || "");
}
async function saveSettings(e) {
  e.preventDefault();
  const params = {
    display_units: getVal("set-display-units"),
    dimension_tolerance_m: parseFloat(getVal("set-tolerance")),
    components_folder: getVal("set-components-folder"),
    polling_enabled: document.getElementById("set-polling").checked,
    polling_interval_s: parseInt(getVal("set-polling-interval"), 10),
    server_url: getVal("set-server-url")
  };
  const res = await Bridge.call("update_settings", params);
  toast(res.ok ? "Guardado." : res.error || "Error", res.ok ? "ok" : "err");
}

// --- helpers ----------------------------------------------------------------
function button(label, cls, onClick) { const b = document.createElement("button"); b.textContent = label; b.className = "btn " + (cls || ""); b.addEventListener("click", onClick); return b; }
function setVal(id, v) { const el = document.getElementById(id); if (el) el.value = v; }
function getVal(id) { const el = document.getElementById(id); return el ? el.value : ""; }
function escapeHtml(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c])); }
function formatDate(iso) { if (!iso) return ""; const d = new Date(iso); return isNaN(d) ? iso : d.toLocaleString(); }
function debounce(fn, ms) { let t; return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); }; }
function wireSegment(id, apply) {
  document.getElementById(id).querySelectorAll(".seg").forEach((b) => b.addEventListener("click", () => {
    document.getElementById(id).querySelectorAll(".seg").forEach((x) => x.classList.toggle("active", x === b));
    apply(b.dataset.filter);
  }));
}

// --- wiring -----------------------------------------------------------------
injectIcons();
document.querySelectorAll(".nav-item").forEach((t) => t.addEventListener("click", () => showView(t.dataset.view)));
document.getElementById("btn-logout").addEventListener("click", doLogout);
document.getElementById("login-form").addEventListener("submit", doLogin);
document.getElementById("btn-google").addEventListener("click", () => doSsoLogin("google", "Google"));
document.getElementById("btn-apple").addEventListener("click", () => doSsoLogin("apple", "Apple"));
document.getElementById("btn-offline").addEventListener("click", () => { state.offline = true; renderShell(); showView("scans"); });

// "No server configured" card: settings is reachable without being signed in, and
// the local folder is the path that works with no backend at all.
document.getElementById("btn-no-server-settings").addEventListener("click", () => {
  state.offline = true; renderShell(); showView("settings");
});
document.getElementById("btn-no-server-local").addEventListener("click", () => {
  state.offline = true; renderShell(); showView("scans");
});
document.getElementById("btn-scans-refresh").addEventListener("click", loadScans);
document.getElementById("btn-change-folder").addEventListener("click", changeFolder);
// () => createFolder(), no createFolder directo: addEventListener pasaría el
// Event como primer argumento, que createFolder ahora interpreta como
// parentId (CP-0003).
document.getElementById("btn-new-folder").addEventListener("click", () => createFolder());
document.getElementById("move-folder-cancel").addEventListener("click", closeMoveModal);
document.getElementById("move-folder-modal").addEventListener("click", (e) => { if (e.target.id === "move-folder-modal") closeMoveModal(); });
document.getElementById("btn-select-mode").addEventListener("click", toggleSelectMode);
document.getElementById("btn-move-selected").addEventListener("click", openMoveModalForSelection);
document.getElementById("btn-replace-proxy").addEventListener("click", replaceSelectedProxy);
document.getElementById("btn-add-selection").addEventListener("click", openAddDest);
document.getElementById("btn-sync-components").addEventListener("click", syncComponents);
document.getElementById("components-search").addEventListener("input", debounce(loadComponents, 200));
document.getElementById("components-category").addEventListener("change", loadComponents);
document.getElementById("settings-form").addEventListener("submit", saveSettings);
wireSegment("scans-filter", (f) => { state.scansFilter = f; renderScans(); });
wireSegment("components-filter", (f) => { state.componentsFilter = f; renderComponents(); });
document.querySelectorAll("#add-dest-modal [data-dest]").forEach((b) => b.addEventListener("click", () => {
  const d = b.dataset.dest;
  if (d === "cancel") return closeAddDest();
  addSelection(d);
}));
document.getElementById("add-dest-modal").addEventListener("click", (e) => { if (e.target.id === "add-dest-modal") closeAddDest(); });
document.getElementById("confirm-ok").addEventListener("click", () => closeConfirmModal(true));
document.getElementById("confirm-cancel").addEventListener("click", () => closeConfirmModal(false));
document.getElementById("confirm-modal").addEventListener("click", (e) => { if (e.target.id === "confirm-modal") closeConfirmModal(false); });
// Enter/Escape worked on the native window.confirm/prompt this modal
// replaces; keep that muscle memory working here too.
document.getElementById("confirm-modal").addEventListener("keydown", (e) => {
  if (e.key === "Enter") { e.preventDefault(); closeConfirmModal(true); }
  else if (e.key === "Escape") { e.preventDefault(); closeConfirmModal(false); }
});

// boot
showView("login");
(async () => { await refreshAuth(); route(); })();
Bridge.call("ready").catch(() => {});
