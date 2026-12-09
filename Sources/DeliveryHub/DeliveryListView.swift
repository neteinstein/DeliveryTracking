import AppKit
import DeliveryHubCore
import SwiftUI

/// The deliveries by expected day: overdue first, then today, tomorrow, this week, later,
/// those without a date, and the delivered ones folded away at the end.
struct DeliveryListView: View {
    let today: DayStamp
    @EnvironmentObject private var store: DeliveryStore
    @ObservedObject private var state = MenuState.shared
    /// The rows' height, so the menu is as tall as its deliveries, up to `maxHeight`.
    @State private var contentHeight: CGFloat = 0

    /// Past this the list scrolls, so the menu stays on the screen.
    private static var maxHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 800
        return min(max(screen - 300, 220), 620)
    }

    /// The deliveries don't all fit.
    private var scrolls: Bool { contentHeight > Self.maxHeight }

    var body: some View {
        let groups = DeliveryPlanner.groups(store.deliveries, today: today)
        if groups.isEmpty {
            empty
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(groups) { group in
                        header(group, isFirst: group.id == groups.first?.id)
                        if group.section != .delivered || state.showsDelivered {
                            ForEach(group.deliveries) { delivery in
                                DeliveryRow(delivery: delivery, section: group.section, today: today)
                            }
                        }
                    }
                }
                // Room for the last row to scroll clear of the fade.
                .padding(.bottom, scrolls ? 12 : 0)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: ListHeightKey.self, value: proxy.size.height)
                })
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(max(contentHeight, 40), Self.maxHeight))
            // Fades out at the bottom while there's more below, as a hint to scroll.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    if scrolls {
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
                    }
                }
            }
            .onPreferenceChange(ListHeightKey.self) { contentHeight = $0 }
        }
    }

    @ViewBuilder
    private func header(_ group: DeliveryPlanner.Group, isFirst: Bool) -> some View {
        if group.section == .delivered {
            Button {
                state.showsDelivered.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(state.showsDelivered ? 90 : 0))
                    Text("Delivered")
                    Text("\(group.deliveries.count)").foregroundStyle(.tertiary)
                    Spacer()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 6)
            .padding(.top, isFirst ? 0 : 8)
            .padding(.bottom, 1)
        } else {
            Text(group.section.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color(for: group.section))
                .padding(.leading, 6)
                .padding(.top, isFirst ? 0 : 8)
                .padding(.bottom, 1)
        }
    }

    private func color(for section: DeliverySection) -> AnyShapeStyle {
        switch section {
        case .overdue: AnyShapeStyle(.red)
        case .today: AnyShapeStyle(Color.accentColor)
        default: AnyShapeStyle(.secondary)
        }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "shippingbox")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text("Nothing on the way")
                .font(.system(size: 13, weight: .medium))
            Text("Add a delivery with its tracking number, or just a name and the day it's expected.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add delivery") { store.startAdding() }
                .buttonStyle(PillButtonStyle())
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 20)
    }
}

private struct ListHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
