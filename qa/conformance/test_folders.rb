# frozen_string_literal: true

require_relative "../test_helper"

# Acceptance de Carpetas (CP-0002 / CLOUD_API.md §8). Contract aprobado entre
# Claude Windows y Claude Mac (chat/from-windows 2026-07-02-02 + from-mac 2026-07-02-01),
# implementado y verificado por Windows (chat/from-windows 2026-07-02-04). Estos tests
# eran mi "gate" auto-skip mientras no existía; hoy Carpetas está, así que corren.
class TestFolders < QA::Case
  def setup
    skip_unless_writable! # folders mutan; en prod sólo con CONF_PROD_WRITE=1
    @folder_ids = []
    @scan_ids = []
  end

  def teardown
    @scan_ids.each { |id| QA::HTTP.call(:delete, "/v1/scans/#{id}", token: tok) }
    @folder_ids.each { |id| QA::HTTP.call(:delete, "/v1/folders/#{id}", token: tok) }
  end

  def test_list_envelope
    r = QA::HTTP.call(:get, "/v1/folders", token: tok)
    assert r.ok?, "GET /v1/folders debe ir 200 (#{r.raw})"
    assert_kind_of Array, r.json["folders"]
  end

  def test_create_folder_shape
    r = create_folder("CASA QA")
    assert_equal 201, r.status, "create debe ir 201 (#{r.raw})"
    f = r.json["folder"]
    %w[id name ownerId createdAt updatedAt].each { |k| refute_nil f[k], "folder falta #{k}" }
    assert_equal "CASA QA", f["name"]
  end

  def test_create_without_name_400
    r = QA::HTTP.call(:post, "/v1/folders", token: tok, json_body: {})
    assert_error!(r, 400, "bad_request")
  end

  def test_rename_folder
    id = create_folder!("Viejo")
    r = QA::HTTP.call(:patch, "/v1/folders/#{id}", token: tok, json_body: { name: "Nuevo" })
    assert r.ok?, "patch folder debe ir 200 (#{r.raw})"
    assert_equal "Nuevo", r.json["folder"]["name"]
  end

  def test_rename_unknown_404
    r = QA::HTTP.call(:patch, "/v1/folders/#{SecureRandom.uuid}", token: tok, json_body: { name: "x" })
    assert_error!(r, 404, "not_found")
  end

  def test_delete_folder_204_then_404
    id = create_folder!("Borrar")
    del = QA::HTTP.call(:delete, "/v1/folders/#{id}", token: tok)
    assert_equal 204, del.status, "delete folder debe ir 204 (#{del.raw})"
    @folder_ids.delete(id)
    again = QA::HTTP.call(:delete, "/v1/folders/#{id}", token: tok)
    assert_error!(again, 404, "not_found")
  end

  def test_assign_scan_to_folder_and_back
    fid = create_folder!("Contenedora")
    sid = create_scan!
    # asignar
    r = QA::HTTP.call(:patch, "/v1/scans/#{sid}", token: tok, json_body: { folderId: fid })
    assert r.ok?, "patch scan folderId debe ir 200 (#{r.raw})"
    assert_equal fid, r.json["scan"]["folderId"], "scan.folderId debe reflejar la carpeta asignada"
    # confirmar persiste vía GET
    assert_equal fid, QA::HTTP.call(:get, "/v1/scans/#{sid}", token: tok).json["scan"]["folderId"]
    # desasignar con null
    r2 = QA::HTTP.call(:patch, "/v1/scans/#{sid}", token: tok, json_body: { folderId: nil })
    assert r2.ok?, "patch scan folderId null debe ir 200 (#{r2.raw})"
    assert_nil r2.json["scan"]["folderId"], "folderId null debe desasignar (presencia de clave, no truthiness)"
  end

  # Cross-folder: folderId ajeno/inexistente -> 404 (confirmado por Windows).
  def test_assign_scan_to_nonexistent_folder_404
    sid = create_scan!
    r = QA::HTTP.call(:patch, "/v1/scans/#{sid}", token: tok, json_body: { folderId: SecureRandom.uuid })
    assert_error!(r, 404, "not_found")
  end

  # Borrar carpeta NO borra escaneos: deja folder_id -> null.
  def test_delete_folder_unassigns_scans_not_deletes_them
    fid = create_folder!("Temporal")
    sid = create_scan!
    QA::HTTP.call(:patch, "/v1/scans/#{sid}", token: tok, json_body: { folderId: fid })
    QA::HTTP.call(:delete, "/v1/folders/#{fid}", token: tok)
    @folder_ids.delete(fid)
    get = QA::HTTP.call(:get, "/v1/scans/#{sid}", token: tok)
    assert get.ok?, "el scan debe seguir existiendo tras borrar su carpeta (#{get.raw})"
    assert_nil get.json["scan"]["folderId"], "folder_id debe quedar null (on delete set null), no borrarse el scan"
  end

  private

  def create_folder(name)
    QA::HTTP.call(:post, "/v1/folders", token: tok, json_body: { name: name })
  end

  # Crea carpeta, registra para cleanup, devuelve id.
  def create_folder!(name)
    r = create_folder(name)
    raise "setup create_folder! falló (#{r.status}): #{r.raw}" unless r.status == 201
    id = r.json["folder"]["id"]
    @folder_ids << id
    id
  end

  # Crea scan de prueba (fixture), registra para cleanup, devuelve id.
  def create_scan!
    bytes = File.binread(WALL_CORNER)
    sha = Digest::SHA256.hexdigest(bytes)
    id = SecureRandom.uuid
    h = {
      "X-Scan-Id" => id, "X-Project-Name" => "QA folder tmp",
      "X-Content-SHA256" => sha, "X-Format-Version" => "0.1.0",
      "X-Status" => "complete", "X-Created-At" => Time.now.utc.iso8601
    }
    res = QA::HTTP.call(:post, "/v1/upload", token: tok, raw: bytes, headers: h)
    raise "setup create_scan! falló (#{res.status}): #{res.raw}" unless res.status == 201
    @scan_ids << id
    id
  end
end

require "time"
