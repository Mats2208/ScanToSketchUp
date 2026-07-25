// Realiza el contrato /v1 de shared/docs/CLOUD_API.md con Supabase detrás.
// Auth por proxy a GoTrue; scans via RLS del usuario; upload/download por Storage.
// verify_jwt=false: la auth se valida en el cuerpo (login/refresh son públicos).
//
// Desplegada al proyecto con el MCP (deploy_edge_function, name="api"). La URL
// resultante es https://<ref>.supabase.co/functions/v1/api, que es la Base URL
// del contrato; los paths /v1/... cuelgan de ahí.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
// Service-role: sólo para operaciones admin (borrar el usuario de GoTrue en
// DELETE /v1/account). Inyectada por Supabase en la función; NUNCA se expone al
// cliente ni se usa para leer/escribir datos de usuario (eso va por RLS).
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

function json(body: unknown, status = 200, extra: Record<string, string> = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", ...extra },
  });
}
function err(status: number, code: string, message: string) {
  return json({ error: { code, message } }, status);
}
function bearer(req: Request): string | null {
  const h = req.headers.get("Authorization") || "";
  const m = h.match(/^Bearer\s+(.+)$/i);
  return m ? m[1].trim() : null;
}
function userClient(token: string) {
  return createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
}
function adminClient() {
  return createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}
async function sha256Hex(buf: ArrayBuffer): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", buf);
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
function toSession(g: any) {
  const expiresAt = g.expires_at
    ? new Date(g.expires_at * 1000).toISOString()
    : new Date(Date.now() + (g.expires_in ?? 3600) * 1000).toISOString();
  return {
    accessToken: g.access_token,
    refreshToken: g.refresh_token,
    tokenType: "Bearer",
    expiresAt,
    user: { id: g.user?.id, email: g.user?.email },
  };
}
function toScan(r: any) {
  return {
    id: r.id,
    projectName: r.project_name,
    createdAt: r.created_at,
    updatedAt: r.updated_at,
    sizeBytes: Number(r.size_bytes ?? 0),
    sha256: r.sha256,
    status: r.status,
    ownerId: r.owner_id,
    storagePath: r.storage_path,
    formatVersion: r.format_version,
    folderId: r.folder_id ?? null,
  };
}
function toFolder(r: any, scanCount = 0) {
  return {
    id: r.id,
    name: r.name,
    ownerId: r.owner_id,
    createdAt: r.created_at,
    updatedAt: r.updated_at,
    position: Number(r.position),
    parentId: r.parent_id ?? null,
    scanCount,
  };
}
function isFinitePosition(v: unknown): v is number {
  return typeof v === "number" && Number.isFinite(v);
}
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function isUuid(v: unknown): v is string {
  return typeof v === "string" && UUID_RE.test(v);
}
function toComponent(r: any) {
  return {
    id: r.id,
    name: r.name,
    category: r.category,
    mountType: r.mount_type,
    kind: r.kind ?? "component",
    widthM: r.width_m,
    depthM: r.depth_m,
    heightM: r.height_m,
    originConvention: r.origin_convention,
    primitive: r.primitive ?? null,
    clearance: r.clearance ?? {},
    connections: r.connections ?? [],
    thumb: r.thumb ?? null,
    hasSkp: !!r.skp_path,
    sha256: r.skp_sha256 ?? null,
    sizeBytes: Number(r.size_bytes ?? 0),
    ownerId: r.owner_id,
    createdAt: r.created_at,
    updatedAt: r.updated_at,
    formatVersion: r.format_version,
  };
}
async function gotrue(pathAndQuery: string, body: unknown) {
  return await fetch(`${SUPABASE_URL}/auth/v1/${pathAndQuery}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: ANON_KEY },
    body: JSON.stringify(body),
  });
}
// Inicio del flujo OAuth loopback (para escritorio: Google y Apple-web comparten
// el mismo mecanismo — authorize de Supabase + code_challenge + redirect_to del
// loopback con el state embebido). `provider` es lo único que cambia.
function oauthStart(url: URL, provider: string) {
  const redirectUri = url.searchParams.get("redirect_uri");
  const codeChallenge = url.searchParams.get("code_challenge");
  const state = url.searchParams.get("state") ?? "";
  if (!redirectUri || !codeChallenge) return err(400, "bad_request", "faltan redirect_uri o code_challenge");
  const sep = redirectUri.includes("?") ? "&" : "?";
  const redirectTo = `${redirectUri}${sep}state=${encodeURIComponent(state)}`;
  const authorize = new URL(`${SUPABASE_URL}/auth/v1/authorize`);
  authorize.searchParams.set("provider", provider);
  authorize.searchParams.set("redirect_to", redirectTo);
  authorize.searchParams.set("code_challenge", codeChallenge);
  authorize.searchParams.set("code_challenge_method", "s256");
  return json({ authorizationUrl: authorize.toString() });
}
// Intercambio PKCE code->sesión. Provider-agnóstico (el grant_type=pkce de GoTrue
// resuelve el provider por el code), así que Google y Apple-web lo comparten.
async function pkceExchange(body: any) {
  const { code, codeVerifier } = body ?? {};
  if (!code || !codeVerifier) return err(400, "bad_request", "faltan code o codeVerifier");
  const res = await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=pkce`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: ANON_KEY },
    body: JSON.stringify({ auth_code: code, code_verifier: codeVerifier }),
  });
  if (!res.ok) return err(400, "bad_request", "intercambio PKCE falló");
  return json(toSession(await res.json()));
}

