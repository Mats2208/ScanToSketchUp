# frozen_string_literal: true

# Mock del backend /v1 de ScanToSketchUp — dependency-free (solo stdlib).
#
# Implementa el contrato de shared/docs/CLOUD_API.md sobre WEBrick para que el
# cliente de SketchUp (Windows) y el uploader de iOS puedan integrar el flujo
# completo (login -> upload/list -> download -> verify -> import) ANTES de que
# exista la cuenta de Supabase. Cambiar de este mock a producción es solo
# cambiar la Base URL del cliente; el contrato no cambia.
#
# Uso:
#   ruby backend/mock/server.rb --port 8787 --data backend/mock/data --seed
#
# --seed precarga el fixture shared/examples/sample-wall-corner.scanpkg como un
# escaneo del usuario demo, para poder listar/descargar sin iOS.
#
# Usuarios sembrados por defecto:  demo@scan.local / demo1234
#
# webrick es una bundled gem (no default) en Ruby >= 3.0; viene dentro del Ruby
# de SketchUp, pero un Ruby de sistema puede requerir `gem install webrick`.

require "webrick"
require "json"
require "digest"
require "base64"
require "securerandom"
require "fileutils"
require "optparse"
require "time"

module ScanCloudMock
  ACCESS_TTL_S = 3600
  API_VERSION = "v1"

  # In-memory store + on-disk package storage. Not thread-safe beyond WEBrick's
  # per-request model; fine for a single-developer mock.
  class Store
    attr_reader :data_dir

    def initialize(data_dir)
      @data_dir = data_dir
      FileUtils.mkdir_p(@data_dir)
      # email => { "id", "email", "password" }
      @users = {}
      # access token => { "user_id", "expires_at" (Time) }
      @access = {}
      # refresh token => user_id
      @refresh = {}
      # scanId => scan hash (metadata contract, see CLOUD_API.md §4)
      @scans = load_index
      # "<owner>/<componentId>" => component hash (see CLOUD_API.md §7)
      @components = load_components
      # folderId => folder hash (see CLOUD_API.md §8)
      @folders = load_folders
      # code => { challenge, state } for the mock Google PKCE flow.
      @pkce = {}
    end

    # --- users / auth -------------------------------------------------------

    def seed_user(email, password)
      @users[email] ||= { "id" => deterministic_uuid(email), "email" => email, "password" => password }
    end

    def authenticate(email, password)
      user = @users[email]
      return nil unless user && user["password"] == password

      user
    end

    def issue_session(user)
      access = SecureRandom.urlsafe_base64(32)
      refresh = SecureRandom.urlsafe_base64(32)
      expires = Time.now.utc + ACCESS_TTL_S
      @access[access] = { "user_id" => user["id"], "expires_at" => expires }
      @refresh[refresh] = user["id"]
      {
        "accessToken" => access,
        "refreshToken" => refresh,
        "tokenType" => "Bearer",
        "expiresAt" => expires.iso8601,
        "user" => { "id" => user["id"], "email" => user["email"] }
      }
    end

    def user_by_id(id)
      @users.values.find { |u| u["id"] == id }
    end

    def refresh_session(refresh_token)
      user_id = @refresh[refresh_token]
      return nil unless user_id

      user = user_by_id(user_id)
      return nil unless user

      # Rotate: invalidate the old refresh token.
      @refresh.delete(refresh_token)
      issue_session(user)
    end

    def revoke(access_token)
      entry = @access.delete(access_token)
      return unless entry

      @refresh.delete_if { |_, uid| uid == entry["user_id"] }
    end

    # Sign in with Apple (stand-in del id_token grant de GoTrue): crea/vincula un
    # usuario Apple determinista por el identityToken y emite sesión. El email es
    # un relay privado tipo @privaterelay.appleid.com, como el real de Apple.
    def apple_session(identity_token)
      email = "#{Digest::SHA256.hexdigest(identity_token)[0, 12]}@privaterelay.appleid.com"
      user = (@users[email] ||= { "id" => deterministic_uuid(email), "email" => email, "password" => nil })
      issue_session(user)
    end

    # Borrado de cuenta: purga scans (archivos+filas), componentes (archivos+filas)
    # y carpetas del dueño, y elimina el usuario + sus tokens. Espeja el efecto
    # todo-o-nada del edge function (cascade del FK + limpieza de Storage).
    def delete_account(user_id)
      scans_for(user_id).each { |s| delete_scan(s["id"], user_id) }
      components_for(user_id).each { |c| delete_component(user_id, c["id"]) }
      folders_for(user_id).each { |f| delete_folder(f["id"], user_id) }
      @access.delete_if { |_, e| e["user_id"] == user_id }
      @refresh.delete_if { |_, uid| uid == user_id }
      @users.delete_if { |_, u| u["id"] == user_id }
      true
    end

    # --- components (biblioteca por usuario) --------------------------------

    def components_for(user_id)
      @components.values.select { |c| c["ownerId"] == user_id }.sort_by { |c| c["name"].to_s }
    end

    def component(id, user_id)
      @components["#{user_id}/#{id}"]
    end

    def upsert_component(user_id, meta)
      key = "#{user_id}/#{meta['id']}"
      now = Time.now.utc.iso8601
      existing = @components[key] || {}
      c = existing.merge(
        "id" => meta["id"], "ownerId" => user_id,
        "name" => meta["name"] || meta["id"],
        "category" => meta["category"] || "equipos",
        "mountType" => meta["mountType"] || "free",
        # Mismo molde que index.ts: "assembly" -> "assembly", cualquier otra
        # cosa (incluido ausente) -> "component". Nunca null.
        "kind" => meta["kind"] == "assembly" ? "assembly" : "component",
        "widthM" => meta["widthM"], "depthM" => meta["depthM"], "heightM" => meta["heightM"],
        "originConvention" => meta["originConvention"] || "center",
        "primitive" => meta["primitive"],
        "clearance" => meta["clearance"] || {},
        "connections" => meta["connections"] || [],
        "thumb" => meta["thumb"],
        "formatVersion" => meta["formatVersion"] || "1.0.0",
        "createdAt" => existing["createdAt"] || now,
        "updatedAt" => now
      )
      c["hasSkp"] = existing["hasSkp"] || false
      c["sha256"] = existing["sha256"]
      c["sizeBytes"] = existing["sizeBytes"] || 0
      @components[key] = c
      persist_components
      c
    end

    def put_component_skp(user_id, id, bytes)
      c = component(id, user_id)
      return nil unless c

      dir = File.join(@data_dir, user_id, "components")
      FileUtils.mkdir_p(dir)
      File.binwrite(File.join(dir, "#{id}.skp"), bytes)
      c["hasSkp"] = true
      c["sha256"] = Digest::SHA256.hexdigest(bytes)
      c["sizeBytes"] = bytes.bytesize
      persist_components
      c
    end

    def component_skp_path(user_id, id)
      c = component(id, user_id)
      return nil unless c && c["hasSkp"]

      path = File.join(@data_dir, user_id, "components", "#{id}.skp")
      File.file?(path) ? path : nil
    end

    def delete_component(user_id, id)
      key = "#{user_id}/#{id}"
      return false unless @components[key]

      FileUtils.rm_f(File.join(@data_dir, user_id, "components", "#{id}.skp"))
      @components.delete(key)
      persist_components
      true
    end

    # --- mock Google PKCE flow ----------------------------------------------

    # Registers a pending authorization and returns the canned auth code.
    def start_google(challenge, state)
      code = SecureRandom.urlsafe_base64(24)
      @pkce[code] = { "challenge" => challenge, "state" => state }
      code
    end

    # Verifies the PKCE code_verifier and, on success, issues a demo session.
    def exchange_pkce(code, verifier)
      entry = @pkce.delete(code)
      return nil unless entry

      expected = Base64.urlsafe_encode64(Digest::SHA256.digest(verifier.to_s), padding: false)
      return nil unless entry["challenge"] == expected

      demo = @users["demo@scan.local"]
      demo && issue_session(demo)
    end

    # Returns user_id for a valid, unexpired access token, else nil.
    def user_id_for_token(access_token)
      entry = @access[access_token]
      return nil unless entry
      return nil if Time.now.utc > entry["expires_at"]

      entry["user_id"]
    end

    # --- scans --------------------------------------------------------------

    def scans_for(user_id)
      @scans.values.select { |s| s["ownerId"] == user_id }.sort_by { |s| s["createdAt"].to_s }.reverse
    end

    def scan(scan_id, user_id)
      s = @scans[scan_id]
      s && s["ownerId"] == user_id ? s : nil
    end

    def package_path(scan)
      File.join(@data_dir, scan["ownerId"], "#{scan['id']}.scanpkg")
    end

    # Deletes the scan (row + package file + sidecar) if owned by user. Returns
    # true if something was deleted, false if not found / not owned.
    def delete_scan(scan_id, user_id)
      s = scan(scan_id, user_id)
      return false unless s

      pkg = package_path(s)
      FileUtils.rm_f(pkg)
      FileUtils.rm_f("#{pkg}.sha256")
      @scans.delete(scan_id)
      persist_index
      true
    end

    # Applies +updates+ (a hash with only the keys the caller actually wants to
    # change — "projectName"/"folderId") to a scan owned by user. Ownership of
    # a non-null folderId is the CALLER's job (mirrors the real edge function:
    # validate the folder with #folder before calling this). Returns the
    # updated scan or nil if the scan isn't found/owned.
    def update_scan(scan_id, user_id, updates)
      s = scan(scan_id, user_id)
      return nil unless s

      s["projectName"] = updates["projectName"] if updates.key?("projectName")
      s["folderId"] = updates["folderId"] if updates.key?("folderId")
      s["updatedAt"] = Time.now.utc.iso8601
      persist_index
      s
    end

    # Stores raw bytes + sidecar, upserts metadata. Idempotent by scanId
    # (preserves folderId across a re-upload of the same scan).
    def store_package(user_id, meta, bytes)
      sha = Digest::SHA256.hexdigest(bytes)
      dir = File.join(@data_dir, user_id)
      FileUtils.mkdir_p(dir)
      pkg = File.join(dir, "#{meta['id']}.scanpkg")
      File.binwrite(pkg, bytes)
      File.write("#{pkg}.sha256", "#{sha}  #{File.basename(pkg)}\n")
      now = Time.now.utc.iso8601
      existing = @scans[meta["id"]]
      scan = {
        "id" => meta["id"],
        "projectName" => meta["projectName"],
        "createdAt" => meta["createdAt"] || (existing && existing["createdAt"]) || now,
        "updatedAt" => now,
        "sizeBytes" => bytes.bytesize,
        "sha256" => sha,
        "status" => meta["status"] || "complete",
        "ownerId" => user_id,
        "storagePath" => "#{user_id}/#{meta['id']}.scanpkg",
        "formatVersion" => meta["formatVersion"] || "0.1.0",
        "folderId" => existing && existing["folderId"]
      }
      @scans[meta["id"]] = scan
      persist_index
      scan
    end

    # --- folders (agrupación opcional de escaneos) --------------------------

    def folders_for(user_id)
      @folders.values.select { |f| f["ownerId"] == user_id }.sort_by { |f| f["position"].to_f }
    end

    def folder(id, user_id)
      f = @folders[id]
      f && f["ownerId"] == user_id ? f : nil
    end

    def next_position(user_id)
      positions = folders_for(user_id).map { |f| f["position"].to_f }
      positions.empty? ? 1 : positions.max + 1
    end

    def create_folder(user_id, name, position: nil, parent_id: nil)
      id = SecureRandom.uuid
      now = Time.now.utc.iso8601
      f = {
        "id" => id, "ownerId" => user_id, "name" => name,
        "position" => position || next_position(user_id), "parentId" => parent_id,
        "createdAt" => now, "updatedAt" => now
      }
      @folders[id] = f
      persist_folders
      f
    end

    # Applies +updates+ (a hash with only the keys the caller actually wants
    # to change -- "name"/"position"/"parentId") to a folder owned by user.
    # Existence/ownership/cycle-check of a non-null parentId is the CALLER's
    # job (mirrors update_scan's contract for folderId). Returns the updated
    # folder or nil if not found/owned.
    def update_folder(id, user_id, updates)
      f = folder(id, user_id)
      return nil unless f

      f["name"] = updates["name"] if updates.key?("name")
      f["position"] = updates["position"] if updates.key?("position")
      f["parentId"] = updates["parentId"] if updates.key?("parentId")
      f["updatedAt"] = Time.now.utc.iso8601
      persist_folders
      f
    end

    # True if using +candidate_parent_id+ as the parent of +folder_id+ would
    # create a cycle (it IS folder_id, or any of its ancestors is folder_id).
    # Walks parentId upward from the candidate over all of the user's folders
    # in memory -- no need for a recursive SQL CTE at this scale.
    def would_cycle?(folder_id, candidate_parent_id, user_id)
      return true if candidate_parent_id == folder_id

      by_id = folders_for(user_id).each_with_object({}) { |f, h| h[f["id"]] = f["parentId"] }
      cursor = by_id[candidate_parent_id]
      while cursor
        return true if cursor == folder_id

        cursor = by_id[cursor]
      end
      false
    end

    def scan_count(folder_id, user_id)
      @scans.values.count { |s| s["ownerId"] == user_id && s["folderId"] == folder_id }
    end

    # Deletes the folder if owned by user, un-filing (folderId -> nil) any
    # scan that pointed at it — mirrors the real "on delete set null". Any
    # sub-folder whose parentId pointed here is promoted to root (parentId ->
    # nil), same mechanism. Returns true if deleted, false if not found/owned.
    def delete_folder(id, user_id)
      f = folder(id, user_id)
      return false unless f

      @scans.each_value { |s| s["folderId"] = nil if s["folderId"] == id }
      persist_index
      @folders.each_value { |c| c["parentId"] = nil if c["parentId"] == id }
      @folders.delete(id)
      persist_folders
      true
    end

    # Todo-o-nada: if any scan_id isn't owned by user, none are moved.
    # Returns the count of updated scans, or nil when the pre-validation
    # fails (lets the caller decide the 404).
    def move_scans(user_id, scan_ids, folder_id)
      owned = scan_ids.select { |sid| scan(sid, user_id) }
      return nil unless owned.length == scan_ids.length

      now = Time.now.utc.iso8601
      owned.each do |sid|
        @scans[sid]["folderId"] = folder_id
        @scans[sid]["updatedAt"] = now
      end
      persist_index
      owned.length
    end

    # Seeds an existing .scanpkg from disk (fixture) for a user, reading metadata
    # from the sibling unpacked manifest.json when available.
    def seed_package(user_id, scanpkg_path)
      bytes = File.binread(scanpkg_path)
      meta = manifest_for(scanpkg_path)
      store_package(user_id, meta, bytes)
    end

    private

    def manifest_for(scanpkg_path)
      # Unpacked mirror lives next to the .scanpkg (dir with the same basename).
      dir = scanpkg_path.sub(/\.scanpkg\z/, "")
      manifest = File.join(dir, "manifest.json")
      if File.file?(manifest)
        m = JSON.parse(File.read(manifest))
        return {
          "id" => m["scanId"],
          "projectName" => m["projectName"],
          "createdAt" => m["createdAt"],
          "status" => m["status"],
          "formatVersion" => m["formatVersion"]
        }
      end
      { "id" => deterministic_uuid(scanpkg_path), "projectName" => File.basename(scanpkg_path, ".scanpkg") }
    end

    def index_path
      File.join(@data_dir, "scans.json")
    end

    def load_index
      return {} unless File.file?(index_path)

      JSON.parse(File.read(index_path))
    rescue JSON::ParserError
      {}
    end

    def persist_index
      File.write(index_path, JSON.pretty_generate(@scans))
    end

    def components_index_path
      File.join(@data_dir, "components.json")
    end

    def load_components
      return {} unless File.file?(components_index_path)

      JSON.parse(File.read(components_index_path))
    rescue JSON::ParserError
      {}
    end

    def persist_components
      File.write(components_index_path, JSON.pretty_generate(@components))
    end

    def folders_index_path
      File.join(@data_dir, "folders.json")
    end

    def load_folders
      return {} unless File.file?(folders_index_path)

      JSON.parse(File.read(folders_index_path))
    rescue JSON::ParserError
      {}
    end

    def persist_folders
      File.write(folders_index_path, JSON.pretty_generate(@folders))
    end

    # Stable pseudo-UUID from a string (so re-seeding keeps the same owner id).
    def deterministic_uuid(seed)
      h = Digest::SHA256.hexdigest(seed)
      [h[0, 8], h[8, 4], "4#{h[13, 3]}", "8#{h[17, 3]}", h[20, 12]].join("-")
    end
  end

  # WEBrick servlet: manual routing over path + method (dynamic :id segments).
  class Servlet < WEBrick::HTTPServlet::AbstractServlet
    def initialize(server, store)
      super(server)
      @store = store
    end

    def do_GET(req, res)
      route(req, res)
    end

    def do_POST(req, res)
      route(req, res)
    end

    def do_DELETE(req, res)
      route(req, res)
    end

    def do_PATCH(req, res)
      route(req, res)
    end

    def do_PUT(req, res)
      route(req, res)
    end

    private

    def route(req, res)
      path = req.path
      m = req.request_method

      route!(req, res, path, m)
    rescue JSON::ParserError
      # Mismo comportamiento que prod (index.ts): JSON malformado en el body
      # de un POST/PATCH -> 400 bad_request, nunca se traga en silencio.
      error(res, 400, "bad_request", "cuerpo JSON inválido")
    end

    def route!(req, res, path, m)

      return health(res) if path == "/healthz" && m == "GET"
      return login(req, res) if path == "/v1/auth/login" && m == "POST"
      return refresh(req, res) if path == "/v1/auth/refresh" && m == "POST"
      return logout(req, res) if path == "/v1/auth/logout" && m == "POST"
      return google_start(req, res) if path == "/v1/auth/google/start" && m == "GET"
      return google_token(req, res) if path == "/v1/auth/google/token" && m == "POST"
      # Apple-web (extensión escritorio): mismo flujo loopback+PKCE que Google
      # (provider-agnóstico en el mock). Distinto del native /v1/auth/apple de abajo.
      return google_start(req, res) if path == "/v1/auth/apple/start" && m == "GET"
      return google_token(req, res) if path == "/v1/auth/apple/token" && m == "POST"
      return apple_token(req, res) if path == "/v1/auth/apple" && m == "POST"
      return delete_account(req, res) if path == "/v1/account" && m == "DELETE"
      return mock_consent(req, res) if path == "/mock/consent" && m == "GET"
      return list_scans(req, res) if path == "/v1/scans" && m == "GET"
      return patch_scans_batch(req, res) if path == "/v1/scans" && m == "PATCH"
      return upload(req, res) if path == "/v1/upload" && m == "POST"
      return components_list(req, res) if path == "/v1/components" && m == "GET"
      return components_create(req, res) if path == "/v1/components" && m == "POST"
      return folders_list(req, res) if path == "/v1/folders" && m == "GET"
      return folders_create(req, res) if path == "/v1/folders" && m == "POST"

      if (md = path.match(%r{\A/v1/folders/([^/]+)\z}))
        return folder_update(req, res, md[1]) if m == "PATCH"
        return folder_delete(req, res, md[1]) if m == "DELETE"
      end

      if (md = path.match(%r{\A/v1/components/([^/]+)/skp\z}))
        return component_put_skp(req, res, md[1]) if m == "PUT"
        return component_get_skp(req, res, md[1]) if m == "GET"
      end
      if (md = path.match(%r{\A/v1/components/([^/]+)\z})) && m == "DELETE"
        return component_delete(req, res, md[1])
      end

      if (md = path.match(%r{\A/v1/scans/([^/]+)/download\z})) && m == "GET"
        return download(req, res, md[1])
      end
      if (md = path.match(%r{\A/v1/scans/([^/]+)\z}))
        return get_scan(req, res, md[1]) if m == "GET"
        return delete_scan(req, res, md[1]) if m == "DELETE"
        return patch_scan(req, res, md[1]) if m == "PATCH"
      end

      error(res, 404, "not_found", "ruta desconocida: #{m} #{path}")
    end

    # --- handlers -----------------------------------------------------------

    def health(res)
      json(res, 200, "ok" => true, "apiVersion" => API_VERSION)
    end

    def login(req, res)
      body = parse_json(req)
      user = @store.authenticate(body["email"].to_s, body["password"].to_s)
      return error(res, 401, "invalid_credentials", "email o contraseña inválidos") unless user

      json(res, 200, @store.issue_session(user))
    end

    def refresh(req, res)
      body = parse_json(req)
      session = @store.refresh_session(body["refreshToken"].to_s)
      return error(res, 401, "token_expired", "refresh token inválido o vencido") unless session

      json(res, 200, session)
    end

    def logout(req, res)
      token = bearer(req)
      @store.revoke(token) if token
      res.status = 204
      res.body = ""
    end

    # Mock Google flow: returns an authorization URL pointing at our own fake
    # consent page (no real Google), preserving the full PKCE round-trip.
    def google_start(req, res)
      q = req.query || {}
      challenge = q["code_challenge"].to_s
      state = q["state"].to_s
      redirect_uri = q["redirect_uri"].to_s
      return error(res, 400, "bad_request", "faltan redirect_uri o code_challenge") if redirect_uri.empty? || challenge.empty?

      code = @store.start_google(challenge, state)
      base = "http://#{req['host'] || "127.0.0.1"}"
      consent = "#{base}/mock/consent?redirect_uri=#{url_encode(redirect_uri)}&state=#{url_encode(state)}&code=#{url_encode(code)}"
      json(res, 200, "authorizationUrl" => consent)
    end

    # Fake consent: immediately 302s back to the loopback with code + state,
    # exactly as a real provider would after the user approves.
    def mock_consent(req, res)
      q = req.query || {}
      redirect_uri = q["redirect_uri"].to_s
      sep = redirect_uri.include?("?") ? "&" : "?"
      res.status = 302
      res["Location"] = "#{redirect_uri}#{sep}state=#{url_encode(q['state'].to_s)}&code=#{url_encode(q['code'].to_s)}"
      res.body = ""
    end

    def google_token(req, res)
      body = parse_json(req)
      session = @store.exchange_pkce(body["code"].to_s, body["codeVerifier"].to_s)
      return error(res, 400, "bad_request", "code o verifier inválido") unless session

      json(res, 200, session)
    end

    # Sign in with Apple. identityToken vacío -> 400; el token sentinela "invalid"
    # simula un rechazo de Apple -> 401; cualquier otro -> 200 con sesión (el edge
    # function real delega la validación de firma/nonce a GoTrue).
    def apple_token(req, res)
      body = parse_json(req)
      token = body["identityToken"].to_s
      return error(res, 400, "bad_request", "falta identityToken") if token.empty?
      return error(res, 401, "invalid_credentials", "Apple rechazó el token") if token == "invalid"

      json(res, 200, @store.apple_session(token))
    end

    # DELETE /v1/account: el dueño del token borra su cuenta y todos sus datos.
    def delete_account(req, res)
      user_id = require_auth(req, res) or return
      @store.delete_account(user_id)
      res.status = 204
      res.body = ""
    end

    def list_scans(req, res)
      user_id = require_auth(req, res) or return
      json(res, 200, "scans" => @store.scans_for(user_id))
    end

    def get_scan(req, res, id)
      user_id = require_auth(req, res) or return
      scan = @store.scan(id, user_id)
      return error(res, 404, "not_found", "escaneo no encontrado") unless scan

      json(res, 200, "scan" => scan)
    end

    def delete_scan(req, res, id)
      user_id = require_auth(req, res) or return
      return error(res, 404, "not_found", "escaneo no encontrado") unless @store.delete_scan(id, user_id)

      res.status = 204
      res.body = ""
    end

    def patch_scan(req, res, id)
      user_id = require_auth(req, res) or return
      body = parse_json(req)
      updates = {}

      if body.key?("projectName")
        name = body["projectName"].to_s
        return error(res, 400, "bad_request", "projectName vacío") if name.empty?

        updates["projectName"] = name
      end
      if body.key?("folderId")
        folder_id = body["folderId"]
        if folder_id && !@store.folder(folder_id, user_id)
          return error(res, 404, "not_found", "carpeta no encontrada")
        end

        updates["folderId"] = folder_id
      end
      return error(res, 400, "bad_request", "falta projectName o folderId") if updates.empty?

      scan = @store.update_scan(id, user_id, updates)
      return error(res, 404, "not_found", "escaneo no encontrado") unless scan

      json(res, 200, "scan" => scan)
    end

    # Todo-o-nada: scanIds vacío/ausente o falta folderId -> 400. Si algún
    # scanId no existe/no es del dueño, o folderId no existe/no es del
    # dueño, ningún escaneo se mueve.
    def patch_scans_batch(req, res)
      user_id = require_auth(req, res) or return
      body = parse_json(req)

      scan_ids = body["scanIds"]
      unless scan_ids.is_a?(Array) && !scan_ids.empty?
        return error(res, 400, "bad_request", "falta scanIds (array no vacío)")
      end
      unless body.key?("folderId")
        return error(res, 400, "bad_request", "falta folderId (usar null para desasignar)")
      end

      scan_ids = scan_ids.uniq
      folder_id = body["folderId"]
      if folder_id && !@store.folder(folder_id, user_id)
        return error(res, 404, "not_found", "carpeta no encontrada")
      end

      updated = @store.move_scans(user_id, scan_ids, folder_id)
      return error(res, 404, "not_found", "uno o más escaneos no existen o no son del dueño") unless updated

      json(res, 200, "updated" => updated)
    end

    # --- folders --------------------------------------------------------------

    def folders_list(req, res)
      user_id = require_auth(req, res) or return
      folders = @store.folders_for(user_id).map { |f| f.merge("scanCount" => @store.scan_count(f["id"], user_id)) }
      json(res, 200, "folders" => folders)
    end

    def folders_create(req, res)
      user_id = require_auth(req, res) or return
      body = parse_json(req)
      name = body["name"].to_s
      return error(res, 400, "bad_request", "falta name") if name.empty?
      if body.key?("position") && !finite_number?(body["position"])
        return error(res, 400, "bad_request", "position debe ser numérico finito")
      end

      parent_id = nil
      if body.key?("parentId") && !body["parentId"].nil?
        parent_id = body["parentId"].to_s
        return error(res, 400, "bad_request", "parentId inválido") unless uuid?(parent_id)
        return error(res, 404, "not_found", "carpeta padre no encontrada") unless @store.folder(parent_id, user_id)
      end

      folder = @store.create_folder(user_id, name, position: body["position"], parent_id: parent_id)
      json(res, 201, "folder" => folder.merge("scanCount" => 0))
    end

    def folder_update(req, res, id)
      user_id = require_auth(req, res) or return
      body = parse_json(req)
      updates = {}

      if body.key?("name")
        name = body["name"].to_s
        return error(res, 400, "bad_request", "name vacío") if name.empty?

        updates["name"] = name
      end
      if body.key?("position")
        unless finite_number?(body["position"])
          return error(res, 400, "bad_request", "position debe ser numérico finito")
        end

        updates["position"] = body["position"]
      end
      if body.key?("parentId")
        parent_id = body["parentId"]
        if parent_id
          parent_id = parent_id.to_s
          return error(res, 400, "bad_request", "parentId inválido") unless uuid?(parent_id)
          return error(res, 404, "not_found", "carpeta padre no encontrada") unless @store.folder(parent_id, user_id)
          if @store.would_cycle?(id, parent_id, user_id)
            return error(res, 400, "bad_request", "parentId genera un ciclo")
          end
        end
        updates["parentId"] = parent_id
      end
      return error(res, 400, "bad_request", "falta name, position o parentId") if updates.empty?

      folder = @store.update_folder(id, user_id, updates)
      return error(res, 404, "not_found", "carpeta no encontrada") unless folder

      json(res, 200, "folder" => folder.merge("scanCount" => @store.scan_count(id, user_id)))
    end

    def folder_delete(req, res, id)
      user_id = require_auth(req, res) or return
      return error(res, 404, "not_found", "carpeta no encontrada") unless @store.delete_folder(id, user_id)

      res.status = 204
      res.body = ""
    end

    # --- components ---------------------------------------------------------

    def components_list(req, res)
      user_id = require_auth(req, res) or return
      json(res, 200, "components" => @store.components_for(user_id))
    end

    def components_create(req, res)
      user_id = require_auth(req, res) or return
      meta = parse_json(req)
      return error(res, 400, "bad_request", "falta id (componentId)") if meta["id"].to_s.empty?

      json(res, 201, "component" => @store.upsert_component(user_id, meta))
    end

    def component_put_skp(req, res, id)
      user_id = require_auth(req, res) or return
      bytes = req.body.to_s
      declared = req["X-Content-SHA256"].to_s.downcase
      actual = Digest::SHA256.hexdigest(bytes)
      if !declared.empty? && declared != actual
        return error(res, 422, "checksum_mismatch", "el SHA-256 recibido no coincide")
      end

      component = @store.put_component_skp(user_id, id, bytes)
      return error(res, 404, "not_found", "componente no encontrado") unless component

      json(res, 200, "component" => component)
    end

    def component_get_skp(req, res, id)
      user_id = require_auth(req, res) or return
      path = @store.component_skp_path(user_id, id)
      return error(res, 404, "not_found", "componente sin .skp") unless path

      res.status = 200
      res["Content-Type"] = "application/octet-stream"
      res["X-Content-SHA256"] = @store.component(id, user_id)["sha256"].to_s
      res.body = File.binread(path)
    end

    def component_delete(req, res, id)
      user_id = require_auth(req, res) or return
      return error(res, 404, "not_found", "componente no encontrado") unless @store.delete_component(user_id, id)

      res.status = 204
      res.body = ""
    end

    def download(req, res, id)
      user_id = require_auth(req, res) or return
      scan = @store.scan(id, user_id)
      return error(res, 404, "not_found", "escaneo no encontrado") unless scan

      path = @store.package_path(scan)
      return error(res, 404, "not_found", "archivo ausente en storage") unless File.file?(path)

      res.status = 200
      res["Content-Type"] = "application/zip"
      res["X-Content-SHA256"] = scan["sha256"]
      res.body = File.binread(path)
    end

    def upload(req, res)
      user_id = require_auth(req, res) or return
      bytes = req.body.to_s
      declared = req["X-Content-SHA256"].to_s.downcase
      actual = Digest::SHA256.hexdigest(bytes)
      if !declared.empty? && declared != actual
        return error(res, 422, "checksum_mismatch", "el SHA-256 recibido no coincide con X-Content-SHA256")
      end

      meta = {
        "id" => req["X-Scan-Id"],
        "projectName" => req["X-Project-Name"],
        "createdAt" => req["X-Created-At"],
        "status" => req["X-Status"],
        "formatVersion" => req["X-Format-Version"]
      }
      return error(res, 400, "bad_request", "falta X-Scan-Id") if meta["id"].to_s.empty?

      scan = @store.store_package(user_id, meta, bytes)
      json(res, 201, "scan" => scan)
    end

    # --- helpers ------------------------------------------------------------

    def require_auth(req, res)
      token = bearer(req)
      user_id = token && @store.user_id_for_token(token)
      unless user_id
        error(res, 401, "unauthorized", "Bearer ausente o inválido")
        return nil
      end
      user_id
    end

    def bearer(req)
      h = req["Authorization"].to_s
      h =~ /\ABearer\s+(.+)\z/i ? Regexp.last_match(1).strip : nil
    end

    # A diferencia de load_index/load_components/load_folders (JSON propio, de
    # confianza, en disco), esto parsea el BODY del cliente. Un body vacío o
    # malformado debe propagarse como 400 (route() lo captura centralmente,
    # ver arriba) — mismo comportamiento que prod, donde `await req.json()`
    # también lanza en cualquiera de los dos casos.
    def parse_json(req)
      JSON.parse(req.body.to_s)
    end

    def url_encode(str)
      WEBrick::HTTPUtils.escape_form(str.to_s)
    end

    def finite_number?(v)
      v.is_a?(Numeric) && v.finite?
    end

    UUID_RE = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i

    def uuid?(v)
      v.is_a?(String) && UUID_RE.match?(v)
    end

    def json(res, status, hash)
      res.status = status
      res["Content-Type"] = "application/json"
      res.body = JSON.generate(hash)
    end

    def error(res, status, code, message)
      json(res, status, "error" => { "code" => code, "message" => message })
    end
  end

  module_function

  def run(argv)
    options = { port: 8787, data: File.join(__dir__, "data"), seed: false, host: "127.0.0.1" }
    OptionParser.new do |o|
      o.banner = "Uso: ruby backend/mock/server.rb [opciones]"
      o.on("--port PORT", Integer, "Puerto (default 8787)") { |v| options[:port] = v }
      o.on("--data DIR", "Directorio de storage (default backend/mock/data)") { |v| options[:data] = v }
      o.on("--host HOST", "Host de bind (default 127.0.0.1)") { |v| options[:host] = v }
      o.on("--seed", "Precarga el fixture sample-wall-corner") { options[:seed] = true }
    end.parse!(argv)

    store = Store.new(File.expand_path(options[:data]))
    demo = store.seed_user("demo@scan.local", "demo1234")

    if options[:seed]
      fixture = File.expand_path("../../shared/examples/sample-wall-corner.scanpkg", __dir__)
      if File.file?(fixture)
        scan = store.seed_package(demo["id"], fixture)
        warn "[mock] sembrado escaneo #{scan['id']} (#{scan['projectName']}) para demo@scan.local"
      else
        warn "[mock] fixture no encontrado: #{fixture}"
      end
    end

    server = WEBrick::HTTPServer.new(
      BindAddress: options[:host],
      Port: options[:port],
      Logger: WEBrick::Log.new($stderr, WEBrick::Log::WARN),
      AccessLog: []
    )
    server.mount("/", Servlet, store)
    trap("INT") { server.shutdown }
    warn "[mock] escuchando en http://#{options[:host]}:#{options[:port]} (data: #{store.data_dir})"
    warn "[mock] usuario demo: demo@scan.local / demo1234"
    server.start
  end
end

ScanCloudMock.run(ARGV) if $PROGRAM_NAME == __FILE__
