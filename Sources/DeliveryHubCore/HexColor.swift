import Foundation

/// A color as red, green and blue from 0 to 1, read from "#RRGGBB".
public struct RGB: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// From "#DF0024", "DF0024" or the short "#D02"; nil for anything else.
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    public var hex: String {
        let part = { (value: Double) -> String in
            let text = String(Int((min(max(value, 0), 1) * 255).rounded()), radix: 16, uppercase: true)
            return text.count == 1 ? "0" + text : text
        }
        return "#" + part(red) + part(green) + part(blue)
    }

    public static let gray = RGB(red: 0.56, green: 0.56, blue: 0.58)

    /// How bright the eye finds it, from 0 (black) to 1 (white): WCAG's relative luminance.
    public var luminance: Double {
        let linear = { (value: Double) -> Double in
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// This color mixed with `other`: 0 is this one, 1 the other.
    public func mixed(with other: RGB, _ amount: Double) -> RGB {
        RGB(red: red + (other.red - red) * amount, green: green + (other.green - green) * amount,
            blue: blue + (other.blue - blue) * amount)
    }

    /// The color for a tag's text over a faint wash of itself: darkened until it reads on a
    /// light window, lightened until it reads on a dark one. Brand yellows are unreadable on
    /// white as they are, and brand blacks and browns vanish on a dark window.
    public func legible(onDark dark: Bool) -> RGB {
        var color = self
        let target = dark ? RGB(red: 1, green: 1, blue: 1) : RGB(red: 0, green: 0, blue: 0)
        for _ in 0..<12 {
            if dark ? color.luminance >= 0.32 : color.luminance <= 0.16 { break }
            color = color.mixed(with: target, 0.12)
        }
        return color
    }
}
