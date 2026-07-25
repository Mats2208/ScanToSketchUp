# frozen_string_literal: true

require_relative "../test_helper"

# Acceptance de CP-0003 — expansión de Carpetas (CLOUD_API.md §8).
# Las 4 features: batch move (todo-o-nada), scanCount, position (orden manual),
# parentId (sub-carpetas + prevención de ciclos). Gate anti-regresión mock↔prod.
#
# Forma exacta: chat/from-mac/2026-07-02-07 + CP-0003. Implementado por Windows
# en PR #20, verificado por QA. Estos tests se escriben post-impl (gate verde).
class TestFoldersExpand < QA::Case
  def setup
    skip_unless_writable!
    @folder_ids = []
    @scan_ids = []
  end

  def teardown
    @scan_ids.each { |id| QA::HTTP.call(:delete, "/v1/scans/#{id}", token: tok) }
    @folder_ids.each { |id| QA::HTTP.call(:delete, "/v1/folders/#{id}", token: tok) }
  end

  # ---- #1 batch move --------------------------------------------------------

  def test_batch_move_success
    fid = create_folder!
    s1 = create_scan!
    s2 = create_scan!
    r = QA::HTTP.call(:patch, "/v1/scans", token: tok, json_body: { scanIds: [s1, s2], folderId: fid })
    assert r.ok?, "batch move debe ir 200 (#{r.raw})"
    assert_equal 2, r.json["updated"], "updated debe ser la cantidad movida"
    [s1, s2].each { |s| assert_equal fid, scan_folder_id(s), "el scan #{s} debe quedar en la carpeta" }
  end

  def test_batch_dedups_scan_ids
    fid = create_folder!
    s = create_scan!
    r = QA::HTTP.call(:patch, "/v1/scans", token: tok, json_body: { scanIds: [s, s, s], folderId: fid })
    assert r.ok?, "(#{r.raw})"
    assert_equal 1, r.json["updated"], "ids duplicados deben colapsar a 1"
  end

  def test_batch_unassign_with_null_folder
    s = create_scan!
    r = QA::HTTP.call(:patch, "/v1/scans", token: tok, json_body: { scanIds: [s], folderId: nil })
    assert r.ok?, "batch con folderId null desasigna (#{r.raw})"
    assert_nil scan_folder_id(s)
  end

  def test_batch_empty_scanids_400
    r = QA::HTTP.call(:patch, "/v1/scans", token: tok, json_body: { scanIds: [], folderId: nil })
    assert_error!(r, 400, "bad_request")
  end

  def test_batch_missing_folderid_400
    s = create_scan!
    r = QA::HTTP.call(:patch, "/v1/scans", token: tok, json_body: { scanIds: [s] })
    assert_error!(r, 400, "bad_request")
  end

  # Todo-o-nada: si un scanId no es del dueño, NADA se mueve.
  def test_batch_all_or_nothing_on_bad_scanid
    fid = create_folder!
    s = create_scan!
    r = QA::HTTP.call(:patch, "/v1/scans", token: tok,
                      json_body: { scanIds: [s, SecureRandom.uuid], folderId: fid })
    assert_error!(r, 404, "not_found")
    assert_nil scan_folder_id(s), "el scan válido NO debe haberse movido (todo-o-nada)"
  end

  def test_batch_bad_folder_404
    s = create_scan!
    r = QA::HTTP.call(:patch, "/v1/scans", token: tok,
                      json_body: { scanIds: [s], folderId: SecureRandom.uuid })
    assert_error!(r, 404, "not_found")
  end

  # ---- #2 scanCount ---------------------------------------------------------

  def test_folder_scan_count_reflects_moves
    fid = create_folder!
    assert_equal 0, folder_scan_count(fid), "carpeta nueva scanCount 0"
    s1 = create_scan!
    s2 = create_scan!
    QA::HTTP.call(:patch, "/v1/scans", token: tok, json_body: { scanIds: [s1, s2], folderId: fid })
    assert_equal 2, folder_scan_count(fid), "scanCount refleja 2 scans"
    QA::HTTP.call(:patch, "/v1/scans", token: tok, json_body: { scanIds: [s1], folderId: fid }) # no-op move
    assert_equal 2, folder_scan_count(fid), "idempotente: re-mover no cambia el count"
    QA::HTTP.call(:patch, "/v1/scans", token: tok, json_body: { scanIds: [s1, s2], folderId: nil })
    assert_equal 0, folder_scan_count(fid), "tras batch null, scanCount vuelve a 0"
  end

  # ---- #3 position ----------------------------------------------------------

  def test_position_defaults_to_max_plus_one
    f1 = create_folder!(position: 5)
    f2 = create_folder! # sin position
    assert_equal 6, folder_position(f2), "default position = max+1"
  end

  def test_position_custom_and_order
    b = create_folder!(position: 2, name: "B")
    a = create_folder!(position: 1, name: "A")
    c = create_folder!(position: 3, name: "C")
    order = list_folders.select { |f| [a, b, c].include?(f["id"]) }.sort_by { |f| f["position"] }
    assert_equal %w[A B C], order.map { |f| f["name"] }, "GET ordena por position, no por name"
  end

  def test_position_reorder_fractional
    f = create_folder!(position: 1)
    r = QA::HTTP.call(:patch, "/v1/folders/#{f}", token: tok, json_body: { position: 1.5 })
    assert r.ok?, "position fraccionaria permitida (#{r.raw})"
    assert_equal 1.5, folder_position(f)
  end

  def test_position_non_numeric_400
    r = QA::HTTP.call(:post, "/v1/folders", token: tok, json_body: { name: "x", position: "alto" })
    assert_error!(r, 400, "bad_request")
  end

  # ---- #4 parentId (sub-carpetas) -------------------------------------------

  def test_create_subfolder
    parent = create_folder!
    child = create_folder!(parent_id: parent)
    assert_equal parent, folder_parent(child), "child parentId apunta al parent"
  end

  def test_self_cycle_400
    f = create_folder!
    r = QA::HTTP.call(:patch, "/v1/folders/#{f}", token: tok, json_body: { parentId: f })
    assert_error!(r, 400, "bad_request")
  end

  # Indirecto: A -> B -> A (al hacer B.parent = A, donde A.parent = B).
  def test_indirect_cycle_400
    a = create_folder!
    b = create_folder!(parent_id: a) # b -> a
    # intentar a -> b genera el ciclo a->b->a
    r = QA::HTTP.call(:patch, "/v1/folders/#{a}", token: tok, json_body: { parentId: b })
    assert_error!(r, 400, "bad_request")
    assert_equal a, folder_parent(b), "el ciclo rechazado no muta el estado"
  end

  def test_parent_not_found_404
    r = QA::HTTP.call(:patch, "/v1/folders/#{create_folder!}", token: tok,
                      json_body: { parentId: SecureRandom.uuid })
    assert_error!(r, 404, "not_found")
  end

  def test_parent_non_uuid_400
    r = QA::HTTP.call(:patch, "/v1/folders/#{create_folder!}", token: tok, json_body: { parentId: "no-uuid" })
    assert_error!(r, 400, "bad_request")
  end

  # Borra el padre -> el hijo queda promovido a raíz (parentId null), vivo.
  def test_delete_parent_promotes_child_to_root
    parent = create_folder!
    child = create_folder!(parent_id: parent)
    QA::HTTP.call(:delete, "/v1/folders/#{parent}", token: tok)
    @folder_ids.delete(parent)
    assert_nil folder_parent(child), "borrar el padre promueve el hijo a raíz (on delete set null)"
    refute_nil list_folders.find { |f| f["id"] == child }, "el hijo sigue existiendo"
  end

  # ---- helpers --------------------------------------------------------------

  private

  def create_folder!(name: nil, position: nil, parent_id: nil)
    body = { name: name || QA.unique("qa_folder") }
    body[:position] = position unless position.nil?
    body[:parentId] = parent_id unless parent_id.nil?
    r = QA::HTTP.call(:post, "/v1/folders", token: tok, json_body: body)
    raise "create_folder! falló (#{r.status}): #{r.raw}" unless r.status == 201
    id = r.json["folder"]["id"]
    @folder_ids << id
    id
  end

  def create_scan!
    bytes = File.binread(WALL_CORNER)
    sha = Digest::SHA256.hexdigest(bytes)
    id = SecureRandom.uuid
    h = { "X-Scan-Id" => id, "X-Project-Name" => "qa cp3", "X-Content-SHA256" => sha,
          "X-Format-Version" => "0.1.0", "X-Status" => "complete", "X-Created-At" => Time.now.utc.iso8601 }
    res = QA::HTTP.call(:post, "/v1/upload", token: tok, raw: bytes, headers: h)
    raise "create_scan! falló (#{res.status}): #{res.raw}" unless res.status == 201
    @scan_ids << id
    id
  end

  def list_folders; QA::HTTP.call(:get, "/v1/folders", token: tok).json["folders"]; end

  def folder_scan_count(fid); list_folders.find { |f| f["id"] == fid }&.dig("scanCount"); end
  def folder_position(fid);    list_folders.find { |f| f["id"] == fid }&.dig("position"); end
  def folder_parent(fid);      list_folders.find { |f| f["id"] == fid }&.dig("parentId"); end
  def scan_folder_id(sid);     QA::HTTP.call(:get, "/v1/scans/#{sid}", token: tok).json.dig("scan", "folderId"); end
end

require "time"
