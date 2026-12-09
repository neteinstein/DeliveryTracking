import AppKit
import DeliveryHubCore
import SwiftUI

/// One delivery in the menu: when it's expected, what it is, where it was bought and who
/// brings it, its PIN if it has one, and the carrier's last word. A click opens its details.
struct DeliveryRow: View {
    let delivery: Delivery
    let section: DeliverySection
    let today: DayStamp
    @EnvironmentObject private var store: DeliveryStore
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var tracking: TrackingController
    @ObservedObject private var state = MenuState.shared
    @State private var hovering = false
    @State private var confirmingDelete = false
    /// The label of the code just copied, for its checkmark.
    @State private var copied: String?

    private var carrier: Carrier? { store.catalog.carrier(delivery.carrierID) }
    private var origin: Origin? { store.catalog.origin(delivery.originID) }
    private var isExpanded: Bool { state.expanded.contains(delivery.id) }
    private var page: TrackingURLBuilder.Result {
        AppCommands.trackingPage(for: delivery, catalog: store.catalog, settings: settings)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            dateColumn
                .frame(width: 44, alignment: .trailing)
            VStack(alignment: .leading, spacing: 5) {
                summary
                if isExpanded { details }
            }
            .padding(.leading, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The carrier's color down the side, as tall as the row.
            .overlay(alignment: .leading) {
                Capsule().fill(Color(hex: carrier?.colorHex)).frame(width: 3)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(hovering || isExpanded ? Color.primary.opacity(0.055) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(alignment: .topTrailing) { trailing.padding(3) }
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .onHover { hovering = $0 }
        .onTapGesture { state.toggle(delivery.id) }
        .contextMenu { menu }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            copied = nil
        }
        .task(id: confirmingDelete) {
            guard confirmingDelete else { return }
            try? await Task.sleep(for: .seconds(4))
            confirmingDelete = false
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - The row

    /// The day it's expected (the day it came, once delivered) and its week day.
    @ViewBuilder
    private var dateColumn: some View {
        if let deliveredAt = delivery.deliveredAt {
            VStack(alignment: .trailing, spacing: 0) {
                Text(Self.weekday.string(from: deliveredAt)).font(.system(size: 10.5))
                Text(Self.dayMonth.string(from: deliveredAt)).font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
        } else if let expected = delivery.expected {
            let from = expected.from.date()
            VStack(alignment: .trailing, spacing: 0) {
                Text(Self.weekday.string(from: from))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(Self.dayMonth.string(from: from))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(section == .overdue ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                if expected.isRange {
                    Text("to \(Self.dayMonth.string(from: expected.to.date()))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        } else {
            Image(systemName: "calendar")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
                .help("No date yet")
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(delivery.displayTitle(originName: origin?.name))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(delivery.isDelivered ? .secondary : .primary)
                .lineLimit(isExpanded ? 3 : 1)
                .padding(.trailing, 22)
            if origin != nil || carrier != nil || delivery.pickupCode != nil {
                FlowLayout {
                    if let origin {
                        TagChip(text: origin.name, symbol: "bag.fill", colorHex: origin.colorHex, style: .outlined)
                    }
                    if let carrier {
                        TagChip(text: carrier.name, symbol: "shippingbox.fill", colorHex: carrier.colorHex)
                    }
                    if let code = delivery.pickupCode, !delivery.isDelivered {
                        PinChip(code: code)
                    }
                }
            }
            if let status = statusLine {
                Text(status.text)
                    .font(.system(size: 11))
                    .foregroundStyle(status.color)
                    .lineLimit(isExpanded ? 3 : 1)
            }
        }
    }

    /// The carrier's last word, or what stands in for it: why it can't be tracked, or the
    /// note typed with it.
    private var statusLine: (text: String, color: Color)? {
        if let deliveredAt = delivery.deliveredAt {
            return ("Delivered \(Self.dayMonth.string(from: deliveredAt))", .secondary)
        }
        if tracking.isOn, delivery.autoTrack, let problem = delivery.tracking?.problem {
            switch problem {
            case .needsCarrier: return ("Pick the carrier to follow it", .orange)
            case .needsPostcode: return ("Needs the destination postcode to follow it", .orange)
            case .rejected: return ("The tracking service can't follow this number", .orange)
            }
        }
        let note = delivery.notes?.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmedOrNil
        if let record = delivery.tracking, record.status != .unknown {
            var parts = [record.status.title]
            let quietDays = record.eventTime.map { Int(Date().timeIntervalSince($0) / 86_400) } ?? 0
            if record.status == .readyForPickup, let note {
                parts.append(note)
            } else if [.inTransit, .infoReceived].contains(record.status), quietDays >= 2 {
                parts.append("no update for \(quietDays) days")
            } else if let detail = record.detail?.trimmedOrNil, detail.caseInsensitiveCompare(record.status.title) != .orderedSame {
                parts.append(detail)
            } else if let place = record.location?.trimmedOrNil {
                parts.append(place)
            }
            let color: Color = record.status.isImminent ? .green : record.status == .exception ? .red : .secondary
            return (parts.joined(separator: " · "), color)
        }
        if tracking.isOn, delivery.tracking?.isRegistered(for: delivery.trackingNumber) == true {
            return (note.map { "Waiting for the first update · \($0)" } ?? "Waiting for the first update", .secondary)
        }
        return note.map { ($0, .secondary) }
    }

    /// At the row's top right: what a click does, and under the pointer the two things done
    /// most, without opening the row.
    @ViewBuilder
    private var trailing: some View {
        if hovering, !isExpanded {
            HStack(spacing: 0) {
                if case .url(let url) = page {
                    IconButton("arrow.up.right", help: "Open the \(carrier?.name ?? "tracking") page") {
                        NSWorkspace.shared.open(url)
                    }
                }
                if !delivery.isDelivered {
                    IconButton("checkmark.circle", help: "Mark as delivered") {
                        store.setDelivered(delivery.id, true)
                    }
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
        } else {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .foregroundStyle(.tertiary)
                .frame(width: 22, height: 24)
        }
    }

    // MARK: - Details

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            if let number = delivery.trackingNumber {
                codeRow("Tracking", number)
            }
            if let code = delivery.pickupCode {
                codeRow("PIN", code)
            }
            if let lastMile = delivery.tracking?.lastMileCarrier?.trimmedOrNil {
                infoRow("Last mile", [lastMile, delivery.tracking?.lastMileNumber?.trimmedOrNil].compactMap { $0 }.joined(separator: " · "))
            }
            if let postcode = delivery.postcode {
                infoRow("Postcode", postcode)
            }
            if let notes = delivery.notes {
                infoRow("Notes", notes)
            }
            if let events = delivery.tracking?.events, !events.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(events.prefix(4).enumerated()), id: \.offset) { _, event in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Circle().fill(.tertiary).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                            Text(Self.eventText(event))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 1)
            }
            if tracking.isOn, let checked = delivery.tracking?.lastCheckedAt {
                Text("Checked \(DeliveryFormatting.ago(checked, now: Date()))")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            switch page {
            case .url(let url):
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label("Open the \(carrier?.name ?? "tracking") page", systemImage: "arrow.up.right")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .pointingHandCursor()
            case .needsPostcode:
                Text("\(carrier?.name ?? "This carrier")'s page opens with the destination postcode: add it here or in Settings.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .noCode:
                EmptyView()
            }
            HStack(spacing: 6) {
                Button("Edit") { store.startEditing(delivery) }
                Button(delivery.isDelivered ? "Not delivered" : "Delivered") {
                    store.setDelivered(delivery.id, !delivery.isDelivered)
                }
                Spacer(minLength: 0)
                Button(confirmingDelete ? "Really delete?" : "Delete", role: .destructive) {
                    if confirmingDelete { delete() } else { confirmingDelete = true }
                }
            }
            .controlSize(.small)
            .padding(.top, 2)
        }
    }

    /// A code with a button that copies it; a click on the code copies it too.
    private func codeRow(_ label: String, _ value: String) -> some View {
        Button {
            Clipboard.copy(value)
            copied = label
        } label: {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 54, alignment: .leading)
                Text(value)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: copied == label ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(copied == label ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    .frame(width: 18)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .help("Copy")
        .accessibilityLabel("Copy \(label): \(value)")
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 54, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button("Edit…") { store.startEditing(delivery) }
        if case .url(let url) = page {
            Button("Open Tracking Page") { NSWorkspace.shared.open(url) }
        }
        if let number = delivery.trackingNumber {
            Button("Copy Tracking Number") { Clipboard.copy(number) }
        }
        if let code = delivery.pickupCode {
            Button("Copy PIN") { Clipboard.copy(code) }
        }
        Divider()
        Button(delivery.isDelivered ? "Mark as Not Delivered" : "Mark as Delivered") {
            store.setDelivered(delivery.id, !delivery.isDelivered)
        }
        Button("Delete", role: .destructive, action: delete)
    }

    private func delete() {
        state.expanded.remove(delivery.id)
        store.delete(delivery.id)
    }

    // MARK: - Dates

    private static let weekday = formatter("EEE")
    private static let dayMonth = formatter("d MMM")
    private static let eventTime = formatter("d MMM HH:mm")

    private static func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    private static func eventText(_ event: TrackingEvent) -> String {
        [event.time.map(eventTime.string(from:)), event.text.trimmedOrNil, event.location?.trimmedOrNil]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}
