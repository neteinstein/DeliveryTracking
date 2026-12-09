import Foundation

/// Guesses the carrier from the shape of a tracking number, or from a tracking link.
///
/// Some shapes belong to one carrier ("1Z…" is UPS). Others are shared: twelve digits could be
/// MRW, GLS or FedEx. So a guess says how sure it is, and only a sure one is picked for the
/// user; the rest are offered as suggestions.
public enum CarrierDetector {
    public enum Confidence: Int, Comparable, Sendable {
        case weak, strong
        public static func < (lhs: Confidence, rhs: Confidence) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public struct Candidate: Equatable, Sendable {
        public let carrierID: String
        public let confidence: Confidence
    }

    /// What was pasted, taken apart: the number, and the carrier when the text was a tracking
    /// link of a known carrier.
    public struct Parsed: Equatable, Sendable {
        public let code: String
        public let carrierID: String?
    }

    private struct Rule {
        let carrierID: String
        let pattern: NSRegularExpression
        let confidence: Confidence

        init(_ carrierID: String, _ pattern: String, _ confidence: Confidence) {
            self.carrierID = carrierID
            // The patterns are literals below; one that didn't compile would be a typo caught
            // by the tests.
            self.pattern = try! NSRegularExpression(pattern: pattern)
            self.confidence = confidence
        }
    }

