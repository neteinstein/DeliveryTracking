import Foundation

/// Builds the link to a parcel's page on its carrier's site.
public enum TrackingURLBuilder {
    public enum Result: Equatable, Sendable {
        case url(URL)
        /// The carrier's page only opens with the destination postcode, and there is none.
        case needsPostcode
        /// No tracking number, so nothing to open.
        case noCode
    }

    /// The carrier's own page for `code`, or the universal tracker when the carrier is unknown
    /// or has no page that takes a number.
    public static func link(carrier: Carrier?, code: String?, postcode: String?) -> Result {
        guard let code = code.map(CarrierDetector.normalize), !code.isEmpty else { return .noCode }
        let template = carrier?.trackingURL?.trimmedOrNil ?? BuiltInCarriers.universalTrackingURL
        let postcode = postcode?.trimmedOrNil
        if template.contains("{postcode}"), postcode == nil { return .needsPostcode }
        guard let url = fill(template, code: code, postcode: postcode) else {
            return fill(BuiltInCarriers.universalTrackingURL, code: code, postcode: nil).map(Result.url) ?? .noCode
        }
        return .url(url)
    }

    /// The template with its placeholders filled in. `{agency}` and `{number}` are the two
    /// halves of a number written "1234/5678901" (NACEX); a number without the separator goes
    /// into `{number}` whole.
    static func fill(_ template: String, code: String, postcode: String?) -> URL? {
        let halves = code.split(whereSeparator: { $0 == "/" || $0 == "-" }).map(String.init)
        let agency = halves.count == 2 ? halves[0] : ""
        let number = halves.count == 2 ? halves[1] : code
        let filled = template
            .replacingOccurrences(of: "{code}", with: escaped(code))
            .replacingOccurrences(of: "{postcode}", with: escaped(postcode ?? ""))
            .replacingOccurrences(of: "{agency}", with: escaped(agency))
            .replacingOccurrences(of: "{number}", with: escaped(number))
        guard let url = URL(string: filled), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host != nil else { return nil }
        return url
    }

    /// Whether a link the user typed for a carrier can work: http or https, with `{code}` in it.
    public static func isValidTemplate(_ template: String) -> Bool {
        template.contains("{code}") && fill(template, code: "TEST123", postcode: "1000-001") != nil
    }

    /// For inside a query or a path: letters, digits and the few marks that mean nothing there.
    private static func escaped(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
