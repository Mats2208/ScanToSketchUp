# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "../version"

module ScanToSketchUp
  module Logging
    # Small leveled logger that writes to a per-user log file and, when running
    # inside SketchUp, also mirrors to the Ruby Console. Levels: debug, info,
    # warn, error. It is intentionally tiny (no external gem) and safe to load
    # outside SketchUp — it only touches +Sketchup+ if the constant is defined.
    #
    # Do not log sensitive data. Import logging records only technical context:
    # SketchUp version, extension version, scanId, formatVersion, path, duration,
    # surface/proxy counts, validation errors.
    module Logger
      LEVELS = { debug: 0, info: 1, warn: 2, error: 3 }.freeze

      @level = :info
      @log_path = nil

      class << self
        attr_reader :level

        def level=(name)
          @level = LEVELS.key?(name) ? name : :info
        end

        # Directory for log files. Windows: %APPDATA%\ScanToSketchUp\logs.
        def log_dir
          base = ENV["APPDATA"] || ENV["TMPDIR"] || Dir.tmpdir
          File.join(base, "ScanToSketchUp", "logs")
        end

        def log_path
          @log_path ||= begin
            FileUtils.mkdir_p(log_dir)
            File.join(log_dir, "scan_to_sketchup.log")
          end
        end

        def debug(msg) = write(:debug, msg)
        def info(msg)  = write(:info, msg)
        def warn(msg)  = write(:warn, msg)
        def error(msg) = write(:error, msg)

        # Emits a compact key=value line, handy for the import summary.
        def event(level, name, fields = {})
          pairs = fields.map { |k, v| "#{k}=#{v.inspect}" }.join(" ")
          write(level, "#{name} #{pairs}".strip)
        end

        private

        def write(level, msg)
          return if LEVELS[level] < LEVELS[@level]

          line = "#{stamp} [#{level.to_s.upcase}] #{msg}"
          append_to_file(line)
          console(line)
        end

        def stamp
          # Time.now is fine at runtime; avoided only inside deterministic tests.
          Time.now.strftime("%Y-%m-%d %H:%M:%S")
        rescue StandardError
          ""
        end

        def append_to_file(line)
          File.open(log_path, "a") { |f| f.puts(line) }
        rescue StandardError
          # Never let logging failures break an import.
        end

        def console(line)
          return unless defined?(::SKETCHUP_CONSOLE) || defined?(::Sketchup)

          puts(line)
        rescue StandardError
          nil
        end
      end
    end
  end
end
