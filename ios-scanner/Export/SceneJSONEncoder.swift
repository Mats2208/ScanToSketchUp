import Foundation

/// Serializes domain models to the JSON bytes stored inside a `.scanpkg`.
/// Output must validate against the schemas in `shared/schemas/`.
public enum SceneJSONEncoder {

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return e
    }

    public static func data<T: Encodable>(_ value: T) throws -> Data {
        var data = try encoder().encode(value)
        data.append(0x0A) // trailing newline, matches the Python producer
        return data
    }

    public static func manifest(_ m: Manifest) throws -> Data { try data(m) }
    public static func scene(_ s: Scene) throws -> Data { try data(s) }
    public static func measurements(_ m: Measurements) throws -> Data { try data(m) }
}
