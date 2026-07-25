# frozen_string_literal: true

require_relative "version"
require_relative "logging/logger"
require_relative "commands/import_scan"
require_relative "commands/diagnostics"
require_relative "commands/toggle_proxies"
require_relative "commands/mesh_commands"
require_relative "commands/export_report"
require_relative "commands/library_builder"
require_relative "commands/cloud_auth"
require_relative "commands/cloud_sync"
require_relative "ui/dialog"

module ScanToSketchUp
  # Loaded on demand by the extension registrar. Builds the menu and toolbar and
  # wires commands to the deterministic command modules. Kept light: no model
  # work happens at load time.
  #
  # NOTE ON NAMESPACES: this extension defines its own ScanToSketchUp::UI module,
  # so inside ScanToSketchUp::* a bare `UI` resolves to OURS, not SketchUp's.
  # Every SketchUp UI API is therefore called as `::UI` (top-level), while our
  # dialog is `ScanToSketchUp::UI::Dialog`.
  module Loader
    MENU_TITLE = "Scan To SketchUp"

    @loaded = false

    class << self
      def load
        return if @loaded

        build_menu
        build_toolbar
        @loaded = true
        Logging::Logger.info("extension loaded v#{ScanToSketchUp::VERSION}")
      end

      private

      def build_menu
        menu = ::UI.menu("Extensions").add_submenu(MENU_TITLE)

        menu.add_item("Open Project Browser") { ScanToSketchUp::UI::Dialog.show("projects") }
        menu.add_item("Import Scan Package") { Commands::ImportScan.run }
        menu.add_separator
        menu.add_item("Sign in to Cloud") { Commands::CloudAuth.run }
        menu.add_item("Cloud Projects") { Commands::CloudSync.run }
        menu.add_item("Sign out of Cloud") { Commands::CloudAuth.sign_out }
        menu.add_separator
        menu.add_item("Component Library") { ScanToSketchUp::UI::Dialog.show("components") }
        menu.add_item("Add Selection to Library") { Commands::LibraryBuilder.add_selection }
        menu.add_item("Add Selection as Assembly") { Commands::LibraryBuilder.add_selection_as_assembly }
        menu.add_item("Settings") { ScanToSketchUp::UI::Dialog.show("settings") }
        menu.add_separator
        menu.add_item("Toggle Proxies") { Commands::ToggleProxies.run }
        menu.add_item("Import Reference Mesh") { Commands::MeshCommands.import_reference }
        menu.add_separator
        menu.add_item("Run Diagnostics (Fixture)") { Commands::Diagnostics.run }
        menu.add_item("Export Diagnostic Report") { Commands::ExportReport.run }
      end

      def build_toolbar
        toolbar = ::UI::Toolbar.new(MENU_TITLE)

        import_cmd = ::UI::Command.new("Import Scan Package") { Commands::ImportScan.run }
        import_cmd.tooltip = "Import Scan Package"
        import_cmd.status_bar_text = "Importa un .scanpkg y crea pared, piso, segunda pared y proxies."
        set_icon(import_cmd, "import-scan.svg")
        toolbar.add_item(import_cmd)

        browser_cmd = ::UI::Command.new("Project Browser") { ScanToSketchUp::UI::Dialog.show("projects") }
        browser_cmd.tooltip = "Open Project Browser"
        browser_cmd.status_bar_text = "Explora los .scanpkg de la carpeta configurada."
        set_icon(browser_cmd, "project-browser.svg")
        toolbar.add_item(browser_cmd)

        cloud_cmd = ::UI::Command.new("Cloud Projects") { Commands::CloudSync.run }
        cloud_cmd.tooltip = "Cloud Projects"
        cloud_cmd.status_bar_text = "Inicia sesión y descarga escaneos desde la nube."
        set_icon(cloud_cmd, "cloud-projects.svg")
        toolbar.add_item(cloud_cmd)

        diag_cmd = ::UI::Command.new("Run Diagnostics") { Commands::Diagnostics.run }
        diag_cmd.tooltip = "Run Diagnostics (Fixture)"
        diag_cmd.status_bar_text = "Importa el fixture y verifica las dimensiones creadas."
        set_icon(diag_cmd, "diagnostics.svg")
        toolbar.add_item(diag_cmd)

        toolbar.restore
      end

      # Vector icons (SVG works on Windows and Mac since SketchUp 2016); the
      # same file serves both sizes. Missing file -> SketchUp's default icon,
      # never an error.
      def set_icon(command, filename)
        path = File.join(__dir__, "ui", "icons", filename)
        return unless File.file?(path)

        command.small_icon = path
        command.large_icon = path
      rescue StandardError
        nil
      end
    end
  end
end

ScanToSketchUp::Loader.load
