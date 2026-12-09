import AppKit
import DeliveryHubCore
import SwiftUI

/// The form for a new delivery, or for changing one. Shown in the menu in place of the list,
/// not in a sheet: the menu window closes when another window takes the keyboard. What's typed
/// is kept in the store, so going to copy a number from an email and back loses nothing.
struct DeliveryEditor: View {
    @EnvironmentObject private var store: DeliveryStore
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var tracking: TrackingController
    @FocusState private var focus: Field?

    private enum Field { case title, number, shop }
    /// The shop picker's row that asks for a new shop's name.
    private static let newShop = "\u{1}new"

    /// The form's contents. Writes are dropped once the form has closed.
    private var draft: Binding<DeliveryDraft> {
        Binding(get: { store.editor ?? DeliveryDraft() },
                set: { if store.editor != nil { store.editor = $0 } })
    }

    private var carrier: Carrier? { store.catalog.carrier(draft.wrappedValue.carrierID) }

    var body: some View {
        let current = draft.wrappedValue
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                IconButton("chevron.left", help: "Back to the list", action: cancel)
                Text(current.isNew ? "New delivery" : "Edit delivery").font(.headline)
            }
            .padding(.leading, -6)

            field("What is it") {
                TextField("Mechanical keyboard", text: draft.title)
                    .focused($focus, equals: .title)
            }

            field("Tracking number") {
                HStack(spacing: 4) {
                    TextField("Number, or the carrier's tracking link", text: trackingText)
                        .focused($focus, equals: .number)
                    Button {
                        if let text = Clipboard.text { trackingText.wrappedValue = text }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                    }
                    .help("Paste the tracking number")
                }
                trackingHint(current)
            }

