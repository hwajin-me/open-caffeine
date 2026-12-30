import AppKit
import Combine
import CoreLocation
import CoreWLAN
import Darwin
import Foundation

/// Reads the real Mac for profile conditions. Only what the profiles need is read, and
/// location is followed only while a profile has a location condition.
@MainActor
final class SystemConditionSources: NSObject, ConditionReading, ObservableObject {
    @Published private(set) var locationAccess: CLAuthorizationStatus
    @Published private(set) var lastCoordinate: ConditionContext.Coordinate?

    private let subject = PassthroughSubject<Void, Never>()
    private lazy var manager = CLLocationManager()
    private var followsLocation = false
    private var wantsLocation = false
    private var watchesDisplays = false
    private let screenChanges = Rescheduler(scheduleOnMainRunLoop)
    /// "Use Current Location" was asked for: the next fix, or `nil` on failure, goes there.
    private var pendingFix: [(ConditionContext.Coordinate?) -> Void] = []

    #if DEBUG
    private var isSample = false

    init(sampleCoordinate: ConditionContext.Coordinate) {
        isSample = true
        locationAccess = .authorizedAlways
        lastCoordinate = sampleCoordinate
        super.init()
    }
    #endif

    override init() {
        locationAccess = .notDetermined
        super.init()
        locationAccess = manager.authorizationStatus
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )
        FocusFilterState.onChange = { [weak self] in self?.subject.send() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensDidChange),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    var changes: AnyPublisher<Void, Never> { subject.eraseToAnyPublisher() }

    func prepare(_ needs: ConditionNeeds, preview: ConditionNeeds) {
        #if DEBUG
        if isSample { return }
        #endif
        // The Wi-Fi name also needs Location access since macOS 14; only a location
        // condition needs the location itself.
        if !needs.isDisjoint(with: [.location, .network]), manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        let readings = needs.union(preview)
        watchesDisplays = readings.contains(.displays)
        if !watchesDisplays { screenChanges.cancel() }
        wantsLocation = readings.contains(.location)
        updateLocation()
    }

    private func updateLocation() {
        // Opening the editor alone must never ask for access.
        let follow = wantsLocation && locationAccess == .authorizedAlways
        guard follow != followsLocation else { return }
        followsLocation = follow
        if follow {
            manager.startMonitoringSignificantLocationChanges()
        } else {
            manager.stopMonitoringSignificantLocationChanges()
            lastCoordinate = nil
        }
    }

    func read(_ needs: ConditionNeeds, device: String) -> ConditionContext {
        #if DEBUG
        if isSample {
            return ConditionContext(device: device, network: "Studio", coordinate: lastCoordinate, date: Date())
        }
        #endif
        var context = ConditionContext(device: device, date: Date(), focusProfile: FocusFilterState.profile)
        if needs.contains(.network) { context.network = currentNetwork() }
        if needs.contains(.location) { context.coordinate = lastCoordinate }
        if needs.contains(.power) {
            let snapshot = SystemBatteryProvider().snapshot()
            if snapshot.hasBattery { context.power = snapshot.power }
        }
        if needs.contains(.processes) { context.processes = RunningProcesses.names() }
        if needs.contains(.displays) { context.externalDisplay = LidMonitor.externalDisplayInUse() }
        return context
    }

    /// For the editor: the network this Mac is on, if macOS tells.
    func currentNetwork() -> String? {
        #if DEBUG
        if isSample { return "Studio" }
        #endif
        return CWWiFiClient.shared().interface()?.ssid()
    }

    func requestAccess() {
        #if DEBUG
        if isSample { return }
        #endif
        manager.requestWhenInUseAuthorization()
    }

    /// Asks for one fix, for "Use Current Location".
    func locate(_ done: @escaping (ConditionContext.Coordinate?) -> Void) {
        #if DEBUG
        if isSample { done(lastCoordinate); return }
        #endif
        pendingFix.append(done)
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.requestLocation()
    }

    /// A monitor may drop out for a moment (a dock resetting), so look again a moment
    /// later rather than switch profiles back and forth.
    @objc private func screensDidChange() {
        guard watchesDisplays else { return }
        screenChanges.after(ShutLidDisplay.settleTime) { [weak self] in
            self?.subject.send()
        }
    }

    @objc private func didWake() {
        // A Focus may have ended while asleep without the filter being told.
        FocusFilterState.refresh()
        subject.send()
    }
}

extension SystemConditionSources: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.locationAccess = status
            self.updateLocation()
            self.subject.send()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        let coordinate = ConditionContext.Coordinate(
            latitude: last.coordinate.latitude, longitude: last.coordinate.longitude
        )
        Task { @MainActor in
            if self.followsLocation { self.lastCoordinate = coordinate }
            let waiting = self.pendingFix
            self.pendingFix = []
            waiting.forEach { $0(coordinate) }
            self.subject.send()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            let waiting = self.pendingFix
            self.pendingFix = []
            waiting.forEach { $0(nil) }
        }
    }
}

/// The names of this user's running processes: the executable's file name, the name it
/// was started by (a link such as `claude`), and for a script run by an interpreter such
/// as `node`, the script's name without extension. Names are compared as they are.
enum RunningProcesses {
    private static let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby"]
    /// Executables there are macOS's or an app's own, started by their real name: their
    /// arguments, the costly part, needn't be read.
    private static let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/"]

    static func names() -> Set<String> {
        var names = Set<String>()
        for pid in pids() {
            let path = executablePath(pid)
            if let path {
                names.insert((path as NSString).lastPathComponent)
                if systemPrefixes.contains(where: path.hasPrefix) || path.contains(".app/Contents/MacOS/") {
                    continue
                }
            }
            let arguments = self.arguments(pid)
            if let first = arguments.first { names.insert((first as NSString).lastPathComponent) }
            if let first = arguments.first, interpreters.contains((first as NSString).lastPathComponent) {
                // The first argument that isn't an option is the script.
                if let script = arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) {
                    let name = (script as NSString).lastPathComponent
                    names.insert(name)
                    names.insert((name as NSString).deletingPathExtension)
                }
            }
        }
        names.remove("")
        return names
    }

    private static func pids() -> [pid_t] {
        let uid = getuid()
        let size = proc_listpids(UInt32(PROC_UID_ONLY), uid, nil, 0)
        guard size > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.size + 32)
        let filled = pids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_UID_ONLY), uid, $0.baseAddress, Int32($0.count))
        }
        guard filled > 0 else { return [] }
        return Array(pids.prefix(Int(filled) / MemoryLayout<pid_t>.size)).filter { $0 > 0 }
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// From `KERN_PROCARGS2`: the argument count, the executable path, padding, then the
    /// arguments, each ending in a zero.
    private static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        let count = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }  // the executable path
        while index < size, buffer[index] == 0 { index += 1 }  // padding
        var arguments: [String] = []
        while index < size, arguments.count < min(Int(count), 4) {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            arguments.append(String(bytes: buffer[start..<index], encoding: .utf8) ?? "")
            index += 1
        }
        return arguments
    }
}
