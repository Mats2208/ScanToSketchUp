# frozen_string_literal: true

require "sketchup.rb"
require "extensions.rb"
require_relative "scan_to_sketchup/version"

# Extension registrar. This is the only file SketchUp loads at startup; it does
# the minimum — registers the extension and points it at the on-demand loader —
# so no heavy work runs while SketchUp boots (loader.rb builds the menu/toolbar
# when the extension is enabled).
module ScanToSketchUp
  # Minimum SketchUp release. Not a preference — a hard requirement:
  #
  #   SketchUp 2021-2023  ship Ruby 2.7
  #   SketchUp 2024+      ship Ruby 3.2
  #
  # and this extension's sources use Ruby 3.0 syntax (endless methods). On an older
  # release the loader dies with a bare SyntaxError that says nothing useful, so we
  # check first and explain. This file itself stays 2.x-parseable so the check can
  # actually run.
  MINIMUM_SKETCHUP_YEAR = 2024

  unless defined?(@extension_registered)
    if Sketchup.version.to_i < MINIMUM_SKETCHUP_YEAR
      UI.messagebox(
        "Scan To SketchUp necesita SketchUp #{MINIMUM_SKETCHUP_YEAR} o superior.\n\n" \
        "Esta versión (#{Sketchup.version.to_i}) incluye Ruby 2.7, y la extensión " \
        "usa sintaxis de Ruby 3.0.\n\nLa extensión no se cargó."
      )
    else
      root = File.dirname(__FILE__)
      loader = File.join(root, "scan_to_sketchup", "loader.rb")

      extension = SketchupExtension.new("Scan To SketchUp", loader)
      extension.version = ScanToSketchUp::VERSION
      extension.creator = "ScanToSketchUp"
      extension.copyright = "2026"
      extension.description =
        "Importa paquetes .scanpkg (LiDAR iOS) y recrea pared, piso y esquina como " \
        "geometría nativa de SketchUp, conservando escala y orientación."

      Sketchup.register_extension(extension, true)
    end
    @extension_registered = true
  end
end