    /// In the order suggestions are shown: within the same confidence, the carriers most
    /// likely for a buyer in Portugal first.
    private static let rules: [Rule] = [
        Rule("ups", #"^1Z[0-9A-Z]{16}$"#, .strong),
        Rule("amazon", #"^TB[ACM]\d{12}$"#, .strong),
        Rule("dhl-ecommerce", #"^(JJD|JVGL)\d{14,20}$"#, .strong),
        Rule("dhl-ecommerce", #"^GM\d{16,18}$"#, .strong),
        Rule("cainiao", #"^LP\d{12,18}([A-Z]{2})?$"#, .strong),
        Rule("yunexpress", #"^YT\d{16}$"#, .strong),
        Rule("4px", #"^4PX\d{12,14}[A-Z]{2}$"#, .strong),
        Rule("jt", #"^JT\d{13}$"#, .strong),
        Rule("sf", #"^SF\d{12,13}$"#, .strong),
        Rule("nacex", #"^\d{4}[/-]\d{7,10}$"#, .strong),
        Rule("cne", #"^3A5V\d{9}$"#, .weak),
        Rule("dpd-pt", #"^\d{14}$"#, .weak),
        Rule("correos-express", #"^\d{16}$"#, .weak),
        Rule("mrw", #"^\d{12}$"#, .weak),
        Rule("gls-pt", #"^\d{11,12}$"#, .weak),
        Rule("fedex", #"^(\d{12}|\d{15}|\d{20})$"#, .weak),
        Rule("inpost", #"^(\d{8}|\d{24})$"#, .weak),
        Rule("dhl-express", #"^\d{10}$"#, .weak),
        Rule("tnt", #"^\d{9}$"#, .weak),
        Rule("ctt-express-es", #"^\d{22}$"#, .weak),
    ]

    private static let s10 = try! NSRegularExpression(pattern: #"^[A-Z]{2}\d{9}[A-Z]{2}$"#)

    /// A known carrier's tracking pages: the host, and the query item holding the number.
    private static let hosts: [(host: String, carrierID: String, parameters: [String])] = [
        ("ctt.pt", "ctt", ["ObjectCodeInput", "objects", "SearchInput"]),
        ("dpd.pt", "dpd-pt", ["reference"]),
        ("gls-portugal.pt", "gls-pt", ["match"]),
        ("gls-group.eu", "gls-pt", ["match"]),
        ("gls-group.com", "gls-pt", ["match"]),
        ("correosexpress.com", "correos-express", ["shippingNumber", "n"]),
        ("correosexpress.pt", "correos-express", ["shippingNumber", "n"]),
        ("mrw.pt", "mrw", ["envio"]),
        ("mrw.es", "mrw", ["envio"]),
        ("inpost.pt", "inpost", ["parcelNumber"]),
        ("paack.co", "paack", ["tracking_number"]),
        ("vaspexpresso.pt", "vasp", ["search"]),
        ("dhl.com", "dhl-express", ["tracking-id", "AWB"]),
        ("ups.com", "ups", ["tracknum", "trackNums"]),
        ("fedex.com", "fedex", ["trknbr", "tracknumbers"]),
        ("tnt.com", "tnt", ["cons"]),
        ("seur.com", "seur", ["segOnlineIdentificador"]),
        ("cttexpress.com", "ctt-express-es", ["sc"]),
        ("cainiao.com", "cainiao", ["mailNoList", "mailNo"]),
        ("yuntrack.com", "yunexpress", ["id"]),
        ("yw56.com.cn", "yanwen", ["nums"]),
        ("17track.net", "", ["nums"]),
    ]

    /// A tracking number as carriers write it: capitals, no spaces, nothing around it.
    public static func normalize(_ text: String) -> String {
        text.uppercased().filter { !$0.isWhitespace }
    }

    /// Takes a pasted number or tracking link apart. A link of a known carrier gives the
    /// carrier and the number in it; any other text is taken as the number itself. A link with
    /// no number to be found gives an empty code: a web address is never a tracking number.
    public static func parse(_ text: String) -> Parsed {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("http"), let components = URLComponents(string: trimmed),
              let host = components.host?.lowercased() else {
            return Parsed(code: normalize(trimmed), carrierID: nil)
        }
        // Amazon's is in the path: track.amazon.com/tracking/TBA123456789012.
        if host == "track.amazon.com" {
            return Parsed(code: normalize(components.path.split(separator: "/").last.map(String.init) ?? ""), carrierID: "amazon")
        }
        for entry in hosts where host == entry.host || host.hasSuffix("." + entry.host) {
            // Some pages keep the number after the "#", as a query of its own.
            let fragment = components.fragment.flatMap { URLComponents(string: "?" + $0)?.queryItems } ?? []
            let items = (components.queryItems ?? []) + fragment
            let value = entry.parameters.lazy.compactMap { name in
                items.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value?.trimmedOrNil
            }.first
            return Parsed(code: value.map(normalize) ?? "", carrierID: entry.carrierID.isEmpty ? nil : entry.carrierID)
        }
        return Parsed(code: "", carrierID: nil)
    }

    /// The carriers a number could belong to, the surest first, each once.
    public static func candidates(for text: String) -> [Candidate] {
        let code = normalize(text)
        guard !code.isEmpty else { return [] }
        var found: [Candidate] = []
        if let postal = postalCandidate(code) { found.append(postal) }
        for rule in rules where matches(rule.pattern, code) && !found.contains(where: { $0.carrierID == rule.carrierID }) {
            found.append(Candidate(carrierID: rule.carrierID, confidence: rule.confidence))
        }
        // Stable: the surest first, the rules' own order within the same confidence.
        return found.enumerated().sorted { a, b in
            a.element.confidence != b.element.confidence ? a.element.confidence > b.element.confidence : a.offset < b.offset
        }.map(\.element)
    }

    /// The carrier to pick without asking: the one sure match. nil when there is none, or
    /// more than one.
    public static func best(for text: String) -> String? {
        let strong = candidates(for: text).filter { $0.confidence == .strong }
        return strong.count == 1 ? strong[0].carrierID : nil
    }

    /// Whether the text could be a tracking number at all: for offering what's on the
    /// clipboard. Eight or more letters and digits with at least four digits, and nothing else
    /// but the separators carriers use.
    public static func looksLikeTrackingNumber(_ text: String) -> Bool {
        let code = normalize(text)
        guard (8...34).contains(code.count) else { return false }
        guard code.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "/" || $0 == "-" }) else { return false }
        return code.filter(\.isNumber).count >= 4
    }

    // MARK: - Postal numbers

    /// A number in the postal services' shared format (UPU S10): two letters, eight digits, a
    /// check digit, and the two letters of the country it was posted in. Whatever the country,
    /// in Portugal it's CTT that delivers it, and CTT's page tracks it. Yanwen's own ("…YP")
    /// aside. Sure when the check digit is right.
    private static func postalCandidate(_ code: String) -> Candidate? {
        guard matches(s10, code) else { return nil }
        let confidence: Confidence = hasValidS10CheckDigit(code) ? .strong : .weak
        if code.hasSuffix("YP") { return Candidate(carrierID: "yanwen", confidence: confidence) }
        // CTT Expresso's services start with D (parcels) or E (express mail); the rest is mail.
        let expresso = code.hasSuffix("PT") && (code.hasPrefix("D") || code.hasPrefix("E"))
        return Candidate(carrierID: expresso ? "ctt-expresso" : "ctt", confidence: confidence)
    }

    /// The ninth digit of an S10 number checks the eight before it, weighted 8 6 4 2 3 5 9 7.
    public static func hasValidS10CheckDigit(_ code: String) -> Bool {
        let digits = normalize(code).dropFirst(2).prefix(9).compactMap(\.wholeNumberValue)
        guard digits.count == 9 else { return false }
        let weights = [8, 6, 4, 2, 3, 5, 9, 7]
        let sum = zip(digits, weights).reduce(0) { $0 + $1.0 * $1.1 }
        var check = 11 - sum % 11
        if check == 10 { check = 0 }
        if check == 11 { check = 5 }
        return check == digits[8]
    }

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
