import Foundation

/// Fuses several RoomPlan captures into a single `CapturedRoomDTO`.
///
/// MultiRoom (WWDC23, iOS 17) lets a space larger than one room be scanned as several
/// `CapturedRoom`s and fused. When those rooms are captured in **one shared coordinate
/// frame** — i.e. the `ARSession` is kept alive between rooms (`stop(pauseARSession:
/// false)`) — their geometry already lives in the same world, so fusing is a matter of
/// concatenating elements. Apple's `StructureBuilder` additionally de-duplicates walls at
/// shared boundaries; this pure assembler is the framework-free path that runs and unit
/// tests off-device (the device adapter can hand it either per-room DTOs or a DTO already
/// built from a fused `CapturedStructure`).
///
/// Ids are namespaced per room (`r{n}_<id>`) so they stay globally unique — opening host
/// resolution and JSON emission both key on ids. A single room passes through unchanged so
/// the existing single-room pipeline (and its tests) is untouched.
public enum MultiRoomAssembler {

    public static func combine(_ rooms: [CapturedRoomDTO]) -> CapturedRoomDTO {
        // 0 or 1 rooms: nothing to fuse — return as-is (ids preserved).
        guard rooms.count > 1 else { return rooms.first ?? CapturedRoomDTO() }

        var out = CapturedRoomDTO(up: rooms.first(where: { !$0.walls.isEmpty })?.up ?? Vector3(0, 1, 0))
        for (i, room) in rooms.enumerated() {
            let prefix = "r\(i + 1)_"
            out.walls += room.walls.map { renamed($0, prefix) }
            out.floors += room.floors.map { renamed($0, prefix) }
            out.windows += room.windows.map { renamed($0, prefix) }
            out.doors += room.doors.map { renamed($0, prefix) }
            out.openings += room.openings.map { renamed($0, prefix) }
            out.objects += room.objects.map { renamed($0, prefix) }
        }
        return out
    }

    private static func renamed(_ e: CapturedRoomDTO.Element, _ prefix: String) -> CapturedRoomDTO.Element {
        var copy = e
        copy.id = prefix + e.id
        return copy
    }

    private static func renamed(_ o: CapturedRoomDTO.ObjectDTO, _ prefix: String) -> CapturedRoomDTO.ObjectDTO {
        var copy = o
        copy.id = prefix + o.id
        return copy
    }
}
