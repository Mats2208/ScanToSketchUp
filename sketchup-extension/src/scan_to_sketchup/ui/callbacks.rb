# frozen_string_literal: true

require "time"
require_relative "../settings/settings"
require_relative "../settings/folder_scanner"
require_relative "../scanpkg/package_reader"
require_relative "../scanpkg/cache_manager"
require_relative "../scanpkg/cloud_cache_manager"
require_relative "../scanpkg/preview_extractor"
require_relative "../cloud/client"
require_relative "../cloud/auth"
require_relative "../cloud/cloud_scanner"
require_relative "../cloud/pkce"
require_relative "../cloud/loopback_server"
require_relative "../components/cloud_component_cache"

module ScanToSketchUp
  module UI
    # Structured JS -> Ruby dispatcher for the HtmlDialog. The JavaScript side
    # never sends Ruby; it sends { action, params } and this module validates the
    # action against a whitelist and routes it to a specific handler. Unknown
    # actions and malformed params are rejected. The validation half is pure and
    # unit-tested; handlers that build geometry defer to the SketchUp command
    # modules and are exercised in-app.
    module Callbacks
      # action => required param keys. Presence-only validation here; handlers do
      # deeper checks. An action absent from this table is rejected outright.
      ACTIONS = {
        "list_projects" => [],
        "refresh" => [],
        "choose_folder" => [],
        "set_input_folder" => %w[folder],
        "get_settings" => [],
        "update_settings" => [],
        "preview_package" => %w[path],
        "import_package" => %w[path],
        "list_components" => [],
        "insert_component" => %w[componentId],
        "replace_selected_proxy" => %w[componentId],
        "sync_components" => [],
        "delete_component" => %w[componentId],
        "delete_local_component" => %w[componentId],
        "delete_scan" => [],
        "add_selection_to_library" => [],
        "add_selection_as_assembly" => [],
        "cloud_status" => [],
        "cloud_set_server" => %w[serverUrl],
        "cloud_login" => %w[email password],
        "cloud_login_google" => [],
        "cloud_google_poll" => [],
        "cloud_login_apple" => [],
        "cloud_apple_poll" => [],
        "cloud_logout" => [],
        "cloud_list_scans" => [],
        "cloud_preview_scan" => %w[scanId],
        "cloud_import_scan" => %w[scanId],
        "cloud_list_folders" => [],
        "cloud_create_folder" => %w[name],
        # CP-0003: reemplaza a "cloud_rename_folder". name/position/parentId
        # son TODOS opcionales (server: presencia-de-clave, cualquier
        # combinación) — solo folderId (identidad) es requerido acá; el
        # handler decide qué mandar según lo que vino en params.
        "cloud_update_folder" => %w[folderId],
        "cloud_delete_folder" => %w[folderId],
        # folderId/parentId NO son requeridos a propósito: "mover a Sin
        # Carpeta"/"mover a raíz" mandan "" deliberadamente, y el validador
        # genérico de arriba rechaza cualquier requerido vacío como
        # "faltante" (línea de abajo, value.nil? || value.to_s.empty?). La
        # normalización vive en el handler (normalize_folder_id), no acá.
        "cloud_move_scan" => %w[scanId],
        # Batch (CP-0003): scanIds es un Array, así que el validador
        # genérico NO lo rechaza si viene vacío ([].to_s no es "" como
        # string) — intencional: el todo-o-nada de scanIds vacío es 100%
        # responsabilidad del server, el cliente no pre-valida.
        "cloud_move_scans" => %w[scanIds]
      }.freeze

      # Fixed loopback port for the SSO redirect, so exactly ONE URL needs to be
      # in the backend's redirect allowlist: http://127.0.0.1:8765/callback.
      # Google and Apple share it (only one flow runs at a time, and the loopback
      # allowlist is a wildcard over any 127.0.0.1 port — CLOUD_API.md §3).
      SSO_LOOPBACK_PORT = 8765

      # Test seam: inject a stub Cloud::Client. Defaults to a real one built from
      # Settings.server_url + the persisted session.
      class << self
        attr_writer :cloud_client_override
      end

      # Sentinel a handler returns to say "the response will arrive later via
      # the responder" (BLG-17 async GETs). The dialog then does NOT resolve
      # the JS promise inline; the handler's callback resolves it.
      DEFERRED = Object.new.freeze

      module_function

      # Pure validation: [ok(Boolean), errors(Array<String>)].
      def validate(action, params)
        errors = []
        unless ACTIONS.key?(action)
          return [false, ["acción desconocida: #{action.inspect}"]]
        end

        params = {} unless params.is_a?(Hash)
        ACTIONS[action].each do |key|
          value = params[key] || params[key.to_sym]
          errors << "falta el parámetro requerido: #{key}" if value.nil? || value.to_s.empty?
        end
        [errors.empty?, errors]
      end

      # Validates then routes. Returns a response Hash { "ok" => Boolean, ... },
      # or DEFERRED when +responder+ was given and the handler will deliver the
      # response through it later (async network, BLG-17). Handlers rescue
      # their own errors into a friendly message so the dialog always gets a
      # well-formed response.
      #
      # +responder+ (a callable taking the response Hash) is stashed in
      # @current_responder around the handler call — everything here runs on
      # SketchUp's single main thread, so there is no concurrent dispatch to
      # race with. Handlers that don't know about async never look at it and
      # keep returning inline, unchanged.
      def dispatch(action, params, responder = nil)
        params ||= {}
        ok, errors = validate(action, params)
        return error_response(errors.join("; ")) unless ok

        @current_responder = responder
        begin
          send("handle_#{action}", params)
        ensure
          @current_responder = nil
        end
      rescue StandardError => e
        error_response("#{e.class}: #{e.message}")
      end

      # --- handlers -------------------------------------------------------------

      def handle_list_projects(params)
        folder = params["folder"] || Settings.input_folder
        entries = Settings::FolderScanner.scan(folder)
        ok_response(
          "folder" => folder,
          "projects" => entries.map { |e| project_hash(e) }
        )
      end

      def handle_refresh(params)
        handle_list_projects(params)
      end

      # Opens the native folder picker (SketchUp only). Returns the chosen path;
      # the JS side falls back to a prompt when no backend picker is available.
      def handle_choose_folder(_params)
        return error_response("selector no disponible") unless defined?(::UI) && ::UI.respond_to?(:select_directory)

        chosen = ::UI.select_directory(title: "Carpeta de entrada .scanpkg")
        return error_response("cancelado") if chosen.nil?

        Settings.input_folder = chosen
        ok_response("folder" => chosen)
      end

      def handle_set_input_folder(params)
        Settings.input_folder = params["folder"]
        handle_list_projects("folder" => Settings.input_folder)
      end

      def handle_get_settings(_params)
        ok_response("settings" => Settings.snapshot)
      end

      def handle_update_settings(params)
        Settings.display_units = params["display_units"] if params.key?("display_units")
        Settings.dimension_tolerance_m = params["dimension_tolerance_m"] if params.key?("dimension_tolerance_m")
        Settings.components_folder = params["components_folder"] if params.key?("components_folder")
        Settings.polling_enabled = params["polling_enabled"] if params.key?("polling_enabled")
        Settings.polling_interval_s = params["polling_interval_s"] if params.key?("polling_interval_s")
        # Advanced/dev: only change the server URL when a non-empty value is given
        # (an empty field must not wipe the default and break login).
        if params.key?("server_url") && !params["server_url"].to_s.strip.empty?
          Settings.server_url = params["server_url"]
        end
        ok_response("settings" => Settings.snapshot)
      rescue ArgumentError => e
        error_response(e.message)
      end

      def handle_preview_package(params)
        pkg = ScanPkg::PackageReader.read(params["path"])
        ok_response("preview" => preview_hash(pkg))
      rescue ScanPkg::PackageReader::Error => e
        error_response(e.message)
      end

      def handle_import_package(params)
        require_relative "../commands/import_scan"
        root = Commands::ImportScan.run(params["path"])
        return error_response("La importación no produjo geometría.") unless root

        ok_response("imported" => true, "root" => root.name)
      end

      # Merges the CLOUD library (if signed in) and the LOCAL/bundled library into
      # one list, tagging each item with its source. The UI filters by segment
      # (Todos / Nube / Local). Duplicates across sources are intentional (shown
      # under each origin).
      def handle_list_components(params)
        require_relative "../components/library"
        ensure_cloud_components_synced
        items = []
        component_sources.each do |index, source|
          next unless index && File.file?(index)

          comps = Components::Library.load(index)
          comps = Components::Library.filter(comps, query: params["query"], category: params["category"])
          comps.each { |c| items << component_hash(c, index).merge("source" => source) }
        end
        ok_response("components" => items)
      rescue Components::Library::Error => e
        error_response(e.message)
      end

      # [[index_path, source], ...] for the libraries to list: cloud cache (when
      # signed in) + the local/bundled library.
      def component_sources
        list = []
        if Settings.cloud_signed_in? && (dir = cloud_component_cache_dir)
          list << [Components::CloudComponentCache.index_path(dir), "cloud"]
        end
        local = Components::Library.effective_index_path(Settings.components_folder)
        list << [local, "local"] if local
        list
      end

      # Pulls the user's cloud component library into the local cache, then lists it.
      def handle_sync_components(_params)
        with_cloud_errors do
          dir = cloud_component_cache_dir
          return error_response("iniciá sesión para sincronizar tu biblioteca") unless dir

          Components::CloudComponentCache.sync(cloud_client, dir)
          handle_list_components({})
        end
      end

      def handle_delete_component(params)
        with_cloud_errors do
          dir = cloud_component_cache_dir
          return error_response("iniciá sesión primero") unless dir

          begin
            cloud_client.delete_component(params["componentId"])
          rescue Cloud::HttpClient::ApiError => e
            # 404 = not on the server (upload pending/failed): still remove the
            # local card instead of leaving an undeletable ghost.
            raise unless e.status == 404
          end
          # Local-only removal: a full re-sync here re-downloaded the whole
          # library and froze SketchUp for seconds after every delete.
          Components::CloudComponentCache.remove_entry(dir, params["componentId"])
          handle_list_components({})
        end
      end

      # Removes a component from the LOCAL (non-cloud) library. Rejects the
      # bundled read-only demo index — only a user-writable index (once the
      # user has added at least one component) can be modified.
      def handle_delete_local_component(params)
        require_relative "../components/library"
        index = Components::Library.effective_index_path(Settings.components_folder)
        if index == Components::Library.default_index_path
          return error_response("esta biblioteca es de solo lectura (demo); agregá un componente propio primero")
        end

        Components::Library.remove_entry(index, params["componentId"])
        handle_list_components({})
      rescue Components::Library::Error => e
        error_response(e.message)
      end

      # Adds the SketchUp selection to the library at the chosen destination:
      # "cloud" (uploads to the user's cloud library) or "local". Defaults to
      # cloud when signed in, else local.
      def handle_add_selection_to_library(params)
        require_relative "../commands/library_builder"
        destination = normalize_destination(params["destination"])
        entries = Commands::LibraryBuilder.add_selection(destination: destination)
        return error_response("No se agregó ningún componente (¿seleccionaste algo?).") if entries.nil? || entries.empty?

        handle_list_components({}).merge("addedTo" => destination.to_s)
      end

      # Same flow but wraps the whole selection into ONE assembly entry.
      def handle_add_selection_as_assembly(params)
        require_relative "../commands/library_builder"
        destination = normalize_destination(params["destination"])
        entries = Commands::LibraryBuilder.add_selection_as_assembly(destination: destination)
        return ok_response("cancelled" => true) if entries == :cancelled
        return error_response("No se guardó el conjunto (¿seleccionaste dos o más objetos?).") if entries.nil? || entries.empty?

        handle_list_components({}).merge("addedTo" => destination.to_s)
      end

      def normalize_destination(value)
        case value.to_s
        when "cloud" then :cloud
        when "local" then :local
        else Settings.cloud_signed_in? ? :cloud : :local
        end
      end

      def handle_insert_component(params)
        require_relative "../commands/component_ops"
        # Palette insert is interactive (click-to-place); the positional form is
        # reserved for the deterministic/MCP API.
        response_from(Commands::ComponentOps.insert(params["componentId"]))
      end

      def handle_replace_selected_proxy(params)
        require_relative "../commands/component_ops"
        result = Commands::ComponentOps.replace_selected_proxy(params["componentId"])
        response_from(result)
      end

      # --- cloud handlers -------------------------------------------------------

      # Account state for the Account view. No network; never returns tokens.
      def handle_cloud_status(_params)
        ok_response(
          # nil when this installation has no backend. The dialog branches on
          # `configured` to offer the local folder instead of a login form that
          # could not succeed.
          "serverUrl" => Settings.server_url,
          "configured" => Settings.cloud_configured?,
          "signedIn" => Settings.cloud_configured? && Settings.cloud_signed_in?,
          "email" => Settings.login_email
        )
      end

      def handle_cloud_set_server(params)
        Settings.server_url = params["serverUrl"]
        handle_cloud_status({})
      rescue ArgumentError => e
        error_response(e.message)
      end

      def handle_cloud_login(params)
        with_cloud_errors do
          Cloud::Auth.login(params["email"], params["password"])
          handle_cloud_status({})
        end
      end

      # Thin per-provider entry points. Google and Apple use the same loopback +
      # PKCE flow (start_sso_flow); only the provider differs (CLOUD_API.md §3).
      def handle_cloud_login_google(_params)
        start_sso_flow("google", provider_label: "Google")
      end

      def handle_cloud_login_apple(_params)
        start_sso_flow("apple", provider_label: "Apple")
      end

      # Starts an SSO sign-in: spins up the loopback, fetches the authorization
      # URL, and opens the browser — all synchronously on the main thread (this
      # runs from HtmlDialog#add_action_callback, which SketchUp guarantees is the
      # main thread). The UI polls cloud_<provider>_poll afterward for the
      # loopback to capture the code.
      #
      # A prior version ran the /start GET in a background Thread to avoid this
      # blocking. That combined badly with NetHttpTransport.shared (a
      # process-wide singleton): a concurrent slow connect elsewhere (e.g. the
      # dialog's warm-up) could make this Thread queue behind it and blow its own
      # open_timeout, surfacing as "Failed to open TCP connection...
      # (execution expired)" even though nothing was actually wrong with the
      # network. Back to synchronous — known-working, and now that
      # NetHttpTransport no longer holds its mutex across the blocking connect, a
      # single GET here should be fast anyway.
      def start_sso_flow(provider, provider_label:)
        with_cloud_errors do
          abort_sso_flow # clear any stale attempt (any provider)
          pkce = Cloud::Pkce.generate
          loopback = Cloud::LoopbackServer.new(port: SSO_LOOPBACK_PORT).start
          # Track the loopback BEFORE fetching the authorization URL: if that
          # GET raises (network blip, cold Edge Function), @sso_flow still holds
          # it, so the next start_sso_flow call's abort_sso_flow stops it before
          # rebinding SSO_LOOPBACK_PORT. Without this, a failed fetch here leaked
          # the bound TCPServer forever (fixed port) and every subsequent login
          # attempt failed with EADDRINUSE until SketchUp restarted.
          @sso_flow = { provider: provider, label: provider_label, loopback: loopback,
                        verifier: pkce[:verifier], state: pkce[:state],
                        redirect_uri: loopback.redirect_uri, started_at: Time.now }
          url = Cloud::Auth.sso_authorization_url(
            provider, redirect_uri: loopback.redirect_uri, challenge: pkce[:challenge], state: pkce[:state]
          )
          ::UI.openURL(url) if defined?(::UI) && ::UI.respond_to?(:openURL)
          ok_response("pending" => true)
        end
      end

      # Polled by the UI while an SSO flow is pending. The active flow stores its
      # own provider, so both cloud_google_poll and cloud_apple_poll route here.
      def handle_cloud_google_poll(_params)
        poll_sso_flow
      end

      def handle_cloud_apple_poll(_params)
        poll_sso_flow
      end

      # Completes the exchange on THIS (main) thread once the loopback captured
      # the code, so the Settings write happens on the main thread.
      #
      # The loopback holds the captured code indefinitely, so we check for it
      # FIRST and complete regardless of elapsed time — a slow account chooser /
      # consent must never discard a code that did arrive. The timeout only fires
      # when NO code has arrived yet (generous, real users fumble with accounts).
      SSO_FLOW_TIMEOUT_S = 600

      def poll_sso_flow
        flow = @sso_flow
        return ok_response("pending" => false, "signedIn" => Settings.cloud_signed_in?) unless flow

        result = flow[:loopback].result

        unless result
          if Time.now - flow[:started_at] > SSO_FLOW_TIMEOUT_S
            abort_sso_flow
            return error_response("tiempo de espera agotado para el inicio con #{flow[:label]}")
          end
          return ok_response("pending" => true)
        end

        with_cloud_errors do
          begin
            if result[:error]
              return error_response("#{flow[:label]} devolvió un error: #{result[:error]}")
            end
            if flow[:state] && result[:state] && flow[:state] != result[:state]
              return error_response("state inválido (posible CSRF)")
            end

            Cloud::Auth.complete_sso(
              flow[:provider], code: result[:code], verifier: flow[:verifier], redirect_uri: flow[:redirect_uri]
            )
            return error_response("La sesión no se pudo guardar.") unless Settings.cloud_signed_in?

            handle_cloud_status({}).merge("done" => true)
          ensure
            abort_sso_flow
          end
        end
      end

      def handle_cloud_logout(_params)
        with_cloud_errors do
          abort_sso_flow
          Cloud::Auth.logout
          handle_cloud_status({})
        end
      end

      # Async when the bridge passed a responder (BLG-17): the GET runs off
      # the UI thread and the dialog resolves when the data lands — the two
      # cold-TLS GETs of the first "Escaneos" load were the visible freeze
      # Mateo reported. Without a responder (tests, internal calls) the
      # synchronous path is byte-identical to before.
      def handle_cloud_list_scans(_params)
        responder = @current_responder
        unless responder
          return with_cloud_errors do
            entries = Cloud::CloudScanner.scan(cloud_client)
            ok_response("scans" => entries.map { |e| cloud_project_hash(e) })
          end
        end

        with_cloud_errors do
          cloud_client.list_scans_async do |scans, err|
            responder.call(
              async_cloud_response(err) do
                entries = scans.map { |meta| Cloud::CloudScanner.entry_for(meta) }
                ok_response("scans" => entries.map { |e| cloud_project_hash(e) })
              end
            )
          end
          DEFERRED
        end
      end

      def handle_cloud_preview_scan(params)
        with_cloud_errors do
          meta = cloud_client.scan(params["scanId"])
          return error_response("escaneo no encontrado en la nube") unless meta

          path = ScanPkg::CloudCacheManager.download_to_cache(meta, cloud_client)
          pkg = ScanPkg::PackageReader.read(path)
          ok_response("preview" => preview_hash(pkg))
        end
      end

      def handle_cloud_import_scan(params)
        with_cloud_errors do
          meta = cloud_client.scan(params["scanId"])
          return error_response("escaneo no encontrado en la nube") unless meta

          path = ScanPkg::CloudCacheManager.download_to_cache(meta, cloud_client)
          require_relative "../commands/import_scan"
          root = Commands::ImportScan.run(path)
          return error_response("La importación no produjo geometría.") unless root

          Settings.record_import(path, meta["id"], Time.now.utc.iso8601)
          ok_response("imported" => true, "root" => root.name, "scanId" => meta["id"])
        end
      end

      # Same async-when-possible split as handle_cloud_list_scans.
      def handle_cloud_list_folders(_params)
        responder = @current_responder
        unless responder
          return with_cloud_errors { ok_response("folders" => cloud_client.list_folders.map { |f| folder_hash(f) }) }
        end

        with_cloud_errors do
          cloud_client.list_folders_async do |folders, err|
            responder.call(
              async_cloud_response(err) { ok_response("folders" => folders.map { |f| folder_hash(f) }) }
            )
          end
          DEFERRED
        end
      end

      def handle_cloud_create_folder(params)
        with_cloud_errors do
          folder = cloud_client.create_folder(
            params["name"], position: params["position"], parent_id: normalize_folder_id(params["parentId"])
          )
          ok_response("folder" => folder_hash(folder))
        end
      end

      # Sustituye a handle_cloud_rename_folder (CP-0003). Solo manda las
      # claves presentes en params (params.key?, no truthiness) — un
      # "position" => 0 o un "parentId" => "" son valores válidos e
      # intencionales, no ausencias.
      def handle_cloud_update_folder(params)
        with_cloud_errors do
          updates = {}
          updates["name"] = params["name"] if params.key?("name")
          updates["position"] = params["position"] if params.key?("position")
          updates["parentId"] = normalize_folder_id(params["parentId"]) if params.key?("parentId")
          if updates.empty?
            return error_response("nada para actualizar: mandá name, position y/o parentId")
          end

          folder = cloud_client.update_folder(params["folderId"], updates)
          ok_response("folder" => folder_hash(folder))
        end
      end

      # Tolera 404 (carpeta ya borrada) igual que handle_delete_scan.
      def handle_cloud_delete_folder(params)
        with_cloud_errors do
          begin
            cloud_client.delete_folder(params["folderId"])
          rescue Cloud::HttpClient::ApiError => e
            raise unless e.status == 404
          end
          ok_response("deleted" => true, "folderId" => params["folderId"])
        end
      end

      # folderId ausente o "" => desasignar (CLOUD_API.md §5, folderId: null).
      def handle_cloud_move_scan(params)
        with_cloud_errors do
          folder_id = normalize_folder_id(params["folderId"])
          scan = cloud_client.move_scan(params["scanId"], folder_id)
          ok_response("scan" => scan, "scanId" => params["scanId"], "folderId" => folder_id)
        end
      end

      # Batch (CP-0003): PATCH /v1/scans (plural). Todo-o-nada resuelto 100%
      # server-side (CLOUD_API.md §8) — no se pre-valida scanIds acá.
      def handle_cloud_move_scans(params)
        with_cloud_errors do
          folder_id = normalize_folder_id(params["folderId"])
          updated = cloud_client.move_scans_batch(Array(params["scanIds"]), folder_id)
          ok_response("updated" => updated, "folderId" => folder_id)
        end
      end

      # Deletes a scan: cloud (by scanId, tolerates an already-gone 404 the same
      # way handle_delete_component does) or local (by path — the .scanpkg file
      # itself, its sidecar, and its import-registry record).
      def handle_delete_scan(params)
        scan_id = params["scanId"].to_s
        path = params["path"].to_s
        return error_response("falta scanId o path") if scan_id.empty? && path.empty?

        if !scan_id.empty?
          with_cloud_errors do
            begin
              cloud_client.delete_scan(scan_id)
            rescue Cloud::HttpClient::ApiError => e
              raise unless e.status == 404
            end
            ScanPkg::CloudCacheManager.forget(scan_id)
            ok_response("deleted" => true, "scanId" => scan_id)
          end
        else
          Settings::FolderScanner.delete(path)
          ok_response("deleted" => true, "path" => path)
        end
      end

      # --- serialization helpers ------------------------------------------------

      def project_hash(entry)
        {
          "name" => entry.name,
          "path" => entry.path,
          "sizeBytes" => entry.size_bytes,
          "sizeHuman" => human_size(entry.size_bytes),
          "mtime" => entry.mtime.respond_to?(:iso8601) ? entry.mtime.iso8601 : entry.mtime.to_s,
          "status" => entry.status.to_s,
          "imported" => entry.imported ? true : false,
          "source" => "local",
          # A local .scanpkg is a real file on disk -> extract its preview thumb.
          # (A cloud pseudo-path "cloud:<id>" is not a file; cloud_project_hash
          # supplies the preview from the cache instead.)
          "preview" => ScanPkg::PreviewExtractor.data_uri(entry.path)
        }
      end

      def preview_hash(pkg)
        {
          "projectName" => pkg.project_name,
          "scanId" => pkg.scan_id,
          "formatVersion" => pkg.format_version,
          "surfaces" => pkg.scene.surfaces.map do |s|
            { "id" => s.id, "type" => s.type, "widthM" => s.width_m, "heightM" => s.height_m,
              "thicknessM" => s.thickness_m, "confidence" => s.confidence }
          end,
          "objects" => pkg.scene.objects.map do |o|
            { "id" => o.id, "type" => o.type, "dimensionsM" => o.dimensions_m, "confidence" => o.confidence }
          end,
          "warnings" => pkg.warnings
        }
      end

      def component_hash(component, index_path = nil)
        {
          "componentId" => component.component_id,
          "name" => component.name,
          "category" => component.category,
          "mountType" => component.mount_type,
          "kind" => component.kind,
          "widthM" => component.width_m,
          "depthM" => component.depth_m,
          "heightM" => component.height_m,
          "thumb" => (index_path ? Components::Library.thumb_data_uri(component, index_path) : nil)
        }
      end

      def cloud_project_hash(entry)
        scan_id = Cloud::CloudScanner.scan_id_from_path(entry.path)
        cached = ScanPkg::CloudCacheManager.cache_path_for(scan_id)
        project_hash(entry).merge(
          "scanId" => scan_id,
          "source" => "cloud",
          "folderId" => entry.folder_id,
          # Preview only once the package is cached locally (avoids downloading
          # every scan just to show a thumbnail).
          "preview" => (File.file?(cached) ? ScanPkg::PreviewExtractor.data_uri(cached) : nil)
        )
      end

      def folder_hash(f)
        {
          "id" => f["id"], "name" => f["name"], "createdAt" => f["createdAt"], "updatedAt" => f["updatedAt"],
          "position" => f["position"], "parentId" => f["parentId"], "scanCount" => f["scanCount"]
        }
      end

      # "" (sentinel de JS para "sin carpeta"/"raíz") -> nil (JSON null). Un
      # id real pasa sin cambios. Compartido por create/update-folder y
      # move-scan(s) para que la regla "" -> nil viva en un solo lugar.
      def normalize_folder_id(raw)
        raw.nil? || raw.to_s.empty? ? nil : raw
      end

      # Real Cloud::Client unless a test injected an override.
      def cloud_client
        @cloud_client_override || Cloud::Client.new
      end

      # The cloud component cache dir for the signed-in user, or nil.
      def cloud_component_cache_dir
        Components::CloudComponentCache.current_cache_dir(Settings)
      end

      # The index.json to list components from: the cloud cache when signed in AND
      # already synced, else the local/bundled library (offline fallback).
      def component_index_path
        dir = cloud_component_cache_dir
        cloud_index = dir && Components::CloudComponentCache.index_path(dir)
        return cloud_index if cloud_index && File.file?(cloud_index)

        Components::Library.effective_index_path(Settings.components_folder)
      end

      def cloud_component_index?(index)
        dir = cloud_component_cache_dir
        !dir.nil? && index == Components::CloudComponentCache.index_path(dir)
      end

      # When signed in but the cloud library was never pulled to this machine,
      # sync it once so the Components view shows the user's cloud library (or a
      # proper empty state) instead of the bundled demo components. Best-effort:
      # offline / errors fall back to the local library.
      def ensure_cloud_components_synced
        return unless Settings.cloud_signed_in?

        dir = cloud_component_cache_dir
        return unless dir
        return if File.file?(Components::CloudComponentCache.index_path(dir))

        Components::CloudComponentCache.sync(cloud_client, dir)
      rescue StandardError
        nil
      end

      # Stops and clears any in-progress SSO flow (loopback server + state),
      # whatever provider it belongs to.
      def abort_sso_flow
        @sso_flow[:loopback].stop if @sso_flow && @sso_flow[:loopback]
      rescue StandardError
        nil
      ensure
        @sso_flow = nil
      end

      # Wraps a cloud operation, mapping network/API errors to friendly
      # error_responses (never leaking tokens).
      def with_cloud_errors
        yield
      rescue Cloud::HttpClient::NotConfiguredError => e
        # Before ApiError on purpose: "no server configured" is more fundamental
        # than any transport failure, and must not be reported as a network error.
        error_response(e.message)
      rescue Cloud::HttpClient::ApiError => e
        error_response(e.message)
      rescue Cloud::Auth::NotSignedInError => e
        error_response(e.message)
      rescue ScanPkg::CloudCacheManager::Error => e
        error_response(e.message)
      rescue StandardError => e
        error_response("error de conexión con la nube: #{e.message}")
      end

      # The async twin of with_cloud_errors: an async callback receives the
      # error as a VALUE (it can't raise across the event loop), so map it to
      # the same friendly responses; with no error, build the response in the
      # block (any exception there maps too — the dialog must always resolve).
      def async_cloud_response(error)
        if error
          case error
          when Cloud::HttpClient::NotConfiguredError,
               Cloud::HttpClient::ApiError,
               Cloud::Auth::NotSignedInError
            # NotConfiguredError first: it is a subclass of HttpClient::Error, and
            # reporting it as "error de conexión" would send the user hunting for a
            # network problem that does not exist.
            return error_response(error.message)
          else
            return error_response("error de conexión con la nube: #{error.message}")
          end
        end
        yield
      rescue StandardError => e
        error_response("#{e.class}: #{e.message}")
      end

      def response_from(result)
        result.is_a?(Hash) ? result : ok_response("result" => result)
      end

      def ok_response(fields = {})
        { "ok" => true }.merge(fields)
      end

      def error_response(message)
        { "ok" => false, "error" => message }
      end

      def human_size(bytes)
        return "0 B" if bytes.nil? || bytes.zero?

        units = %w[B KB MB GB]
        exp = [(Math.log(bytes) / Math.log(1024)).floor, units.length - 1].min
        format("%.1f %s", bytes.to_f / (1024**exp), units[exp])
      end

      %i[handle_list_projects handle_refresh handle_choose_folder handle_set_input_folder handle_get_settings
         handle_update_settings handle_preview_package handle_import_package handle_list_components
         handle_insert_component handle_replace_selected_proxy
         handle_cloud_status handle_cloud_set_server handle_cloud_login handle_cloud_logout
         handle_cloud_login_google handle_cloud_google_poll
         handle_cloud_login_apple handle_cloud_apple_poll start_sso_flow poll_sso_flow
         handle_cloud_list_scans handle_cloud_preview_scan handle_cloud_import_scan
         handle_cloud_list_folders handle_cloud_create_folder handle_cloud_update_folder
         handle_cloud_delete_folder handle_cloud_move_scan handle_cloud_move_scans
         handle_sync_components handle_delete_component handle_delete_local_component handle_delete_scan
         handle_add_selection_to_library
         handle_add_selection_as_assembly
         cloud_component_cache_dir component_index_path cloud_component_index? ensure_cloud_components_synced
         component_sources normalize_destination
         project_hash cloud_project_hash folder_hash normalize_folder_id cloud_client abort_sso_flow
         with_cloud_errors async_cloud_response preview_hash
         component_hash response_from ok_response error_response human_size].each do |m|
        private_class_method m
      end
    end
  end
end
