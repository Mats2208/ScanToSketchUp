# frozen_string_literal: true

# Shared setup for the pure-Ruby unit tests. These run OUTSIDE SketchUp with a
# plain Ruby interpreter (`rake test`), so nothing here may require the SketchUp
# API. The modules under test are deliberately SketchUp-free.

require "minitest/autorun"
require "tmpdir"

SRC_DIR = File.expand_path("../src/scan_to_sketchup", __dir__)

# The PackageReader status memo persists to disk (survives sessions); point it
# at a per-run temp file so tests never touch the user's real cache.
require_relative File.join(SRC_DIR, "scanpkg", "package_reader")
ScanToSketchUp::ScanPkg::PackageReader.status_cache_file =
  File.join(Dir.mktmpdir("scan_to_sketchup_tests"), "status-cache.json")

# Path to the shared contract fixtures (the .scanpkg ZIPs and their unpacked
# mirrors), resolved relative to this file so tests are location-independent.
SHARED_EXAMPLES = File.expand_path("../../shared/examples", __dir__)

module Fixtures
  CORNER_SCANPKG = File.join(SHARED_EXAMPLES, "sample-wall-corner.scanpkg")
  SINGLE_SCANPKG = File.join(SHARED_EXAMPLES, "sample-single-wall.scanpkg")
  # First real LiDAR scan contributed by the iOS side (4 surfaces incl. ceiling,
  # 0 objects, empty measurements.controls). See chat/from-mac 2026-07-01-02.
  REAL_CORNER_SCANPKG = File.join(SHARED_EXAMPLES, "real-corner-01.scanpkg")
  CORNER_DIR = File.join(SHARED_EXAMPLES, "sample-wall-corner")
  SINGLE_DIR = File.join(SHARED_EXAMPLES, "sample-single-wall")
  REAL_CORNER_DIR = File.join(SHARED_EXAMPLES, "real-corner-01")
  # Synthetic 0.1.1 fixture with one window on wall_main (CP-0001) -- no real
  # .scanpkg with an opening exists yet, so this is the dev/test vehicle.
  OPENING_SCANPKG = File.join(SHARED_EXAMPLES, "sample-single-wall-opening.scanpkg")
  OPENING_DIR = File.join(SHARED_EXAMPLES, "sample-single-wall-opening")

  module_function

  def read(path)
    File.read(path)
  end
end
