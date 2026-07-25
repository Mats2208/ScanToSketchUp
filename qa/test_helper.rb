# frozen_string_literal: true

# Suite de conformance HTTP del contrato /v1 (shared/docs/CLOUD_API.md).
#
# Black-box sobre HTTP: NO usa el client SDK de la extensión, NO abre SketchUp.
# Corre los mismos escenarios contra el MOCK (default, hermético) y contra PROD
# (CONF_BASE_URL), para cazar drift entre las dos implementaciones del contrato.
#
#   rake -f qa/Rakefile mock      # spawn mock efímero + corre todo (default)
#   rake -f qa/Rakefile prod      # contra prod (CONF_BASE_URL); sólo lectura
#                                 # salvo CONF_PROD_WRITE=1
#
# Zona: qa/ (opencode/GLM, agente de QA). No edita backend/ ni sketchup-extension/:
# sólo dispara requests y afirma el contrato.

require "minitest/autorun"
require "net/http"
require "json"
require "uri"
require "socket"
require "digest"
require "tmpdir"
require "rbconfig"
require "fileutils"
require "securerandom"

REPO_ROOT = File.expand_path("..", __dir__)
MOCK_SERVER = File.join(REPO_ROOT, "backend", "mock", "server.rb")
SHARED_EXAMPLES = File.join(REPO_ROOT, "shared", "examples")
WALL_CORNER = File.join(SHARED_EXAMPLES, "sample-wall-corner.scanpkg")

# ¿Estamos golpeando prod? Determina si los tests mutantes corren o se saltean.
PROD_MODE = ENV.key?("CONF_BASE_URL") && !ENV["CONF_BASE_URL"].to_s.empty?
PROD_WRITE = ENV["CONF_PROD_WRITE"] == "1"

module QA
  DEMO_EMAIL = ENV.fetch("CONF_DEMO_EMAIL", "demo@scan.local")
  DEMO_PASS  = ENV.fetch("CONF_DEMO_PASS",  "demo1234")

  class << self
    attr_accessor :base_url, :pid, :data_dir

    def resolve_target
      return @base_url if @base_url

      url = ENV["CONF_BASE_URL"].to_s
      @base_url = url.empty? ? spawn_mock : url.chomp("/")
      @base_url
    end

    def spawn_mock
      @data_dir = Dir.mktmpdir("qaconf")
      port = free_port
      @pid = Process.spawn(
        RbConfig.ruby, MOCK_SERVER,
        "--port", port.to_s, "--data", @data_dir, "--seed",
        out: File::NULL, err: File::NULL
      )
      @base_url = "http://127.0.0.1:#{port}"
      wait_for_health(@base_url)
      @base_url
    end

    def teardown!
      return unless @pid
      sig = RbConfig::CONFIG["host_os"] =~ /mswin|mingw|cygwin/ ? "KILL" : "INT"
      Process.kill(sig, @pid) rescue nil
      Process.wait(@pid) rescue nil
      @pid = nil
      FileUtils.remove_entry(@data_dir) if @data_dir && File.directory?(@data_dir)
    end

    def free_port
      s = TCPServer.new("127.0.0.1", 0); port = s.addr[1]; s.close; port
    end

    def wait_for_health(base, timeout = 20)
      deadline = Time.now + timeout
      loop do
        begin
          Net::HTTP.get_response(URI("#{base}/healthz")); return
        rescue StandardError
          raise "el target no respondió /healthz a tiempo (#{base})" if Time.now > deadline

          sleep 0.2
        end
      end
    end
  end

  # Respuesta HTTP normalizada.
  class Resp < Struct.new(:status, :json, :raw, :headers)
    def ok?; status.between?(200, 299); end
    def err_code; json&.dig("error", "code"); end
  end

  module HTTP
    module_function

    def call(method, path, token: nil, json_body: nil, raw: nil, headers: {})
      base = QA.base_url.chomp("/")
      uri = URI("#{base}#{path}")
      klass = Net::HTTP.const_get(method.to_s.capitalize)
      req = klass.new(uri)
      req["Authorization"] = "Bearer #{token}" if token
      if raw
        req["Content-Type"] = "application/octet-stream"
        req.body = raw
      elsif json_body
        req["Content-Type"] = "application/json"
        req.body = JSON.generate(json_body)
      end
      headers.each { |k, v| req[k] = v }
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", read_timeout: 40) { |h| h.request(req) }
      parsed = begin; JSON.parse(res.body.to_s); rescue StandardError; nil; end
      Resp.new(res.code.to_i, parsed, res.body.to_s, res.each_header.to_h)
    rescue Errno::ECONNREFUSED
      Resp.new(0, nil, "connection refused", {})
    end
  end

  # Sesión demo cacheada (un login por run).
  module Session
    @token = nil
    class << self
      attr_accessor :token
      def get
        return @token if @token
        r = HTTP.call(:post, "/v1/auth/login", json_body: { email: DEMO_EMAIL, password: DEMO_PASS })
        raise "login demo falló (#{r.status}): #{r.raw}" unless r.ok?
        @token = r.json["accessToken"]
      end
    end
  end

  # Ids únicos por run para que cada test cree recursos sin pisarse y pueda
  # limpiarse a sí mismo (prod queda sin basura).
  def self.unique(prefix)
    "#{prefix}_#{Time.now.to_i}_#{SecureRandom.hex(3)}"
  end

  # Conformance Case: helpers compartidos.
  class Case < Minitest::Test
    # En prod, los tests que crean/modifican/borrean datos se saltean salvo opt-in,
    # para no ensuciar la base real (mismo principio que usa Claude Windows al
    # verificar: crear+borrer sin dejar restos).
    def skip_unless_writable!
      return unless PROD_MODE
      skip "test mutante desactivado en prod (set CONF_PROD_WRITE=1 para correrlo)" unless PROD_WRITE
    end

    def tok; QA::Session.get; end

    # Afirma el envelope de error del contrato (CLOUD_API.md §1).
    def assert_error!(resp, status, code)
      assert_equal status, resp.status, "status esperado #{status}, got #{resp.status} (#{resp.raw})"
      refute_nil resp.json, "se esperaba body JSON de error, got vacío"
      assert_equal code, resp.err_code, "code esperado #{code}, got #{resp.err_code.inspect}"
      assert_kind_of String, resp.json.dig("error", "message"), "error.message debe ser string"
    end
  end
end

# Resuelve el target SIEMPRE: en modo mock arranca el server efímero, en modo
# prod popula @base_url desde CONF_BASE_URL (sin esto, QA.base_url queda nil y la
# primer request muere en base.chomp). El spawn del mock ya está guardado por el
# check de ENV dentro de resolve_target, así que llamarlo en prod es seguro.
# Importante: usar Minitest.after_run (no at_exit): at_exit corre en LIFO, así
# que un at_exit registrado después de minitest/autorun mataría el mock ANTES de
# que corran los tests. after_run se ejecuta recién al final del run de minitest.
QA.resolve_target
Minitest.after_run { QA.teardown! } unless PROD_MODE
