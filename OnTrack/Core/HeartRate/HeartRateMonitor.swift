import Foundation
import CoreBluetooth
import Observation

/// Talks to a Bluetooth heart rate strap (Myzone MZ-1, MZ-3, MZ-Switch, or any strap that
/// sends the standard Heart Rate service) and publishes each reading.
///
/// Created lazily: Bluetooth permission is asked the first time the live screen opens,
/// never at launch. The last strap used is remembered and reconnected on its own.
/// The `bluetooth-central` background mode keeps readings coming with the screen locked.
///
/// MZ-1 and MZ-3 send to one device at a time. If the Myzone app holds the belt, this
/// app will not see it until the Myzone app lets go. The MZ-Switch sends to two.
@Observable
final class HeartRateMonitor: NSObject {
    static let shared = HeartRateMonitor()

    enum Status: Equatable {
        case idle
        case bluetoothOff
        case unauthorized
        case unsupported
        case scanning
        case connecting(name: String)
        case connected(name: String)
        /// The strap went out of range or switched off; a reconnect is pending.
        case reconnecting(name: String)
    }

    struct Strap: Identifiable, Equatable {
        let id: UUID
        let name: String
        var rssi: Int
        var isMyzone: Bool { brand == "Myzone" }
        var brand: String? { HeartRateMonitor.brand(forName: name) }
        /// "Myzone belt", "Polar strap" and so on, for the strap list.
        var kind: String {
            switch brand {
            case "Myzone": return "Myzone belt"
            case "Polar": return "Polar"
            case "Garmin": return "Garmin"
            case "Wahoo": return "Wahoo strap"
            default: return "Heart rate strap"
            }
        }
    }

    /// Guesses the maker from the advertised name. All of them send the same standard heart
    /// rate signal, so this only labels the list and the saved workout.
    /// Polar: "Polar H10 1A2B3C4D", "Polar Verity Sense". Garmin: "HRM-Pro:123456", or a watch
    /// with Broadcast Heart Rate on ("Forerunner 265"). Myzone: "MZ-3", "MZ-Switch".
    nonisolated static func brand(forName name: String) -> String? {
        let lower = name.lowercased()
        if lower.hasPrefix("mz") || lower.contains("myzone") { return "Myzone" }
        if lower.contains("polar") { return "Polar" }
        let garmin = ["garmin", "hrm", "forerunner", "fenix", "fēnix", "epix", "venu", "vivoactive", "instinct", "enduro"]
        if garmin.contains(where: lower.contains) { return "Garmin" }
        if lower.contains("tickr") || lower.contains("wahoo") { return "Wahoo" }
        return nil
    }

    private(set) var status: Status = .idle
    private(set) var straps: [Strap] = []
    private(set) var latest: HeartRateMeasurement?
    private(set) var latestAt: Date?
    private(set) var batteryLevel: Int?
    /// Bumps on every reading, so a workout can record it.
    private(set) var readingCount = 0

    var connectedName: String? {
        switch status {
        case .connected(let name), .connecting(let name), .reconnecting(let name): return name
        default: return nil
        }
    }

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    /// A reading older than this is not shown as live.
    static let staleAfter: TimeInterval = 5

    func liveBPM(now: Date = Date()) -> Int? {
        guard let latest, let latestAt, now.timeIntervalSince(latestAt) < Self.staleAfter else { return nil }
        if latest.sensorContact == false || latest.bpm == 0 { return nil }
        return latest.bpm
    }

    var hasSkinContact: Bool { latest?.sensorContact != false }

    /// Called on the main queue for every reading.
    var onReading: ((HeartRateMeasurement, Date) -> Void)?

    private static let heartRateService = CBUUID(string: "180D")
    private static let heartRateMeasurement = CBUUID(string: "2A37")
    private static let batteryService = CBUUID(string: "180F")
    private static let batteryLevelCharacteristic = CBUUID(string: "2A19")
    private static let lastStrapKey = "hr_last_strap_id"
    private static let lastStrapNameKey = "hr_last_strap_name"
    private static let restoreID = "com.blakeMatt.OnTrack.heartRate"

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var userDisconnected = false
    private var wantsScan = false

    #if DEBUG
    private var demoTimer: Timer?
    static var isDemo: Bool { UserDefaults.standard.bool(forKey: "demoHeartRate") }
    #endif

