import AppKit
import DeliveryHubCore
import SwiftUI

extension Color {
    init(_ rgb: RGB) {
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// A carrier's or shop's color, gray when the text isn't one.
    init(hex: String?) {
        self.init(hex.flatMap(RGB.init(hex:)) ?? .gray)
    }
}

/// A small capsule naming where a parcel was bought or who brings it, in that shop's or
/// carrier's color. The text is darkened or lightened until it reads on the window.
struct TagChip: View {
    enum Style {
        /// The color as a wash behind the text: carriers.
        case tinted
        /// The color as a hairline around it: shops.
        case outlined
    }

    let text: String
    var symbol: String?
    let colorHex: String?
    var style = Style.tinted
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let base = colorHex.flatMap(RGB.init(hex:)) ?? .gray
        let ink = Color(base.legible(onDark: scheme == .dark))
        HStack(spacing: 3) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 8.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(style == .tinted ? Color(base).opacity(scheme == .dark ? 0.28 : 0.14) : .clear, in: Capsule())
        .overlay(Capsule().strokeBorder(style == .outlined ? ink.opacity(0.5) : .clear, lineWidth: 0.75))
        .accessibilityElement(children: .combine)
    }
}

/// The pickup or delivery PIN, in plain sight on the row: it's needed at the door or the
/// locker, with no time to look for it. A click copies it.
struct PinChip: View {
    let code: String
    @State private var copied = false

    var body: some View {
        Button {
            Clipboard.copy(code)
            copied = true
        } label: {
            HStack(spacing: 3) {
                Image(systemName: copied ? "checkmark" : "key.fill").font(.system(size: 8.5, weight: .semibold))
                Text(copied ? "Copied" : "PIN \(code)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.09), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .help("Copy the PIN")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.2))
            copied = false
        }
    }
}

/// Lays views out in a row and carries on in a new row when the width runs out, for tags.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// The clipboard, for codes going out and tracking numbers coming in.
@MainActor
enum Clipboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// The clipboard's text when it's short enough to be a number or a link, not a document.
    static var text: String? {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmedOrNil, text.count <= 400 else { return nil }
        return text
    }

    /// What's on the clipboard, if it's a tracking number or a carrier's tracking link.
    static var trackingText: String? {
        guard let text, !text.contains("\n") else { return nil }
        let parsed = CarrierDetector.parse(text)
        if parsed.carrierID != nil, !parsed.code.isEmpty { return text }
        return CarrierDetector.looksLikeTrackingNumber(text) ? text : nil
    }
}

/// What the menu shows that isn't part of a delivery: the rows opened for their details, and
/// whether the delivered ones are listed. Kept outside the views, which the menu makes anew
/// each time it opens.
@MainActor
final class MenuState: ObservableObject {
    static let shared = MenuState()

    @Published var expanded: Set<UUID> = []
    @Published var showsDelivered = false

    func toggle(_ id: UUID) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }
}

/// Things the menu, the right-click menu and the cards all do.
@MainActor
enum AppCommands {
    /// SwiftUI's action that opens the Settings scene, kept from a view: there's no other
    /// way to open it since macOS 14.
    static var openSettings: (() -> Void)?

    /// Opens Settings at `pane` (or where it was left) and brings it in front of other apps.
    /// A menu bar app isn't always allowed to come to the front, so the window could open
    /// behind others, or stay there if it was already open.
    static func showSettings(at pane: SettingsPane? = nil) {
        if let pane { UserDefaults.standard.set(pane.rawValue, forKey: SettingsPane.defaultsKey) }
        NSApp.activate(ignoringOtherApps: true)
        openSettings?()
        // The window exists only after the action returns.
        DispatchQueue.main.async {
            guard let window = NSApp.windows.first(where: {
                $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window"
            }) else { return }
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }

    /// Opens the menu under its icon, as a click on it would.
    static func openMenu() {
        // After whatever asked has closed (a menu), or the click goes nowhere.
        DispatchQueue.main.async {
            guard let window = NSApp.windows.first(where: isStatusItem),
                  let button = button(in: window.contentView) else { return }
            button.performClick(nil)
        }
    }

    /// The window AppKit puts a menu bar item in.
    static func isStatusItem(_ window: NSWindow) -> Bool {
        String(describing: type(of: window)).contains("StatusBarWindow")
    }

    private static func button(in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton { return button }
        return view.subviews.lazy.compactMap { button(in: $0) }.first
    }

    /// The page that follows a parcel, on its carrier's site. nil without a number, or when
    /// the carrier's page needs a postcode and there is none.
    static func trackingPage(for delivery: Delivery, catalog: Catalog, settings: SettingsStore) -> TrackingURLBuilder.Result {
        TrackingURLBuilder.link(carrier: catalog.carrier(delivery.carrierID), code: delivery.trackingNumber,
                                postcode: delivery.postcode ?? settings.defaultPostcode.trimmedOrNil)
    }
}
