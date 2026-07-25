# frozen_string_literal: true

require_relative "../test_helper"

# Conformance de /v1/scans y /v1/upload (CLOUD_API.md §4-6).
class TestScansUpload < QA::Case
  def test_list_envelope_and_scan_shape
    r = QA::HTTP.call(:get, "/v1/scans", token: tok)
    assert r.ok?
    scans = r.json["scans"]
    assert_kind_of Array, scans, "scans debe ser array"
    return if scans.empty? # prod sin datos: sólo afirmamos el envelope
    s = scans.first
    %w[id projectName createdAt updatedAt sizeBytes status ownerId storagePath formatVersion].each do |k|
      refute_nil s[k], "scan falta #{k}"
    end
    # folderId debe existir (uuid | null) tras CP-0002.
    assert s.key?("folderId"), "scan debe incluir folderId (CP-0002)"
    refute_nil s["sha256"], "scan.sha256 no debe ser nil"
  end

  def test_get_unknown_scan_404
    r = QA::HTTP.call(:get, "/v1/scans/#{SecureRandom.uuid}", token: tok)
    assert_error!(r, 404, "not_found")
  end

  # Sólo mock: el fixture sembrado aparece en el listado. (prod no siembra)
  def test_seeded_fixture_present_when_mock
    skip "sólo mock" if PROD_MODE
    r = QA::HTTP.call(:get, "/v1/scans", token: tok)
    assert(r.json["scans"].any?, "el fixture sample-wall-corner sembrado debe aparecer")
  end

  def test_upload_idempotent_by_scanid_and_cleanup
    skip_unless_writable!
    bytes = File.binread(WALL_CORNER)
    sha = Digest::SHA256.hexdigest(bytes)
    scan_id = SecureRandom.uuid
    h = {
      "X-Scan-Id" => scan_id,
      "X-Project-Name" => "QA conformance",
      "X-Content-SHA256" => sha,
      "X-Format-Version" => "0.1.0",
      "X-Status" => "complete",
      "X-Created-At" => Time.now.utc.iso8601
    }
    first = QA::HTTP.call(:post, "/v1/upload", token: tok, raw: bytes, headers: h)
    assert_equal 201, first.status, "upload debe ir 201 (#{first.raw})"
    assert_equal scan_id, first.json["scan"]["id"]
    # Idempotente: re-subir el mismo scanId no duplica (upsert).
    second = QA::HTTP.call(:post, "/v1/upload", token: tok, raw: bytes, headers: h)
    assert_equal 201, second.status
    list = QA::HTTP.call(:get, "/v1/scans", token: tok).json["scans"]
    assert_equal 1, list.count { |s| s["id"] == scan_id }, "no debe duplicar al re-subir"
  ensure
    QA::HTTP.call(:delete, "/v1/scans/#{scan_id}", token: tok) if defined?(scan_id) && scan_id
  end

  def test_upload_checksum_mismatch
    skip_unless_writable!
    bytes = File.binread(WALL_CORNER)
    h = {
      "X-Scan-Id" => SecureRandom.uuid, "X-Project-Name" => "bad",
      "X-Content-SHA256" => Digest::SHA256.hexdigest("otros bytes"),
      "X-Format-Version" => "0.1.0", "X-Status" => "complete",
      "X-Created-At" => Time.now.utc.iso8601
    }
    r = QA::HTTP.call(:post, "/v1/upload", token: tok, raw: bytes, headers: h)
    assert_error!(r, 422, "checksum_mismatch")
  end

  def test_upload_missing_scan_id
    skip_unless_writable!
    bytes = File.binread(WALL_CORNER)
    h = { "X-Project-Name" => "x", "X-Content-SHA256" => Digest::SHA256.hexdigest(bytes) }
    r = QA::HTTP.call(:post, "/v1/upload", token: tok, raw: bytes, headers: h)
    assert_error!(r, 400, "bad_request")
  end

  def test_patch_rename_and_cleanup
    skip_unless_writable!
    id = create_scan
    r = QA::HTTP.call(:patch, "/v1/scans/#{id}", token: tok, json_body: { projectName: "Renombrado QA" })
    assert r.ok?, "patch rename debe ir 200 (#{r.raw})"
    assert_equal "Renombrado QA", r.json["scan"]["projectName"]
  ensure
    QA::HTTP.call(:delete, "/v1/scans/#{id}", token: tok) if defined?(id) && id
  end

  def test_patch_requires_name_or_folderid
    skip_unless_writable!
    id = create_scan
    r = QA::HTTP.call(:patch, "/v1/scans/#{id}", token: tok, json_body: {}) # ni name ni folderId
    assert_error!(r, 400, "bad_request")
  ensure
    QA::HTTP.call(:delete, "/v1/scans/#{id}", token: tok) if defined?(id) && id
  end

  def test_delete_unknown_404
    r = QA::HTTP.call(:delete, "/v1/scans/#{SecureRandom.uuid}", token: tok)
    assert_error!(r, 404, "not_found")
  end

  private

  # Crea un scan de prueba (vía upload del fixture) y devuelve su id. El caller
  # debe borrarlo en su `ensure`.
  def create_scan
    bytes = File.binread(WALL_CORNER)
    sha = Digest::SHA256.hexdigest(bytes)
    id = SecureRandom.uuid
    h = {
      "X-Scan-Id" => id, "X-Project-Name" => "QA tmp",
      "X-Content-SHA256" => sha, "X-Format-Version" => "0.1.0",
      "X-Status" => "complete", "X-Created-At" => Time.now.utc.iso8601
    }
    res = QA::HTTP.call(:post, "/v1/upload", token: tok, raw: bytes, headers: h)
    raise "setup create_scan falló (#{res.status}): #{res.raw}" unless res.status == 201
    id
  end
end

require "time" # para iso8601
