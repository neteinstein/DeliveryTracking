import Foundation

/// Everything the app keeps about deliveries, as saved in one file.
public struct DeliveryLibrary: Codable, Equatable, Sendable {
    /// The format this version writes. A file with a higher one comes from a newer version
    /// and is left alone.
    public static let currentSchema = 1

    public var schemaVersion: Int
    public var deliveries: [Delivery]
    public var customCarriers: [Carrier]
    public var customOrigins: [Origin]

    public init(deliveries: [Delivery] = [], customCarriers: [Carrier] = [], customOrigins: [Origin] = []) {
        schemaVersion = Self.currentSchema
        self.deliveries = deliveries
        self.customCarriers = customCarriers
        self.customOrigins = customOrigins
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        deliveries = try values.decodeIfPresent([Delivery].self, forKey: .deliveries) ?? []
        customCarriers = try values.decodeIfPresent([Carrier].self, forKey: .customCarriers) ?? []
        customOrigins = try values.decodeIfPresent([Origin].self, forKey: .customOrigins) ?? []
    }
}

/// Reads and writes the deliveries file: JSON, with a format version so a later version can
/// change the format and still read what this one wrote.
public enum DeliveryFile {
    public enum ReadError: Error, Equatable {
        /// Written by a newer version of the app. Reading it would lose what this version
        /// doesn't know about the next time it saved, so it isn't read.
        case newerVersion(Int)
        /// Not a deliveries file.
        case corrupt
    }

    public static func encode(_ library: DeliveryLibrary) throws -> Data {
        var library = library
        library.schemaVersion = DeliveryLibrary.currentSchema
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(library)
    }

    public static func decode(_ data: Data) throws -> DeliveryLibrary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // The version first, on its own: a newer file may not decode as this version's types.
        struct Header: Decodable { let schemaVersion: Int? }
        guard let header = try? decoder.decode(Header.self, from: data) else { throw ReadError.corrupt }
        if let version = header.schemaVersion, version > DeliveryLibrary.currentSchema {
            throw ReadError.newerVersion(version)
        }
        guard var library = try? decoder.decode(DeliveryLibrary.self, from: data) else { throw ReadError.corrupt }
        library.schemaVersion = DeliveryLibrary.currentSchema
        return library
    }

    /// The library in the file at `url`; an empty one when there is no file yet.
    public static func read(from url: URL) throws -> DeliveryLibrary {
        guard FileManager.default.fileExists(atPath: url.path) else { return DeliveryLibrary() }
        return try decode(try Data(contentsOf: url))
    }

    /// Writes the library in one step (never a half-written file), readable by its owner only:
    /// tracking numbers and pickup codes are in it.
    public static func write(_ library: DeliveryLibrary, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try encode(library).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
