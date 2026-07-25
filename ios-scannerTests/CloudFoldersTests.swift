import Testing
import Foundation
@testable import ScanToSketchUp

/// Offline conformance of the Folders client models & PATCH body against CLOUD_API.md §4/§5/§8.
@Suite("Cloud folders")
struct CloudFoldersTests {

    private func decodeJSON<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: - Model decoding (plain JSONDecoder, camelCase keys)

    @Test func folderDecodesFromContractShape() throws {
        let json = """
        { "id": "f-1", "name": "CASA MATEO", "ownerId": "u-1",
          "createdAt": "2026-07-02T14:03:22Z", "updatedAt": "2026-07-02T14:03:22Z" }
        """
        let folder = try decodeJSON(CloudFolder.self, json)
        #expect(folder.id == "f-1")
        #expect(folder.name == "CASA MATEO")
        #expect(folder.ownerId == "u-1")
        // CP-0003 fields default when absent (pre-CP-0003 payload) — never a decode failure.
        #expect(folder.position == 0)
        #expect(folder.parentId == nil)
        #expect(folder.scanCount == 0)
    }

    // MARK: - CP-0003: position / parentId / scanCount

    @Test func folderDecodesCP0003Fields() throws {
        let json = """
        { "id": "f-2", "name": "SUB", "position": 1.5, "parentId": "f-1", "scanCount": 3 }
        """
        let folder = try decodeJSON(CloudFolder.self, json)
        #expect(folder.position == 1.5)
        #expect(folder.parentId == "f-1")
        #expect(folder.scanCount == 3)
    }

    @Test func folderDecodesRootParentIdAsNil() throws {
        let json = """
        { "id": "f-1", "name": "RAIZ", "position": 1, "parentId": null, "scanCount": 0 }
        """
        let folder = try decodeJSON(CloudFolder.self, json)
        #expect(folder.parentId == nil)
    }

    @Test func scanDecodesWithFolderIdPresent() throws {
        let json = """
        { "id": "s-1", "projectName": "Cocina PB", "createdAt": "2026-07-01T14:03:22Z",
          "sizeBytes": 11811, "sha256": "abc", "status": "complete", "folderId": "f-1" }
        """
        let scan = try decodeJSON(CloudScan.self, json)
        #expect(scan.folderId == "f-1")
    }

    @Test func scanDecodesWithFolderIdNull() throws {
        let json = """
        { "id": "s-2", "projectName": "Libre", "createdAt": "2026-07-01T14:03:22Z",
          "sizeBytes": 10, "sha256": "abc", "status": "draft", "folderId": null }
        """
        let scan = try decodeJSON(CloudScan.self, json)
        #expect(scan.folderId == nil)
    }

    @Test func scanDecodesWithFolderIdAbsent() throws {
        // Backwards compatible: a scan payload without the key decodes to nil.
        let json = """
        { "id": "s-3", "projectName": "Viejo", "createdAt": "2026-07-01T14:03:22Z",
          "sizeBytes": 10, "sha256": "abc", "status": "complete" }
        """
        let scan = try decodeJSON(CloudScan.self, json)
        #expect(scan.folderId == nil)
    }

    // MARK: - PATCH body (3-state folderId, "at least one field")

    @Test func patchBodyRenameOnlyOmitsFolderId() {
        let body = CloudAPIClient.scanUpdateBody(projectName: "Nuevo", folderId: .none)
        #expect(body["projectName"] as? String == "Nuevo")
        #expect(body["folderId"] == nil)                 // key absent → folder unchanged
    }

    @Test func patchBodyMoveOnlyOmitsProjectName() {
        let body = CloudAPIClient.scanUpdateBody(projectName: nil, folderId: .some("f-9"))
        #expect(body["projectName"] == nil)
        #expect(body["folderId"] as? String == "f-9")
    }

    @Test func patchBodyUnfileEmitsExplicitNull() {
        let body = CloudAPIClient.scanUpdateBody(projectName: nil, folderId: .some(nil))
        #expect(body["folderId"] is NSNull)              // JSON null → unfile
        // And it serializes to literal null, not an omitted key.
        let data = try! JSONSerialization.data(withJSONObject: body)
        let str = String(decoding: data, as: UTF8.self)
        #expect(str.contains("null"))
    }

    @Test func patchBodyRenameAndMoveCarriesBoth() {
        let body = CloudAPIClient.scanUpdateBody(projectName: "N", folderId: .some("f-1"))
        #expect(body["projectName"] as? String == "N")
        #expect(body["folderId"] as? String == "f-1")
    }

    // MARK: - CP-0003: folder PATCH body (name / position / 3-state parentId)

    @Test func folderPatchBodyRenameOnlyOmitsOthers() {
        let body = CloudAPIClient.folderUpdateBody(name: "Nuevo", position: nil, parentId: .none)
        #expect(body["name"] as? String == "Nuevo")
        #expect(body["position"] == nil)
        #expect(body["parentId"] == nil)
    }

    @Test func folderPatchBodyReorderOnlyOmitsOthers() {
        let body = CloudAPIClient.folderUpdateBody(name: nil, position: 1.5, parentId: .none)
        #expect(body["name"] == nil)
        #expect(body["position"] as? Double == 1.5)
        #expect(body["parentId"] == nil)
    }

    @Test func folderPatchBodyReparentEmitsUUID() {
        let body = CloudAPIClient.folderUpdateBody(name: nil, position: nil, parentId: .some("f-1"))
        #expect(body["parentId"] as? String == "f-1")
    }

    @Test func folderPatchBodyPromoteToRootEmitsExplicitNull() {
        let body = CloudAPIClient.folderUpdateBody(name: nil, position: nil, parentId: .some(nil))
        #expect(body["parentId"] is NSNull)
        let data = try! JSONSerialization.data(withJSONObject: body)
        #expect(String(decoding: data, as: UTF8.self).contains("null"))
    }

    @Test func folderPatchBodyCombinesAllThree() {
        let body = CloudAPIClient.folderUpdateBody(name: "N", position: 2, parentId: .some("f-9"))
        #expect(body["name"] as? String == "N")
        #expect(body["position"] as? Double == 2)
        #expect(body["parentId"] as? String == "f-9")
    }

    // MARK: - CP-0003: batch move body (`PATCH /v1/scans`, always-present `folderId`)

    @Test func moveScansBodyCarriesIdsAndFolder() {
        let body = CloudAPIClient.moveScansBody(scanIds: ["s-1", "s-2"], folderId: "f-1")
        #expect(body["scanIds"] as? [String] == ["s-1", "s-2"])
        #expect(body["folderId"] as? String == "f-1")
    }

    @Test func moveScansBodyUnfileEmitsExplicitNull() {
        let body = CloudAPIClient.moveScansBody(scanIds: ["s-1"], folderId: nil)
        #expect(body["folderId"] is NSNull)
        let data = try! JSONSerialization.data(withJSONObject: body)
        #expect(String(decoding: data, as: UTF8.self).contains("null"))
    }
}