            HStack(alignment: .top, spacing: 10) {
                field("Carrier") {
                    Picker("Carrier", selection: carrierSelection) {
                        Text("Not sure").tag("")
                        ForEach(Carrier.Group.allCases, id: \.self) { group in
                            let carriers = carriers(in: group, keeping: current.carrierID)
                            if !carriers.isEmpty {
                                Section(group.title) {
                                    ForEach(carriers) { Text($0.name).tag($0.id) }
                                }
                            }
                        }
                    }
                    .labelsHidden()
                }
                field("Bought from") {
                    if current.isAddingOrigin {
                        HStack(spacing: 4) {
                            TextField("Shop name", text: draft.newOriginName)
                                .focused($focus, equals: .shop)
                            Button {
                                draft.wrappedValue.isAddingOrigin = false
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .help("Pick from the list")
                        }
                    } else {
                        Picker("Bought from", selection: originSelection) {
                            Text("Not set").tag("")
                            let own = store.catalog.origins.filter(\.isCustom)
                            if !own.isEmpty {
                                Section("Your shops") {
                                    ForEach(own) { Text($0.name).tag($0.id) }
                                }
                            }
                            Section {
                                ForEach(Self.sorted(store.catalog.origins.filter { !$0.isCustom })) { Text($0.name).tag($0.id) }
                            }
                            Divider()
                            Text("New shop…").tag(Self.newShop)
                        }
                        .labelsHidden()
                    }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text("Expected")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    ChoiceChip(title: "Range", isOn: current.hasDate && current.isRange, isSmall: true) {
                        var changed = draft.wrappedValue
                        changed.isRange = !(changed.hasDate && changed.isRange)
                        changed.hasDate = true
                        if changed.isRange, changed.endDate <= changed.date {
                            changed.endDate = Calendar.current.date(byAdding: .day, value: 2, to: changed.date) ?? changed.date
                        }
                        draft.wrappedValue = changed
                    }
                    .help("Any day between two dates")
                    ChoiceChip(title: "No date yet", isOn: !current.hasDate, isSmall: true) {
                        draft.wrappedValue.hasDate.toggle()
                    }
                    .help("When you don't know yet. The carrier's estimate fills it in if live tracking is on.")
                }
                HStack(spacing: 6) {
                    Group {
                        DatePicker("From", selection: draft.date, displayedComponents: .date)
                        if current.isRange {
                            Text("to").foregroundStyle(.secondary)
                            DatePicker("To", selection: draft.endDate, in: current.date..., displayedComponents: .date)
                        }
                    }
                    .datePickerStyle(.stepperField)
                    .labelsHidden()
                    .disabled(!current.hasDate)
                    .opacity(current.hasDate ? 1 : 0.45)
                    if !(current.hasDate && current.isRange) {
                        quickDay("Today", 0)
                        quickDay("Tomorrow", 1)
                        quickDay("+1 week", 7)
                    }
                    Spacer(minLength: 0)
                }
            }

            field("Delivery or pickup PIN") {
                TextField("The code for the courier or the locker", text: draft.pickupCode)
            }

            if let carrier, carrier.linkNeedsPostcode || carrier.providerNeedsPostcode {
                field("Destination postcode") {
                    TextField(settings.defaultPostcode.trimmedOrNil.map { "\($0), from Settings" } ?? "\(carrier.name) asks for it, e.g. 1000-001",
                              text: draft.postcode)
                }
            }

            field("Pickup point or notes") {
                TextField("Locker, shop, anything to remember", text: draft.notes, axis: .vertical)
                    .lineLimit(1...3)
            }

            if tracking.isOn, current.trackingNumber.trimmedOrNil != nil {
                trackingChoice(current)
            }

            if let error = current.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(current.isNew ? "Add delivery" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 2)
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.regular)
        .defaultFocus($focus, current.isNew && current.trackingNumber.isEmpty ? .title : nil)
        .onChange(of: current.isAddingOrigin) { _, adding in
            if adding { focus = .shop }
        }
    }

    // MARK: - Pieces

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Under the tracking number: the carrier its shape gave away, or the ones it could be.
    @ViewBuilder
    private func trackingHint(_ current: DeliveryDraft) -> some View {
        let suggestions = current.suggestions(catalog: store.catalog)
        if current.trackingNumber.trimmedOrNil != nil, !current.carrierWasPicked, let carrier {
            Label("Looks like \(carrier.name)", systemImage: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.green)
        } else if !suggestions.isEmpty {
            HStack(spacing: 5) {
                Text("Could be").font(.system(size: 11)).foregroundStyle(.secondary)
                ForEach(suggestions) { suggestion in
                    Button(suggestion.name) {
                        draft.wrappedValue.carrierID = suggestion.id
                        draft.wrappedValue.carrierWasPicked = true
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
        }
    }

    /// Whether the tracking service follows this one, and what that costs.
    @ViewBuilder
    private func trackingChoice(_ current: DeliveryDraft) -> some View {
        if carrier?.linkOnly == true {
            Text("\(carrier?.name ?? "This carrier") can't be followed from here: its page opens from the list instead.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if let service = service(current) {
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Follow its status with \(service.name)", isOn: draft.autoTrack)
                    .toggleStyle(.checkbox)
                if current.autoTrack, !isRegistered(current), let quota = tracking.quota(service), !quota.isUnlimited {
                    Text(cost(quota, at: service))
                        .font(.system(size: 10.5))
                        .foregroundStyle(quota.remaining > 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        .padding(.leading, 20)
                }
            }
        }
    }

    /// The service that follows the number in the form: the one that already does, or the
    /// one a new number goes to.
    private func service(_ current: DeliveryDraft) -> TrackingService? {
        isRegistered(current) ? tracking.service(for: current.id.flatMap(store.delivery)) : tracking.registrar
    }

    /// What following one more parcel takes from the account.
    private func cost(_ quota: TrackingQuota, at service: TrackingService) -> String {
        if quota.remaining > 0 {
            return service.renewsMonthly
                ? "Uses 1 of the \(quota.remaining) left this month."
                : "Uses 1 of the \(quota.remaining) registrations left."
        }
        return service.renewsMonthly
            ? "None left this month: it's followed when the month starts over."
            : "No registrations left: it won't be followed."
    }

    /// The number in the form is the one the tracking service already follows.
    private func isRegistered(_ current: DeliveryDraft) -> Bool {
        guard let id = current.id, let record = store.delivery(id)?.tracking else { return false }
        return record.isRegistered(for: CarrierDetector.normalize(current.trackingNumber))
    }

    private func quickDay(_ title: String, _ days: Int) -> some View {
        Button(title) {
            var changed = draft.wrappedValue
            let day = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
            changed.hasDate = true
            changed.date = day
            if changed.isRange, changed.endDate <= day {
                changed.endDate = Calendar.current.date(byAdding: .day, value: 2, to: day) ?? day
            }
            draft.wrappedValue = changed
        }
        .buttonStyle(PillButtonStyle())
        .fixedSize()
    }

    // MARK: - Bindings

    /// The tracking field: a pasted link becomes its number, and the carrier follows.
    private var trackingText: Binding<String> {
        Binding(get: { draft.wrappedValue.trackingNumber },
                set: { text in
                    var changed = draft.wrappedValue
                    changed.applyTracking(text, catalog: store.catalog)
                    draft.wrappedValue = changed
                })
    }

    private var carrierSelection: Binding<String> {
        Binding(get: { carrier?.id ?? "" },
                set: { id in
                    var changed = draft.wrappedValue
                    changed.carrierID = id.isEmpty ? nil : id
                    // "Not sure" hands the choice back to the number's shape.
                    changed.carrierWasPicked = !id.isEmpty
                    draft.wrappedValue = changed
                })
    }

    private var originSelection: Binding<String> {
        Binding(get: { store.catalog.origin(draft.wrappedValue.originID)?.id ?? "" },
                set: { id in
                    var changed = draft.wrappedValue
                    if id == Self.newShop {
                        changed.isAddingOrigin = true
                    } else {
                        changed.originID = id.isEmpty ? nil : id
                    }
                    draft.wrappedValue = changed
                })
    }

    /// The group's carriers shown in the form, with the chosen one even if Settings hides it.
    private func carriers(in group: Carrier.Group, keeping chosen: String?) -> [Carrier] {
        store.catalog.carriers.filter {
            $0.group == group && (!settings.hiddenCarrierIDs.contains($0.id) || $0.id == chosen)
        }
    }

    private static func sorted(_ origins: [Origin]) -> [Origin] {
        origins.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Saving

    private func save() {
        guard var current = store.editor else { return }
        guard current.hasSomethingToSave else {
            current.error = "Give it a name, a tracking number or a shop, so you can tell it apart."
            store.editor = current
            return
        }
        let isNew = current.isNew
        store.commitEditor()
        // A parcel added as delivered long ago would vanish at once; a new one is shown.
        if isNew { MenuState.shared.showsDelivered = false }
    }

    private func cancel() {
        store.editor = nil
    }
}

/// A capsule that stays lit while its choice is on.
struct ChoiceChip: View {
    let title: String
    let isOn: Bool
    var isSmall = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: isSmall ? 10.5 : 11.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .padding(.horizontal, isSmall ? 8 : 10)
                .padding(.vertical, isSmall ? 2 : 3)
                .background(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.08)), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
