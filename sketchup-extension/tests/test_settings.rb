# frozen_string_literal: true

require_relative "test_helper"
require_relative File.join(SRC_DIR, "settings", "settings")

class TestSettings < Minitest::Test
  S = ScanToSketchUp::Settings

  def setup
    S.store = S::MemoryStore.new
  end

  def teardown
    S.reset_store!
  end

  def test_defaults
    assert_nil S.input_folder
    assert_equal "m", S.display_units
    assert_in_delta 0.05, S.dimension_tolerance_m, 1e-9
    refute S.polling_enabled?
    assert_equal 10, S.polling_interval_s
  end

  def test_input_folder_roundtrip_and_blank
    S.input_folder = "  C:/Drive/Incoming  "
    assert_equal "C:/Drive/Incoming", S.input_folder
    S.input_folder = "   "
    assert_nil S.input_folder
  end

  def test_display_units_validation
    S.display_units = "cm"
    assert_equal "cm", S.display_units
    assert_raises(ArgumentError) { S.display_units = "leagues" }
  end

  def test_tolerance_validation
    S.dimension_tolerance_m = 0.02
    assert_in_delta 0.02, S.dimension_tolerance_m, 1e-9
    assert_raises(ArgumentError) { S.dimension_tolerance_m = 0 }
    assert_raises(ArgumentError) { S.dimension_tolerance_m = -1 }
  end

  def test_polling
    S.polling_enabled = true
    assert S.polling_enabled?
    S.polling_interval_s = 30
    assert_equal 30, S.polling_interval_s
    assert_raises(ArgumentError) { S.polling_interval_s = 0 }
  end

  def test_import_registry
    refute S.imported?("/x/a.scanpkg")
    S.record_import("/x/a.scanpkg", "scan-1", "2026-06-30T00:00:00Z")
    assert S.imported?("/x/a.scanpkg")
    assert S.import_registry.key?(File.expand_path("/x/a.scanpkg"))
  end

  def test_forget_import_removes_the_record
    S.record_import("/x/a.scanpkg", "scan-1", "2026-06-30T00:00:00Z")
    assert S.imported?("/x/a.scanpkg")
    S.forget_import("/x/a.scanpkg")
    refute S.imported?("/x/a.scanpkg")
  end

  def test_forget_import_is_a_noop_when_never_recorded
    S.forget_import("/x/never.scanpkg") # must not raise
    refute S.imported?("/x/never.scanpkg")
  end

  def test_snapshot_has_all_keys
    snap = S.snapshot
    %w[input_folder cache_folder components_folder display_units
       dimension_tolerance_m polling_enabled polling_interval_s
       server_url login_email cloud_signed_in cloud_account_email].each do |k|
      assert snap.key?(k), "snapshot missing #{k}"
    end
  end

  # --- cloud settings -------------------------------------------------------

  def test_server_url_default_and_validation
    assert_nil S.server_url # no backend is compiled in; see test_no_server_is_compiled_in
    S.server_url = "https://api.example.com/"
    assert_equal "https://api.example.com", S.server_url # trailing slash stripped
    assert_raises(ArgumentError) { S.server_url = "ftp://nope" }
    assert_raises(ArgumentError) { S.server_url = "" }
  end

  # This project ships no shared backend, so a fresh install has NO server. The old
  # build compiled one in, which meant every clone pointed at one person's account.
  def test_no_server_is_compiled_in
    assert_nil S::DEFAULT_SERVER_URL,
               "the extension must not ship with a backend baked in"
    assert_nil S.server_url
    refute S.cloud_configured?
  end

  def test_cloud_configured_flips_once_a_server_is_set
    refute S.cloud_configured?
    S.server_url = "https://api.example.com"
    assert S.cloud_configured?
  end

  # A blank or whitespace value must read as "not configured" rather than as a
  # server whose URL happens to be empty.
  def test_blank_stored_server_reads_as_unconfigured
    S.store.set("cloud_server_url", "   ")
    assert_nil S.server_url
    refute S.cloud_configured?
  end

  def test_cloud_session_roundtrip_sets_email
    refute S.cloud_signed_in?
    S.cloud_session = {
      "access_token" => "tok", "refresh_token" => "ref",
      "expires_at" => "2030-01-01T00:00:00Z", "email" => "user@x.com", "user_id" => "u1"
    }
    assert S.cloud_signed_in?
    assert_equal "user@x.com", S.cloud_session["email"]
    assert_equal "user@x.com", S.login_email # set as a side effect
  end

  def test_clear_cloud_session
    S.cloud_session = { "access_token" => "tok", "email" => "u@x.com" }
    S.clear_cloud_session!
    assert_nil S.cloud_session
    refute S.cloud_signed_in?
  end

  def test_snapshot_never_leaks_tokens
    S.cloud_session = { "access_token" => "SECRET", "refresh_token" => "SECRET2", "email" => "u@x.com" }
    flat = S.snapshot.to_a.flatten.map(&:to_s).join(" ")
    refute_includes flat, "SECRET"
    assert_equal "u@x.com", S.snapshot["cloud_account_email"]
    assert S.snapshot["cloud_signed_in"]
  end

  def test_imported_scan_by_id
    refute S.imported_scan?("scan-9")
    S.record_import("/x/a.scanpkg", "scan-9", "2026-06-30T00:00:00Z")
    assert S.imported_scan?("scan-9")
    refute S.imported_scan?("other")
  end
end