    var rememberedStrapName: String? { UserDefaults.standard.string(forKey: Self.lastStrapNameKey) }

    /// A strap has been picked once and not disconnected in settings since.
    var hasLinkedStrap: Bool {
        #if DEBUG
        if Self.isDemo { return true }
        #endif
        return UserDefaults.standard.string(forKey: Self.lastStrapKey) != nil
    }

    private override init() { super.init() }

    // MARK: - Public actions

    /// Starts Bluetooth (asking permission the first time) and reconnects the last strap.
    /// `showPowerAlert` is off for the launch-time reconnect, so a phone with Bluetooth off
    /// is not nagged on every launch; the live screen says so itself.
    func activate(showPowerAlert: Bool = true) {
        #if DEBUG
        if Self.isDemo { startDemo(); return }
        #endif
        guard central == nil else {
            if case .idle = status { reconnectRemembered() }
            return
        }
        central = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionShowPowerAlertKey: showPowerAlert,
            CBCentralManagerOptionRestoreIdentifierKey: Self.restoreID
        ])
    }

    /// Once a strap is linked, Bluetooth starts with the app and keeps a standing connection
    /// request open, so the strap connects whenever it is worn, app open or not. Called at
    /// launch (including when iOS relaunches the app in the background for the strap).
    /// Never asks for Bluetooth permission: a linked strap means it was already given.
    func autoConnectIfLinked() {
        guard hasLinkedStrap else { return }
        _ = HeartRateSession.shared   // hooks up recording before the first reading
        activate(showPowerAlert: false)
    }

    func startScan() {
        #if DEBUG
        if Self.isDemo { return }
        #endif
        wantsScan = true
        guard let central else { activate(); return }
        guard central.state == .poweredOn else { updateStatusForState(); return }
        straps = []
        // A strap another app already holds (the MZ-Switch's second channel) never advertises,
        // so ask the system for connected ones too.
        for p in central.retrieveConnectedPeripherals(withServices: [Self.heartRateService]) {
            remember(p, rssi: 0)
        }
        central.scanForPeripherals(withServices: [Self.heartRateService],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        if peripheral == nil { status = .scanning }
    }

    func stopScan() {
        wantsScan = false
        central?.stopScan()
        if case .scanning = status { status = .idle }
    }

    func connect(_ strap: Strap) {
        guard let central, let p = discovered[strap.id] else { return }
        if let current = peripheral, current.identifier != p.identifier {
            userDisconnected = true
            central.cancelPeripheralConnection(current)
        }
        userDisconnected = false
        central.stopScan()
        wantsScan = false
        peripheral = p
        p.delegate = self
        UserDefaults.standard.set(p.identifier.uuidString, forKey: Self.lastStrapKey)
        UserDefaults.standard.set(strap.name, forKey: Self.lastStrapNameKey)
        status = .connecting(name: strap.name)
        central.connect(p, options: nil)
    }

    /// Lets go of the strap (so the Myzone app can have it) and forgets it.
    func disconnect(forget: Bool = true) {
        #if DEBUG
        if Self.isDemo { stopDemo(); return }
        #endif
        userDisconnected = true
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        latest = nil
        latestAt = nil
        batteryLevel = nil
        if forget {
            UserDefaults.standard.removeObject(forKey: Self.lastStrapKey)
            UserDefaults.standard.removeObject(forKey: Self.lastStrapNameKey)
        }
        status = .idle
    }

    // MARK: - Internals

    private func reconnectRemembered() {
        guard let central, central.state == .poweredOn, peripheral == nil,
              let raw = UserDefaults.standard.string(forKey: Self.lastStrapKey),
              let id = UUID(uuidString: raw),
              let p = central.retrievePeripherals(withIdentifiers: [id]).first else {
            if wantsScan { startScan() }
            return
        }
        let name = p.name ?? rememberedStrapName ?? "Heart rate strap"
        discovered[p.identifier] = p
        peripheral = p
        p.delegate = self
        userDisconnected = false
        status = .reconnecting(name: name)
        // No timeout on purpose: it completes whenever the strap comes into range.
        central.connect(p, options: nil)
    }

    private func remember(_ p: CBPeripheral, rssi: Int) {
        discovered[p.identifier] = p
        let name = p.name ?? "Heart rate strap"
        if let i = straps.firstIndex(where: { $0.id == p.identifier }) {
            straps[i].rssi = rssi
        } else {
            straps.append(Strap(id: p.identifier, name: name, rssi: rssi))
        }
        // Myzone first, then strongest signal.
        straps.sort { ($0.brand != nil ? 1 : 0, $0.rssi) > ($1.brand != nil ? 1 : 0, $1.rssi) }
    }

    private func updateStatusForState() {
        guard let central else { return }
        switch central.state {
        case .poweredOff: status = .bluetoothOff
        case .unauthorized: status = .unauthorized
        case .unsupported: status = .unsupported
        case .poweredOn:
            if case .bluetoothOff = status { status = .idle }
            if case .unauthorized = status { status = .idle }
        default: break
        }
    }

    private func handle(_ measurement: HeartRateMeasurement) {
        let now = Date()
        latest = measurement
        latestAt = now
        readingCount &+= 1
        onReading?(measurement, now)
    }

    // MARK: - Demo (DEBUG only, for simulator pictures; writes nothing anywhere)

    #if DEBUG
    private func startDemo() {
        guard demoTimer == nil else { return }
        status = .connected(name: "MZ-Switch (demo)")
        batteryLevel = 82
        let start = Date()
        demoTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let t = Date().timeIntervalSince(start)
                let bpm = Int(128 + 28 * sin(t / 40) + Double.random(in: -3...3))
                self?.handle(HeartRateMeasurement(bpm: bpm, sensorContact: true, rrIntervals: []))
            }
        }
        demoTimer?.fire()
    }

    private func stopDemo() {
        demoTimer?.invalidate()
        demoTimer = nil
        latest = nil
        status = .idle
    }
    #endif
}

