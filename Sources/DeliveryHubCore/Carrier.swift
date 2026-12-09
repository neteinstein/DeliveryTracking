import Foundation

/// A company that delivers parcels: its name, brand color, and where its parcels are tracked.
public struct Carrier: Codable, Identifiable, Hashable, Sendable {
    public enum Group: String, Codable, Sendable, CaseIterable {
        case portugal, worldwide, crossBorder, custom

        public var title: String {
            switch self {
            case .portugal: "Portugal"
            case .worldwide: "Worldwide"
            case .crossBorder: "From China (Temu, AliExpress, Shein)"
            case .custom: "Your carriers"
            }
        }
    }

    /// "ctt", or "custom:<uuid>" for one the user added.
    public var id: String
    public var name: String
    /// "#DF0024".
    public var colorHex: String
    /// The carrier's tracking page with `{code}` where the tracking number goes, and
    /// `{postcode}` where the page needs one. nil opens the universal tracker instead.
    public var trackingURL: String?
    /// The tracking service's key for this carrier; nil lets the service detect it.
    public var providerKey: Int?
    /// The tracking service only answers for this carrier with the destination postcode.
    public var providerNeedsPostcode: Bool
    /// The tracking service can't follow this carrier at all (it wants more than a postcode).
    public var linkOnly: Bool
    public var group: Group
    /// Other names it goes by, found when typing in the carrier field.
    public var aliases: [String]

    public init(id: String, name: String, colorHex: String, trackingURL: String? = nil, providerKey: Int? = nil,
                providerNeedsPostcode: Bool = false, linkOnly: Bool = false, group: Group, aliases: [String] = []) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.trackingURL = trackingURL
        self.providerKey = providerKey
        self.providerNeedsPostcode = providerNeedsPostcode
        self.linkOnly = linkOnly
        self.group = group
        self.aliases = aliases
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? "Carrier"
        colorHex = try values.decodeIfPresent(String.self, forKey: .colorHex) ?? "#8E8E93"
        trackingURL = try values.decodeIfPresent(String.self, forKey: .trackingURL)
        providerKey = try values.decodeIfPresent(Int.self, forKey: .providerKey)
        providerNeedsPostcode = try values.decodeIfPresent(Bool.self, forKey: .providerNeedsPostcode) ?? false
        linkOnly = try values.decodeIfPresent(Bool.self, forKey: .linkOnly) ?? false
        group = try values.decodeIfPresent(Group.self, forKey: .group) ?? .custom
        aliases = try values.decodeIfPresent([String].self, forKey: .aliases) ?? []
    }

    public var isCustom: Bool { id.hasPrefix(Carrier.customPrefix) }
    /// The link needs the destination postcode filled in.
    public var linkNeedsPostcode: Bool { trackingURL?.contains("{postcode}") ?? false }

    public static let customPrefix = "custom:"

    /// A carrier of the user's own, with a color picked from its name.
    public static func custom(name: String, trackingURL: String? = nil, id: UUID = UUID()) -> Carrier {
        Carrier(id: customPrefix + id.uuidString.lowercased(), name: name, colorHex: Palette.hex(for: name),
                trackingURL: trackingURL?.trimmedOrNil, group: .custom)
    }
}

/// A shop a parcel was bought from.
public struct Origin: Codable, Identifiable, Hashable, Sendable {
    /// "amazon", or "custom:<uuid>" for one the user added.
    public var id: String
    public var name: String
    public var colorHex: String

    public init(id: String, name: String, colorHex: String) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }

    public var isCustom: Bool { id.hasPrefix(Carrier.customPrefix) }

    /// A shop of the user's own, with a color picked from its name.
    public static func custom(name: String, id: UUID = UUID()) -> Origin {
        Origin(id: Carrier.customPrefix + id.uuidString.lowercased(), name: name, colorHex: Palette.hex(for: name))
    }
}

/// The carriers and shops the app knows: the built-in ones, then the user's own.
public struct Catalog: Sendable {
    public let carriers: [Carrier]
    public let origins: [Origin]
    private let carriersByID: [String: Carrier]
    private let originsByID: [String: Origin]

    /// `linkOverrides` replaces a built-in carrier's tracking link, by carrier id: carriers
    /// change their sites, and the user shouldn't have to wait for an update.
    public init(customCarriers: [Carrier] = [], customOrigins: [Origin] = [], linkOverrides: [String: String] = [:]) {
        let builtIn = BuiltInCarriers.all.map { carrier -> Carrier in
            guard let link = linkOverrides[carrier.id]?.trimmedOrNil else { return carrier }
            var changed = carrier
            changed.trackingURL = link
            return changed
        }
        carriers = builtIn + customCarriers
        origins = BuiltInOrigins.all + customOrigins
        carriersByID = Dictionary(carriers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        originsByID = Dictionary(origins.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func carrier(_ id: String?) -> Carrier? { id.flatMap { carriersByID[$0] } }
    public func origin(_ id: String?) -> Origin? { id.flatMap { originsByID[$0] } }

    /// The shop with this name, whatever its capitals, so typing "amazon" finds Amazon instead
    /// of adding a second one.
    public func origin(named name: String) -> Origin? {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return origins.first { $0.name.lowercased() == wanted }
    }

    /// The carrier with this name or alias.
    public func carrier(named name: String) -> Carrier? {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return carriers.first { $0.name.lowercased() == wanted || $0.aliases.contains { $0.lowercased() == wanted } }
    }
}

/// Colors for the user's own carriers and shops: the same name always gets the same one.
public enum Palette {
    public static let colors = [
        "#E5484D", "#F76B15", "#FFB224", "#46A758", "#12A594", "#00A2C7",
        "#0090FF", "#3E63DD", "#8E4EC6", "#D6409F", "#978365", "#8B8D98",
    ]

    /// Picked by a hash of the lowercased name. FNV-1a, not Swift's `Hasher`, which gives a
    /// different answer every launch.
    public static func hex(for name: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return colors[Int(hash % UInt64(colors.count))]
    }
}
