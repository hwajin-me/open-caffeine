import CoreLocation
import SwiftUI

/// One condition of a profile, in the profile editor.
struct ConditionEditor: View {
    @Binding var condition: ProfileCondition
    let holdsNow: Bool
    let profile: String
    let thisMac: String
    let otherMacs: [SyncDevice]
    @ObservedObject var sources: SystemConditionSources
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            detail
        }
        .padding(.vertical, 4)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(holdsNow ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 8, height: 8)
                .accessibilityLabel(holdsNow ? "Holds now" : "Doesn't hold now")
            Label(
                condition.rule.kind?.title ?? "Unknown",
                systemImage: condition.rule.kind?.systemImage ?? "questionmark"
            )
            .fontWeight(.medium)
            Spacer()
            Picker("Condition", selection: $condition.negated) {
                Text("is").tag(false)
                Text("is not").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove condition")
        }
    }

    @ViewBuilder private var detail: some View {
        switch condition.rule {
        case .wifi(let networks):
            ListField(prompt: "Network names, separated by commas", list: binding(networks, \.networks) {
                .wifi(networks: $0)
            })
            HStack {
                Button("Add Current Network") {
                    if let network = sources.currentNetwork(), !networks.contains(network) {
                        condition.rule = .wifi(networks: networks + [network])
                    }
                }
                Spacer()
            }
            locationNotice(reason: "macOS shows Wi-Fi names only to apps with Location access.")
        case .location(let area):
            LocationFields(area: binding(area, \.area) { .location($0) }, sources: sources)
            locationNotice(reason: "Open Caffeine needs Location access to know where this Mac is.")
        case .device(let ids):
            DeviceList(ids: binding(ids, \.deviceIDs) { .device(ids: $0) }, thisMac: thisMac, otherMacs: otherMacs)
        case .power(let rule):
            PowerFields(rule: binding(rule, \.powerRule) { .power($0) })
        case .process(let names):
            ListField(prompt: "Process names, separated by commas", list: binding(names, \.processNames) {
                .process(names: $0)
            })
            HStack {
                Menu("Add Agent") {
                    ForEach(ProfileText.agentPresets, id: \.process) { preset in
                        Button("\(preset.title) — \(preset.process)") {
                            if !names.contains(preset.process) {
                                condition.rule = .process(names: names + [preset.process])
                            }
                        }
                    }
                }
                .fixedSize()
                Spacer()
            }
            caption("Holds while any of them runs under your account. Names match exactly: "
                + "“claude” is Claude Code, not the Claude app.")
        case .schedule(let window):
            ScheduleFields(window: binding(window, \.window) { .schedule($0) })
        case .focus:
            caption("Holds while a Focus is on whose Open Caffeine filter picks this profile. Add the "
                + "filter in System Settings › Focus › (a Focus) › Focus Filters.")
            HStack {
                Button("Open Focus Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Spacer()
            }
        case .externalDisplay:
            caption("Holds while a monitor or AirPlay screen is in use. Sidecar and displays that exist only "
                + "in software don't count. Use “is not” for when this Mac is on its own.")
        case .unknown:
            caption("Made by a newer version of Open Caffeine. It never holds here.")
        }
    }

    /// Reads the rule as it is now, not as it was when the view was made: two changes in
    /// a row would otherwise undo the first.
    private func binding<Value>(
        _ initial: Value, _ part: KeyPath<ProfileRule, Value?>, _ make: @escaping (Value) -> ProfileRule
    ) -> Binding<Value> {
        let condition = $condition
        return Binding(
            get: { condition.wrappedValue.rule[keyPath: part] ?? initial },
            set: { condition.wrappedValue.rule = make($0) }
        )
    }

    @ViewBuilder private func locationNotice(reason: String) -> some View {
        switch sources.locationAccess {
        case .denied, .restricted:
            SettingsNotice(text: reason) {
                Button("Open Location Services…") {
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"
                    ) {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        case .notDetermined:
            SettingsNotice(text: reason, isProblem: false) {
                Button("Allow…") { sources.requestAccess() }
            }
        default:
            EmptyView()
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.macSubheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A list typed as text. Keeps what is being typed, such as a trailing comma, until it
/// means something else.
private struct ListField: View {
    let prompt: String
    @Binding var list: [String]
    @State private var text = ""

    var body: some View {
        TextField(prompt, text: $text, prompt: Text(prompt))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .onAppear { text = ProfileText.text(list) }
            .onChange(of: text) { _, new in
                let parsed = ProfileText.list(new)
                if parsed != list { list = parsed }
            }
            .onChange(of: list) { _, new in
                if ProfileText.list(text) != new { text = ProfileText.text(new) }
            }
    }
}

private struct LocationFields: View {
    @Binding var area: LocationArea
    @ObservedObject var sources: SystemConditionSources
    @State private var locating = false

    var body: some View {
        TextField("Place name", text: $area.name, prompt: Text("Place name, e.g. Office"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
        HStack {
            TextField("Latitude", value: $area.latitude, format: .number.precision(.fractionLength(0...6)))
            TextField("Longitude", value: $area.longitude, format: .number.precision(.fractionLength(0...6)))
        }
        .textFieldStyle(.roundedBorder)
        HStack {
            Stepper(value: $area.radiusMeters, in: LocationArea.radiusRange, step: 50) {
                Text("Within \(area.radiusMeters) m")
            }
            Spacer()
            Button(locating ? "Locating…" : "Use Current Location") {
                locating = true
                sources.locate { here in
                    locating = false
                    guard let here else { return }
                    var moved = area
                    moved.latitude = here.latitude
                    moved.longitude = here.longitude
                    area = moved
                }
            }
            .disabled(locating)
        }
    }
}

private struct DeviceList: View {
    @Binding var ids: [String]
    let thisMac: String
    let otherMacs: [SyncDevice]

    var body: some View {
        toggle("This Mac", id: thisMac)
        ForEach(otherMacs) { toggle($0.name, id: $0.id) }
        ForEach(ids.filter { id in id != thisMac && !otherMacs.contains { $0.id == id } }, id: \.self) {
            toggle("Mac not syncing now (\($0))", id: $0)
        }
        if otherMacs.isEmpty {
            Text("Turn on iCloud sync in General to list your other Macs here.")
                .font(.macSubheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func toggle(_ title: String, id: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { ids.contains(id) },
            set: { isOn in ids = isOn ? ids + [id] : ids.filter { $0 != id } }
        ))
        .toggleStyle(.checkbox)
    }
}

private struct PowerFields: View {
    @Binding var rule: PowerRule

    private enum Kind: Hashable { case battery, adapter, below, atLeast }

    var body: some View {
        Picker("When", selection: kind) {
            Text("On battery").tag(Kind.battery)
            Text("On power adapter").tag(Kind.adapter)
            Text("Battery below").tag(Kind.below)
            Text("Battery at or above").tag(Kind.atLeast)
        }
        if let percent {
            Stepper(value: percent, in: 5...100, step: 5) { Text("\(percent.wrappedValue)%") }
        }
    }

    private var kind: Binding<Kind> {
        Binding(
            get: {
                switch rule {
                case .onBattery: return .battery
                case .onPowerAdapter: return .adapter
                case .below: return .below
                case .atLeast: return .atLeast
                }
            },
            set: { kind in
                switch kind {
                case .battery: rule = .onBattery
                case .adapter: rule = .onPowerAdapter
                case .below: rule = .below(percent: 20)
                case .atLeast: rule = .atLeast(percent: 80)
                }
            }
        )
    }

    private var percent: Binding<Int>? {
        switch rule {
        case .below(let value): return Binding(get: { value }, set: { rule = .below(percent: $0) })
        case .atLeast(let value): return Binding(get: { value }, set: { rule = .atLeast(percent: $0) })
        case .onBattery, .onPowerAdapter: return nil
        }
    }
}

private struct ScheduleFields: View {
    @Binding var window: ScheduleWindow

    var body: some View {
        HStack(spacing: 4) {
            // Monday first.
            ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                DayButton(day: day, isOn: window.weekdays.contains(day)) {
                    if window.weekdays.contains(day) {
                        window.weekdays.remove(day)
                    } else {
                        window.weekdays.insert(day)
                    }
                }
            }
        }
        HStack {
            DatePicker("From", selection: time(\.startMinute), displayedComponents: .hourAndMinute)
            DatePicker("To", selection: time(\.endMinute), displayedComponents: .hourAndMinute)
        }
        if let note {
            Text(note).font(.macSubheadline).foregroundStyle(.secondary)
        }
    }

    private var note: String? {
        if window.startMinute == window.endMinute { return "The whole day." }
        return window.endMinute < window.startMinute ? "Runs past midnight." : nil
    }

    private func time(_ path: WritableKeyPath<ScheduleWindow, Int>) -> Binding<Date> {
        Binding(
            // By hour and minute, not seconds since midnight, which differ on a day the
            // clocks change.
            get: {
                let minute = window[keyPath: path]
                return Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date())
                    ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                window[keyPath: path] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}

/// A day of the week that is on or off. Drawn by hand: a button-style toggle shows no
/// difference in a window that isn't key.
private struct DayButton: View {
    let day: Int
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                .fontWeight(isOn ? .semibold : .regular)
                .frame(width: 26, height: 22)
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .background(isOn ? Color.accentColor : Color.secondary.opacity(0.18),
                            in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

#if DEBUG
#Preview("Matching and inactive rules") {
    @Previewable @State var rules = SettingsSamples.conditions
    @Previewable @StateObject var sources = SystemConditionSources(
        sampleCoordinate: .init(latitude: 37.5665, longitude: 126.978)
    )
    Form {
        ForEach($rules) { $rule in
            ConditionEditor(condition: $rule, holdsNow: rule.rule.kind == .wifi,
                            profile: "Studio", thisMac: "studio",
                            otherMacs: [SyncDevice(id: "travel", name: "Travel Mac", profile: "Travel")],
                            sources: sources) { rules.removeAll { $0.id == rule.id } }
        }
    }
    .formStyle(.grouped)
    .frame(width: 520, height: 640)
}
#endif