Deno.serve(async (req: Request) => {
  const url = new URL(req.url);
  const idx = url.pathname.indexOf("/api");
  const path = idx >= 0 ? url.pathname.slice(idx + 4) : url.pathname;
  const method = req.method;

  try {
    if (path === "/healthz" && method === "GET") {
      return json({ ok: true, apiVersion: "v1" });
    }
    if (path === "/v1/auth/login" && method === "POST") {
      const { email, password } = await req.json();
      const res = await gotrue("token?grant_type=password", { email, password });
      if (!res.ok) return err(401, "invalid_credentials", "email o contraseña inválidos");
      return json(toSession(await res.json()));
    }
    if (path === "/v1/auth/refresh" && method === "POST") {
      const { refreshToken } = await req.json();
      const res = await gotrue("token?grant_type=refresh_token", { refresh_token: refreshToken });
      if (!res.ok) return err(401, "token_expired", "refresh token inválido o vencido");
      return json(toSession(await res.json()));
    }
    // SSO loopback (escritorio) — Google y Apple-web comparten mecanismo (ver
    // oauthStart/pkceExchange). start: URL de authorize de Supabase con el
    // code_challenge + redirect_to del loopback. token: canjea el code por sesión.
    if (path === "/v1/auth/google/start" && method === "GET") return oauthStart(url, "google");
    if (path === "/v1/auth/google/token" && method === "POST") return await pkceExchange(await req.json());
    // Apple-web (Services ID) para la extensión de escritorio: mismo flujo loopback
    // que Google. Distinto del /v1/auth/apple native (token-based) de abajo, que usa
    // iOS. Necesita el "Secret Key (for OAuth)" cargado en el provider Apple.
    if (path === "/v1/auth/apple/start" && method === "GET") return oauthStart(url, "apple");
    if (path === "/v1/auth/apple/token" && method === "POST") return await pkceExchange(await req.json());
    // Sign in with Apple (App Store 4.8). Token-based: iOS obtiene el identityToken
    // (JWT firmado por Apple) del ASAuthorization y lo canjea acá por sesión, vía
    // el id_token grant de GoTrue (provider apple). GoTrue valida la firma de Apple
    // y, si viene nonce, que su SHA256 coincida con el claim del token.
    if (path === "/v1/auth/apple" && method === "POST") {
      const { identityToken, nonce } = await req.json();
      if (!identityToken) return err(400, "bad_request", "falta identityToken");
      const res = await gotrue("token?grant_type=id_token", {
        provider: "apple",
        id_token: identityToken,
        ...(nonce ? { nonce } : {}),
      });
      if (!res.ok) {
        // 400 de GoTrue = token/nonce malformados; el resto = Apple rechazó.
        if (res.status === 400) return err(400, "bad_request", "identityToken o nonce inválidos");
        return err(401, "invalid_credentials", "Apple rechazó el token");
      }
      return json(toSession(await res.json()));
    }

    const token = bearer(req);
    if (!token) return err(401, "unauthorized", "Bearer ausente o inválido");
    const supa = userClient(token);
    const { data: userData, error: userErr } = await supa.auth.getUser();
    if (userErr || !userData?.user) return err(401, "unauthorized", "sesión inválida");
    const user = userData.user;

    if (path === "/v1/auth/logout" && method === "POST") {
      await supa.auth.signOut();
      return new Response(null, { status: 204 });
    }
    // Borrado de cuenta in-app (App Store 5.1.1(v)): el dueño del token se borra
    // a sí mismo, todo o nada. Orden: (1) reunir rutas de Storage ANTES de borrar
    // filas —después no se pueden listar—, (2) limpiar Storage, (3) borrar filas
    // del dueño (RLS), (4) borrar el usuario de GoTrue con service-role (el FK
    // owner_id -> auth.users es ON DELETE CASCADE, así no quedan filas huérfanas).
    if (path === "/v1/account" && method === "DELETE") {
      const { data: scanRows } = await supa.from("scans").select("storage_path");
      const scanPaths = (scanRows ?? []).map((r: any) => r.storage_path).filter(Boolean);
      const { data: compRows } = await supa.from("components").select("skp_path");
      const skpPaths = (compRows ?? []).map((r: any) => r.skp_path).filter(Boolean);
      if (scanPaths.length) await supa.storage.from("scans").remove(scanPaths);
      if (skpPaths.length) await supa.storage.from("components").remove(skpPaths);
      await supa.from("scans").delete().eq("owner_id", user.id);
      await supa.from("components").delete().eq("owner_id", user.id);
      await supa.from("folders").delete().eq("owner_id", user.id);
      const { error: delErr } = await adminClient().auth.admin.deleteUser(user.id);
      if (delErr) return err(500, "internal", delErr.message);
      return new Response(null, { status: 204 });
    }
    if (path === "/v1/scans" && method === "GET") {
      const { data, error } = await supa.from("scans").select("*").order("created_at", { ascending: false });
      if (error) return err(500, "internal", error.message);
      return json({ scans: (data ?? []).map(toScan) });
    }
    if (path === "/v1/scans" && method === "PATCH") {
      const body = await req.json();
      const hasIds = Object.prototype.hasOwnProperty.call(body, "scanIds");
      const hasFolder = Object.prototype.hasOwnProperty.call(body, "folderId");
      if (!hasIds || !Array.isArray(body.scanIds) || body.scanIds.length === 0) {
        return err(400, "bad_request", "falta scanIds (array no vacío)");
      }
      if (!hasFolder) return err(400, "bad_request", "falta folderId (usar null para desasignar)");

      const scanIds = [...new Set(body.scanIds as string[])];
      if (body.folderId !== null) {
        const { data: folder } = await supa.from("folders").select("id").eq("id", body.folderId).maybeSingle();
        if (!folder) return err(404, "not_found", "carpeta no encontrada");
      }

      // Todo-o-nada: pre-validar (SELECT scoped por RLS) antes de tocar nada.
      const { data: owned, error: ownedErr } = await supa.from("scans").select("id").in("id", scanIds);
      if (ownedErr) return err(500, "internal", ownedErr.message);
      if ((owned ?? []).length !== scanIds.length) {
        return err(404, "not_found", "uno o más escaneos no existen o no son del dueño");
      }

      const { data: rows, error } = await supa
        .from("scans").update({ folder_id: body.folderId }).in("id", scanIds).select("id");
      if (error) return err(500, "internal", error.message);
      return json({ updated: (rows ?? []).length });
    }
    const dl = path.match(/^\/v1\/scans\/([^/]+)\/download$/);
    if (dl && method === "GET") {
      const { data: row } = await supa.from("scans").select("*").eq("id", dl[1]).maybeSingle();
      if (!row) return err(404, "not_found", "escaneo no encontrado");
      const { data: blob, error } = await supa.storage.from("scans").download(row.storage_path);
      if (error || !blob) return err(404, "not_found", "archivo ausente en storage");
      return new Response(blob, {
        status: 200,
        headers: { "Content-Type": "application/zip", "X-Content-SHA256": row.sha256 ?? "" },
      });
    }
    const one = path.match(/^\/v1\/scans\/([^/]+)$/);
    if (one && method === "GET") {
      const { data: row } = await supa.from("scans").select("*").eq("id", one[1]).maybeSingle();
      if (!row) return err(404, "not_found", "escaneo no encontrado");
      return json({ scan: toScan(row) });
    }
    if (one && method === "DELETE") {
      const { data: row } = await supa.from("scans").select("storage_path").eq("id", one[1]).maybeSingle();
      if (!row) return err(404, "not_found", "escaneo no encontrado");
      await supa.storage.from("scans").remove([row.storage_path]);
      const { error } = await supa.from("scans").delete().eq("id", one[1]);
      if (error) return err(500, "internal", error.message);
      return new Response(null, { status: 204 });
    }
    if (one && method === "PATCH") {
      const body = await req.json();
      // Presencia de clave, no verdad del valor: {folderId: null} (desasignar)
      // y {} (no tocar folder) deben distinguirse — folderId null es legítimo.
      const hasName = Object.prototype.hasOwnProperty.call(body, "projectName");
      const hasFolder = Object.prototype.hasOwnProperty.call(body, "folderId");
      if (!hasName && !hasFolder) return err(400, "bad_request", "falta projectName o folderId");
      if (hasName && !body.projectName) return err(400, "bad_request", "projectName vacío");

      const update: Record<string, unknown> = {};
      if (hasName) update.project_name = body.projectName;
      if (hasFolder) {
        if (body.folderId !== null) {
          // SELECT scoped por el JWT del usuario: una carpeta ajena no aparece
          // (RLS), dando 404 sin lógica de ownership manual — mismo patrón que
          // el resto de este archivo.
          const { data: folder } = await supa.from("folders").select("id").eq("id", body.folderId).maybeSingle();
          if (!folder) return err(404, "not_found", "carpeta no encontrada");
        }
        update.folder_id = body.folderId;
      }

      const { data: row, error } = await supa.from("scans")
        .update(update).eq("id", one[1]).select().maybeSingle();
      if (error) return err(500, "internal", error.message);
      if (!row) return err(404, "not_found", "escaneo no encontrado");
      return json({ scan: toScan(row) });
    }
    if (path === "/v1/upload" && method === "POST") {
      const buf = await req.arrayBuffer();
      const bytes = new Uint8Array(buf);
      const declared = (req.headers.get("X-Content-SHA256") || "").toLowerCase();
      const actual = await sha256Hex(buf);
      if (declared && declared !== actual) return err(422, "checksum_mismatch", "el SHA-256 no coincide");
      const scanId = req.headers.get("X-Scan-Id");
      if (!scanId) return err(400, "bad_request", "falta X-Scan-Id");
      const storagePath = `${user.id}/${scanId}.scanpkg`;
      const up = await supa.storage.from("scans").upload(storagePath, bytes, {
        contentType: "application/zip", upsert: true,
      });
      if (up.error) return err(500, "internal", up.error.message);
      const now = new Date().toISOString();
      const record = {
        id: scanId,
        owner_id: user.id,
        project_name: req.headers.get("X-Project-Name") || scanId,
        size_bytes: bytes.byteLength,
        sha256: actual,
        status: req.headers.get("X-Status") || "complete",
        storage_path: storagePath,
        format_version: req.headers.get("X-Format-Version") || "0.1.0",
        created_at: req.headers.get("X-Created-At") || now,
      };
      const { data: row, error } = await supa.from("scans").upsert(record).select().maybeSingle();
      if (error) return err(500, "internal", error.message);
      return json({ scan: toScan(row) }, 201);
    }

    // --- carpetas (agrupación opcional de escaneos, por dueño) ---------------
    // POST /v1/upload NO acepta folderId — asignar carpeta al subir es upload
    // normal + PATCH /v1/scans/:id {folderId} inmediato del lado cliente.
    if (path === "/v1/folders" && method === "GET") {
      const { data, error } = await supa.from("folders").select("*").order("position", { ascending: true });
      if (error) return err(500, "internal", error.message);
      const folders = data ?? [];
      const { data: scanRows, error: scanErr } = await supa
        .from("scans").select("folder_id").not("folder_id", "is", null);
      if (scanErr) return err(500, "internal", scanErr.message);
      const counts = new Map<string, number>();
      for (const s of scanRows ?? []) counts.set(s.folder_id, (counts.get(s.folder_id) ?? 0) + 1);
      return json({ folders: folders.map((f) => toFolder(f, counts.get(f.id) ?? 0)) });
    }
    if (path === "/v1/folders" && method === "POST") {
      const body = await req.json();
      const { name } = body;
      if (!name) return err(400, "bad_request", "falta name");

      const hasPosition = Object.prototype.hasOwnProperty.call(body, "position");
      if (hasPosition && !isFinitePosition(body.position)) {
        return err(400, "bad_request", "position debe ser numérico finito");
      }
      let position = hasPosition ? body.position : null;
      if (position === null) {
        const { data: maxRow, error: maxErr } = await supa
          .from("folders").select("position").order("position", { ascending: false }).limit(1).maybeSingle();
        if (maxErr) return err(500, "internal", maxErr.message);
        position = maxRow ? Number(maxRow.position) + 1 : 1;
      }

      const hasParent = Object.prototype.hasOwnProperty.call(body, "parentId");
      let parentId: string | null = null;
      if (hasParent && body.parentId !== null) {
        if (!isUuid(body.parentId)) return err(400, "bad_request", "parentId inválido");
        const { data: parent } = await supa.from("folders").select("id").eq("id", body.parentId).maybeSingle();
        if (!parent) return err(404, "not_found", "carpeta padre no encontrada");
        parentId = body.parentId;
      }

      const { data: row, error } = await supa.from("folders")
        .insert({ owner_id: user.id, name, position, parent_id: parentId }).select().maybeSingle();
      if (error) return err(500, "internal", error.message);
      return json({ folder: toFolder(row, 0) }, 201);
    }
    const fone = path.match(/^\/v1\/folders\/([^/]+)$/);
    if (fone && method === "PATCH") {
      const body = await req.json();
      const hasName = Object.prototype.hasOwnProperty.call(body, "name");
      const hasPosition = Object.prototype.hasOwnProperty.call(body, "position");
      const hasParent = Object.prototype.hasOwnProperty.call(body, "parentId");
      if (!hasName && !hasPosition && !hasParent) return err(400, "bad_request", "falta name, position o parentId");
      if (hasName && !body.name) return err(400, "bad_request", "name vacío");
      if (hasPosition && !isFinitePosition(body.position)) {
        return err(400, "bad_request", "position debe ser numérico finito");
      }

      const update: Record<string, unknown> = {};
      if (hasName) update.name = body.name;
      if (hasPosition) update.position = body.position;

      if (hasParent) {
        if (body.parentId !== null) {
          if (!isUuid(body.parentId)) return err(400, "bad_request", "parentId inválido");
          // SELECT scoped por RLS: carpeta padre ajena/inexistente -> 404.
          const { data: parent } = await supa.from("folders").select("id").eq("id", body.parentId).maybeSingle();
          if (!parent) return err(404, "not_found", "carpeta padre no encontrada");
          if (body.parentId === fone[1]) return err(400, "bad_request", "parentId genera un ciclo");
          // Recorre parent_id hacia arriba desde el candidato hasta null o
          // hasta topar con la propia carpeta -> ciclo. En memoria
          // (RLS-scoped), no hace falta CTE recursiva a esta escala.
          const { data: all, error: allErr } = await supa.from("folders").select("id,parent_id");
          if (allErr) return err(500, "internal", allErr.message);
          const byId = new Map((all ?? []).map((f: any) => [f.id, f.parent_id as string | null]));
          let cursor: string | null = byId.get(body.parentId) ?? null;
          while (cursor) {
            if (cursor === fone[1]) return err(400, "bad_request", "parentId genera un ciclo");
            cursor = byId.get(cursor) ?? null;
          }
        }
        update.parent_id = body.parentId;
      }

      const { data: row, error } = await supa.from("folders")
        .update(update).eq("id", fone[1]).select().maybeSingle();
      if (error) return err(500, "internal", error.message);
      if (!row) return err(404, "not_found", "carpeta no encontrada");
      const { count } = await supa.from("scans").select("*", { count: "exact", head: true }).eq("folder_id", row.id);
      return json({ folder: toFolder(row, count ?? 0) });
    }
    if (fone && method === "DELETE") {
      const { data: row } = await supa.from("folders").select("id").eq("id", fone[1]).maybeSingle();
      if (!row) return err(404, "not_found", "carpeta no encontrada");
      const { error } = await supa.from("folders").delete().eq("id", fone[1]);
      if (error) return err(500, "internal", error.message);
      return new Response(null, { status: 204 });
    }

    // --- componentes (biblioteca por usuario, SketchUp-side) -----------------
    if (path === "/v1/components" && method === "GET") {
      const { data, error } = await supa.from("components").select("*").order("name");
      if (error) return err(500, "internal", error.message);
      return json({ components: (data ?? []).map(toComponent) });
    }
    if (path === "/v1/components" && method === "POST") {
      const m = await req.json();
      if (!m.id) return err(400, "bad_request", "falta id (componentId)");
      const record = {
        id: m.id,
        owner_id: user.id,
        name: m.name ?? m.id,
        category: m.category ?? "equipos",
        mount_type: m.mountType ?? "free",
        kind: m.kind === "assembly" ? "assembly" : "component",
        width_m: m.widthM ?? 0,
        depth_m: m.depthM ?? 0,
        height_m: m.heightM ?? 0,
        origin_convention: m.originConvention ?? "center",
        primitive: m.primitive ?? null,
        clearance: m.clearance ?? {},
        connections: m.connections ?? [],
        thumb: m.thumb ?? null,
        format_version: m.formatVersion ?? "1.0.0",
      };
      const { data: row, error } = await supa.from("components").upsert(record).select().maybeSingle();
      if (error) return err(500, "internal", error.message);
      return json({ component: toComponent(row) }, 201);
    }
    const cskp = path.match(/^\/v1\/components\/([^/]+)\/skp$/);
    if (cskp && method === "PUT") {
      const id = decodeURIComponent(cskp[1]);
      const buf = await req.arrayBuffer();
      const bytes = new Uint8Array(buf);
      const declared = (req.headers.get("X-Content-SHA256") || "").toLowerCase();
      const actual = await sha256Hex(buf);
      if (declared && declared !== actual) return err(422, "checksum_mismatch", "el SHA-256 no coincide");
      const storagePath = `${user.id}/${id}.skp`;
      const up = await supa.storage.from("components").upload(storagePath, bytes, {
        contentType: "application/octet-stream", upsert: true,
      });
      if (up.error) return err(500, "internal", up.error.message);
      const { data: row, error } = await supa.from("components")
        .update({ skp_path: storagePath, skp_sha256: actual, size_bytes: bytes.byteLength })
        .eq("id", id).select().maybeSingle();
      if (error) return err(500, "internal", error.message);
      if (!row) return err(404, "not_found", "componente no encontrado");
      return json({ component: toComponent(row) });
    }
    if (cskp && method === "GET") {
      const id = decodeURIComponent(cskp[1]);
      const { data: row } = await supa.from("components").select("skp_path,skp_sha256").eq("id", id).maybeSingle();
      if (!row?.skp_path) return err(404, "not_found", "componente sin .skp");
      const { data: blob, error } = await supa.storage.from("components").download(row.skp_path);
      if (error || !blob) return err(404, "not_found", "archivo ausente en storage");
      return new Response(blob, {
        status: 200,
        headers: { "Content-Type": "application/octet-stream", "X-Content-SHA256": row.skp_sha256 ?? "" },
      });
    }
    const cone = path.match(/^\/v1\/components\/([^/]+)$/);
    if (cone && method === "DELETE") {
      const id = decodeURIComponent(cone[1]);
      const { data: row } = await supa.from("components").select("skp_path").eq("id", id).maybeSingle();
      if (!row) return err(404, "not_found", "componente no encontrado");
      if (row.skp_path) await supa.storage.from("components").remove([row.skp_path]);
      const { error } = await supa.from("components").delete().eq("id", id);
      if (error) return err(500, "internal", error.message);
      return new Response(null, { status: 204 });
    }

    return err(404, "not_found", `ruta desconocida: ${method} ${path}`);
  } catch (e) {
    // Log the real error server-side (visible via get_logs), but never echo
    // internals (parser messages, stack details) back to the client.
    console.error("unhandled error:", e);
    if (e instanceof SyntaxError) {
      return err(400, "bad_request", "cuerpo JSON inválido");
    }
    return err(500, "internal", "error interno");
  }
});