// MARK: - CBCentralManagerDelegate

extension HeartRateMonitor: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            updateStatusForState()
            guard central.state == .poweredOn else {
                latest = nil
                latestAt = nil
                return
            }
            if let peripheral, peripheral.state == .connected {
                status = .connected(name: peripheral.name ?? rememberedStrapName ?? "Heart rate strap")
                peripheral.discoverServices([Self.heartRateService, Self.batteryService])
            } else if peripheral != nil {
                peripheral = nil
                reconnectRemembered()
            } else {
                reconnectRemembered()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        MainActor.assumeIsolated {
            if let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first {
                discovered[restored.identifier] = restored
                peripheral = restored
                restored.delegate = self
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            remember(peripheral, rssi: RSSI.intValue)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            let name = peripheral.name ?? rememberedStrapName ?? "Heart rate strap"
            status = .connected(name: name)
            UserDefaults.standard.set(name, forKey: Self.lastStrapNameKey)
            peripheral.discoverServices([Self.heartRateService, Self.batteryService])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard !userDisconnected, peripheral.identifier == self.peripheral?.identifier else { return }
            status = .reconnecting(name: peripheral.name ?? rememberedStrapName ?? "Heart rate strap")
            central.connect(peripheral, options: nil)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral.identifier == self.peripheral?.identifier else { return }
            latest = nil
            latestAt = nil
            if userDisconnected {
                status = .idle
                return
            }
            // Out of range or the strap slept: wait for it to come back.
            status = .reconnecting(name: peripheral.name ?? rememberedStrapName ?? "Heart rate strap")
            central.connect(peripheral, options: nil)
        }
    }
}

// MARK: - CBPeripheralDelegate

extension HeartRateMonitor: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            for service in peripheral.services ?? [] {
                if service.uuid == Self.heartRateService {
                    peripheral.discoverCharacteristics([Self.heartRateMeasurement], for: service)
                } else if service.uuid == Self.batteryService {
                    peripheral.discoverCharacteristics([Self.batteryLevelCharacteristic], for: service)
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for characteristic in service.characteristics ?? [] {
                if characteristic.uuid == Self.heartRateMeasurement {
                    peripheral.setNotifyValue(true, for: characteristic)
                } else if characteristic.uuid == Self.batteryLevelCharacteristic {
                    peripheral.readValue(for: characteristic)
                    if characteristic.properties.contains(.notify) {
                        peripheral.setNotifyValue(true, for: characteristic)
                    }
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard let data = characteristic.value else { return }
            if characteristic.uuid == Self.heartRateMeasurement {
                if let measurement = HeartRateMeasurement.parse(data) { handle(measurement) }
            } else if characteristic.uuid == Self.batteryLevelCharacteristic, let level = data.first {
                batteryLevel = Int(level)
            }
        }
    }
}
