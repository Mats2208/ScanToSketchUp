# frozen_string_literal: true

require_relative "http_client"
require_relative "auth"
require_relative "../settings/settings"

module ScanToSketchUp
  module Cloud
    # High-level, auth-aware cloud operations used by the UI callbacks and
    # commands. Wraps an HttpClient and refreshes the session as needed before
    # each call. Injectable http for tests.
    class Client
      def initialize(http: nil, server_url: nil)
        @http = http || HttpClient.new(server_url || Settings.server_url)
      end

      # Array<Hash> of scan metadata (see CLOUD_API.md §4), owner-scoped.
      def list_scans
        @http.get_json("/v1/scans", token: access_token!)["scans"] || []
      end

      # --- async GETs (BLG-17) -------------------------------------------------
      # Same data as their sync twins, delivered via callback (value, nil) or
      # (nil, error) without blocking the UI thread (see HttpClient#get_json_async).
      # The occasional token refresh inside access_token! stays synchronous ON
      # PURPOSE: it is a rare, short POST, and auth flows are explicitly out of
      # the async scope (QA gate for BLG-17 — the 0.6.0 scar).
      # A missing session still raises Auth::NotSignedInError synchronously,
      # so callers keep their existing rescue path.

      def list_scans_async(&callback)
        token = access_token!
        @http.get_json_async("/v1/scans", token: token) do |data, err|
          callback.call(err ? nil : (data["scans"] || []), err)
        end
      end

      def list_folders_async(&callback)
        token = access_token!
        @http.get_json_async("/v1/folders", token: token) do |data, err|
          callback.call(err ? nil : (data["folders"] || []), err)
        end
      end

      def list_components_async(&callback)
        token = access_token!
        @http.get_json_async("/v1/components", token: token) do |data, err|
          callback.call(err ? nil : (data["components"] || []), err)
        end
      end

      def scan(scan_id)
        @http.get_json("/v1/scans/#{scan_id}", token: access_token!)["scan"]
      end

      # Downloads the .scanpkg bytes to +dest_path+ (caller-owned, e.g. a ".part"
      # temp). Returns the X-Content-SHA256 the server declared, or nil.
      def download_scan(scan_id, dest_path)
        headers = @http.download("/v1/scans/#{scan_id}/download", dest_path, token: access_token!)
        headers["x-content-sha256"]
      end

      # Deletes a scan (row + stored package) in the cloud. Returns true on 204.
      def delete_scan(scan_id)
        @http.delete("/v1/scans/#{scan_id}", token: access_token!)
        true
      end

      # Renames a scan (cloud metadata only). Returns the updated scan Hash.
      def rename_scan(scan_id, project_name)
        @http.patch_json("/v1/scans/#{scan_id}", { projectName: project_name }, token: access_token!)["scan"]
      end

      # --- folders (agrupación opcional de escaneos, CLOUD_API.md §8) ---------

      # Array<Hash> of folder metadata, owner-scoped, ordered by position
      # ascending (CP-0003 changed the server default from name -> position).
      def list_folders
        @http.get_json("/v1/folders", token: access_token!)["folders"] || []
      end

      # +position+/+parent_id+ omitted (nil) => server defaults (max(position)+1,
      # root). Kept as optional trailing kwargs so the existing
      # create_folder(params["name"]) call site keeps working unchanged.
      def create_folder(name, position: nil, parent_id: nil)
        body = { name: name }
        body[:position] = position unless position.nil?
        body[:parentId] = parent_id unless parent_id.nil?
        @http.post_json("/v1/folders", body, token: access_token!)["folder"]
      end

      # Updates any combination of name/position/parentId via presence-of-key
      # (CP-0003, CLOUD_API.md §8 — same contract as move_scan's folderId:
      # nil). +updates+ uses the API's own String keys ("name"/"position"/
      # "parentId") and is passed straight through: the caller decides which
      # keys to include. parentId: nil is a valid, meaningful value ("move to
      # root"), so this method must never guess/omit it on its own.
      def update_folder(folder_id, updates)
        @http.patch_json("/v1/folders/#{folder_id}", updates, token: access_token!)["folder"]
      end

      def delete_folder(folder_id)
        @http.delete("/v1/folders/#{folder_id}", token: access_token!)
        true
      end

      # Moves (or unassigns, when folder_id is nil) a scan's folder. Kept as
      # its own method rather than generalizing rename_scan: nothing here
      # needs to rename AND move in the same request, so a combined
      # signature would only add sentinel-value complexity for no caller.
      # JSON.generate emits a literal `null` for folder_id: nil, matching
      # the API's "null desasigna" contract (CLOUD_API.md §5).
      def move_scan(scan_id, folder_id)
        @http.patch_json("/v1/scans/#{scan_id}", { folderId: folder_id }, token: access_token!)["scan"]
      end

      # --- batch operations (CP-0003) -----------------------------------------

      # PATCH /v1/scans (plural — NOT /v1/scans/:id). All-or-nothing, resolved
      # entirely server-side: this method never pre-validates scan_ids.
      # Returns the "updated" count.
      def move_scans_batch(scan_ids, folder_id)
        @http.patch_json("/v1/scans", { scanIds: scan_ids, folderId: folder_id }, token: access_token!)["updated"]
      end

      # --- components (per-user library) --------------------------------------

      # Array<Hash> of component metadata (CLOUD_API.md §7), owner-scoped.
      def list_components
        @http.get_json("/v1/components", token: access_token!)["components"] || []
      end

      def component(component_id)
        list_components.find { |c| c["id"] == component_id }
      end

      # Downloads a component's .skp bytes to +dest_path+. Returns the declared
      # X-Content-SHA256, or nil (e.g. primitive-only component -> 404 handled by
      # the caller).
      def download_component_skp(component_id, dest_path)
        headers = @http.download("/v1/components/#{component_id}/skp", dest_path, token: access_token!)
        headers["x-content-sha256"]
      end

      # Upserts a component's metadata Hash (the index.json entry shape). Returns
      # the stored component Hash.
      def upload_component(meta)
        @http.post_json("/v1/components", meta, token: access_token!)["component"]
      end

      # Uploads the component's .skp bytes. +sha256+ is the hex of the whole file.
      def upload_component_skp(component_id, bytes, sha256)
        @http.put_bytes("/v1/components/#{component_id}/skp", bytes,
                        token: access_token!, extra_headers: { "X-Content-SHA256" => sha256 })["component"]
      end

      def delete_component(component_id)
        @http.delete("/v1/components/#{component_id}", token: access_token!)
        true
      end

      private

      def access_token!
        session = Auth.ensure_fresh(client: @http)
        raise Auth::NotSignedInError, "no hay sesión activa; iniciá sesión primero" unless session

        session.access_token
      end
    end
  end
end
