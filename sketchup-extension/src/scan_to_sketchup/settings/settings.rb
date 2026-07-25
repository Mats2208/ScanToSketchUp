# frozen_string_literal: true

require "json"
require "fileutils"
require_relative "../scanpkg/cache_manager"

module ScanToSketchUp
  module Settings
    # User settings with a pluggable storage backend so the pure logic (defaults,
    # validation, the import registry) is testable without SketchUp. At runtime
    # the SketchupStore persists via Sketchup.read_default / write_default; tests
    # inject a MemoryStore.
    module_function

    DISPLAY_UNITS = %w[m cm ft_in].freeze

    # No compiled-in cloud backend, by design: this project ships no shared server,
    # and nothing about any particular deployment is committed to the repository.
    # Each installation points at its own self-hosted backend, set once in
    # Settings -> Server and persisted in SketchUp's preferences.
    #
    #   nil  => cloud disabled. Importing a local .scanpkg still works; the Cloud UI
    #           asks the user to configure a server. See docs/selfhost/.
    #
    # For development, point it at the mock: http://127.0.0.1:8787 (see backend/mock,
    # `rake mock:serve`).
    DEFAULT_SERVER_URL = nil

    # key => default value (also documents the setting surface).
    DEFAULTS = {
      "input_folder" => nil,
      "components_folder" => nil,       # nil => bundled components/ dir
      "display_units" => "m",
      "dimension_tolerance_m" => 0.05,
      "polling_enabled" => false,
      "polling_interval_s" => 10,
      "server_url" => DEFAULT_SERVER_URL,
      "login_email" => nil,
      "cloud_session" => nil            # JSON-encoded session hash; never in snapshot
    }.freeze

    # In-memory backend for tests / non-SketchUp runs.
    class MemoryStore
      def initialize(data = {})
        @data = data
      end

      def get(key)
        @data[key]
      end

      def set(key, value)
        @data[key] = value
      end

      def to_h
        @data.dup
      end
    end

    # SketchUp-backed backend. Scalars persist directly; complex values are
    # JSON-encoded because write_default only round-trips simple types cleanly.
    class SketchupStore
      SECTION = "ScanToSketchUp"

      def get(key)
        ::Sketchup.read_default(SECTION, key, nil)
      end

      def set(key, value)
        ::Sketchup.write_default(SECTION, key, value)
      end

      def to_h
        {}
      end
    end

    class << self
      attr_writer :store

      def store
        @store ||= default_store
      end

      def reset_store!
        @store = nil
      end

      private

      def default_store
        defined?(::Sketchup) ? SketchupStore.new : MemoryStore.new
      end
    end

    # --- typed accessors ------------------------------------------------------

    def cache_folder
      ScanPkg::CacheManager.default_cache_dir
    end

    def input_folder
      value = store.get("input_folder")
      value && !value.to_s.empty? ? value : nil
    end

    def input_folder=(path)
      store.set("input_folder", normalize_folder(path))
    end

    def components_folder
      value = store.get("components_folder")
      value && !value.to_s.empty? ? value : nil
    end

    def components_folder=(path)
      store.set("components_folder", normalize_folder(path))
    end

    def display_units
      value = store.get("display_units")
      DISPLAY_UNITS.include?(value) ? value : DEFAULTS["display_units"]
    end

    def display_units=(value)
      raise ArgumentError, "unidad inválida: #{value.inspect}" unless DISPLAY_UNITS.include?(value)

      store.set("display_units", value)
    end

    def dimension_tolerance_m
      raw = store.get("dimension_tolerance_m")
      coerced = raw.is_a?(Numeric) ? raw.to_f : Float(raw, exception: false)
      coerced && coerced > 0 ? coerced : DEFAULTS["dimension_tolerance_m"]
    end

    def dimension_tolerance_m=(value)
      coerced = value.is_a?(Numeric) ? value.to_f : Float(value, exception: false)
      raise ArgumentError, "tolerancia inválida: #{value.inspect}" unless coerced && coerced > 0

      store.set("dimension_tolerance_m", coerced)
    end

    def polling_enabled?
      store.get("polling_enabled") == true
    end

    def polling_enabled=(value)
      store.set("polling_enabled", value ? true : false)
    end

    def polling_interval_s
      raw = store.get("polling_interval_s")
      raw.is_a?(Integer) && raw > 0 ? raw : DEFAULTS["polling_interval_s"]
    end

    def polling_interval_s=(value)
      int = Integer(value, exception: false)
      raise ArgumentError, "intervalo inválido: #{value.inspect}" unless int && int > 0

      store.set("polling_interval_s", int)
    end

    # --- cloud account --------------------------------------------------------

    # Configured backend base URL, or nil when the cloud is not set up. Callers must
    # handle nil -- see cloud_configured?.
    #
    # NOTE: stored under "cloud_server_url" (not "server_url"). Earlier builds
    # exposed a server field in the Account view that auto-persisted the mock URL on
    # every login; the fresh key orphans that stale value, so an upgrade starts
    # unconfigured instead of inheriting a mock URL nobody chose.
    def server_url
      value = store.get("cloud_server_url")
      return value.to_s.strip if value && !value.to_s.strip.empty?

      DEFAULT_SERVER_URL
    end

    # True when this installation has a cloud backend configured. The Cloud UI uses
    # this to decide between the normal view and a "configure your server" prompt.
    def cloud_configured?
      url = server_url
      !url.nil? && !url.to_s.strip.empty?
    end

    def server_url=(url)
      normalized = url.to_s.strip
      raise ArgumentError, "URL inválida: #{url.inspect}" unless normalized =~ %r{\Ahttps?://}i

      store.set("cloud_server_url", normalized.sub(%r{/+\z}, ""))
    end

    def login_email
      value = store.get("login_email")
      value && !value.to_s.empty? ? value : nil
    end

    def login_email=(email)
      store.set("login_email", email.nil? || email.to_s.empty? ? nil : email.to_s)
    end

    # Persisted session as a Hash (access_token, refresh_token, expires_at,
    # email, user_id), or nil.
    #
    # IMPORTANT: at runtime (inside SketchUp) the session is stored in a FILE, not
    # via Sketchup.write_default. write_default does NOT reliably round-trip a JSON
    # string containing quotes / ~2 KB of JWTs (it comes back nil/corrupt), which
    # silently broke login ("Sesión iniciada" but immediately signed out). A file
    # handles any size/content. In tests (no SketchUp) we keep using the pluggable
    # store so the suite stays hermetic (MemoryStore round-trips fine).
    def cloud_session
      raw = session_raw
      return nil if raw.nil? || raw.to_s.empty?

      raw.is_a?(Hash) ? raw : JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end

    def cloud_session=(hash)
      if hash.nil?
        session_write(nil)
        return
      end
      session_write(JSON.generate(hash))
      email = hash["email"] || hash[:email]
      self.login_email = email if email
    end

    def clear_cloud_session!
      session_write(nil)
    end

    # Runtime (SketchUp) → file; tests → pluggable store.
    def use_file_session?
      defined?(::Sketchup)
    end

    def session_file_path
      File.join(ScanPkg::CacheManager.default_cache_dir, "session.json")
    end

    def session_raw
      return store.get("cloud_session") unless use_file_session?

      File.file?(session_file_path) ? File.read(session_file_path) : nil
    rescue StandardError
      nil
    end

    def session_write(json)
      unless use_file_session?
        store.set("cloud_session", json)
        return
      end

      if json.nil?
        FileUtils.rm_f(session_file_path)
      else
        FileUtils.mkdir_p(File.dirname(session_file_path))
        File.write(session_file_path, json)
      end
    rescue StandardError => e
      warn("no se pudo guardar la sesión: #{e.message}") if $DEBUG
    end
    private_class_method :use_file_session?, :session_file_path, :session_raw, :session_write

    def cloud_signed_in?
      !cloud_session.nil?
    end

    # True if any imported package carries this scanId (cloud entries have no
    # local path until downloaded, so the registry is keyed by path but records
    # the scanId — see record_import).
    def imported_scan?(scan_id)
      return false if scan_id.nil? || scan_id.to_s.empty?

      import_registry.values.any? { |v| v.is_a?(Hash) && v["scanId"] == scan_id }
    end

    # --- import registry ------------------------------------------------------

    # Records that +path+ (with its scanId) was imported. Keyed by absolute path.
    def record_import(path, scan_id, at)
      registry = import_registry
      registry[File.expand_path(path)] = { "scanId" => scan_id, "at" => at }
      store.set("imports", JSON.generate(registry))
      registry
    end

    def imported?(path)
      import_registry.key?(File.expand_path(path))
    end

    # Forgets the import record for +path+ (e.g. after the local .scanpkg was
    # deleted). No-op when the path was never recorded.
    def forget_import(path)
      registry = import_registry
      key = File.expand_path(path)
      return unless registry.key?(key)

      registry.delete(key)
      store.set("imports", JSON.generate(registry))
    end

    def import_registry
      raw = store.get("imports")
      return {} if raw.nil? || raw.to_s.empty?

      raw.is_a?(Hash) ? raw : JSON.parse(raw)
    rescue JSON::ParserError
      {}
    end

    # Effective value for every setting, for the Settings view. NEVER includes
    # tokens — only the server URL, the account email, and a signed-in flag flow
    # to the HtmlDialog.
    def snapshot
      {
        "input_folder" => input_folder,
        "cache_folder" => cache_folder,
        "components_folder" => components_folder,
        "display_units" => display_units,
        "dimension_tolerance_m" => dimension_tolerance_m,
        "polling_enabled" => polling_enabled?,
        "polling_interval_s" => polling_interval_s,
        "server_url" => server_url,
        "login_email" => login_email,
        "cloud_signed_in" => cloud_signed_in?,
        "cloud_account_email" => (cloud_session && (cloud_session["email"] || cloud_session[:email]))
      }
    end

    def normalize_folder(path)
      return nil if path.nil? || path.to_s.strip.empty?

      path.to_s.strip
    end
    private_class_method :normalize_folder
  end
end
