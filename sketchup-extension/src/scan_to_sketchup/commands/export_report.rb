# frozen_string_literal: true

require "json"
require_relative "../version"
require_relative "../logging/logger"
require_relative "../settings/settings"

module ScanToSketchUp
  module Commands
    # Writes a diagnostic report (environment + last import context) to the log
    # directory, for support / debugging. No sensitive data — only technical
    # context.
    module ExportReport
      module_function

      def run
        report = build_report
        path = File.join(Logging::Logger.log_dir, "diagnostic_report.json")
        File.write(path, JSON.pretty_generate(report))
        Logging::Logger.info("diagnostic report exported to #{path}")
        ::UI.messagebox("Reporte de diagnóstico exportado a:\n#{path}") if defined?(::UI)
        path
      rescue StandardError => e
        Logging::Logger.error("export report failed: #{e.message}")
        ::UI.messagebox("No se pudo exportar el reporte: #{e.message}") if defined?(::UI)
        nil
      end

      def build_report
        {
          "extensionVersion" => ScanToSketchUp::VERSION,
          "supportedFormatMajor" => ScanToSketchUp::SUPPORTED_FORMAT_MAJOR,
          "sketchupVersion" => (defined?(::Sketchup) ? ::Sketchup.version : "n/a"),
          "platform" => RUBY_PLATFORM,
          "rubyVersion" => RUBY_VERSION,
          "settings" => Settings.snapshot,
          "imports" => Settings.import_registry,
          "logPath" => Logging::Logger.log_path
        }
      end
      private_class_method :build_report
    end
  end
end
