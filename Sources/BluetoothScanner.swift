import Foundation
import CoreBluetooth
import SwiftUI

struct BTDevice: Identifiable {
    let id: String
    var name: String?
    var rssi: Int
    var history: [Double?] = []
    var companyID: Int?
    var appleType: String?
    var services: [String] = []
    var connectable: Bool?
    var txPower: Int?
    var model: String?              // decoded from Apple's pairing broadcast
    var battery: String?
    var tracker: String?            // set when the broadcast identifies a location tracker
    var firstSeen = Date()
    var lastSeen = Date()

    /// How long this identifier has been in range. Trackers rotate identifiers, so this is a lower bound.
    var minutesNearby: Int { Int(lastSeen.timeIntervalSince(firstSeen) / 60) }

    var category: (label: String, icon: String) {
        let hay = [name ?? "", model ?? "", appleType ?? ""].joined(separator: " ").lowercased()
        func has(_ w: String...) -> Bool { w.contains { hay.contains($0) } }
        if tracker != nil { return ("Tracker", "tag.fill") }
        if has("airpods", "beats", "buds", "headphone", "wh-", "wf-", "bose", "jbl", "jabra") { return ("Headphones", "headphones") }
        if has("watch", "band", "fitbit", "garmin", "whoop") { return ("Wearable", "applewatch") }
        if services.contains("1812") || has("keyboard", "mouse", "trackpad", "mx ") { return ("Keyboard / mouse", "keyboard.fill") }
        if services.contains("180D") || services.contains("1826") { return ("Fitness sensor", "heart.fill") }
        if has("tv", "bravia", "roku", "chromecast") || appleType == "AirPlay target" { return ("TV / speaker", "tv.fill") }
        if appleType == "iBeacon" || services.contains("FEAA") { return ("Beacon", "dot.radiowaves.left.and.right") }
        if has("iphone", "pixel", "galaxy", "phone") { return ("Phone", "iphone") }
        if has("ipad", "tab") { return ("Tablet", "ipad") }
        if has("macbook", "imac", "mac") { return ("Computer", "laptopcomputer") }
        if appleType == "Handoff" || appleType == "Apple device nearby" { return ("Apple device", "apple.logo") }
        return ("Device", "dot.radiowaves.right")
    }

    var company: String? {
        guard let companyID else { return nil }
        return BTCatalog.companies[companyID] ?? String(format: "Company 0x%04X", companyID)
    }

    var title: String { name ?? model ?? tracker ?? appleType ?? company ?? "Unnamed device" }

    /// Assumes about -59 dBm at one metre, the usual BLE reference.
    var distance: Double? {
        guard rssi < 0 else { return nil }
        return pow(10, Double((txPower.map { $0 - 41 } ?? -59) - rssi) / 20)
    }
}

enum BTCatalog {
    static let companies: [Int: String] = [
        0x004C: "Apple", 0x0006: "Microsoft", 0x0075: "Samsung", 0x00E0: "Google", 0x0087: "Garmin",
        0x009E: "Bose", 0x0059: "Nordic Semiconductor", 0x000F: "Broadcom", 0x0002: "Intel",
        0x000D: "Texas Instruments", 0x038F: "Xiaomi", 0x027D: "Huawei", 0x0171: "Amazon",
        0x012D: "Sony", 0x0157: "Huami", 0x0499: "Ruuvi", 0x01DA: "Logitech", 0x00C4: "LG Electronics",
        0x001D: "Qualcomm",
    ]

    /// First byte of Apple's manufacturer payload names the Continuity message.
    static let appleTypes: [UInt8: String] = [
        0x02: "iBeacon", 0x05: "AirDrop", 0x07: "AirPods / Beats", 0x09: "AirPlay target",
        0x0A: "AirPlay source", 0x0C: "Handoff", 0x0D: "Wi-Fi settings", 0x0E: "Instant Hotspot",
        0x0F: "Nearby action", 0x10: "Apple device nearby", 0x12: "Find My",
    ]

    /// Model codes in Apple's "proximity pairing" broadcast (low byte, high byte 0x20).
    static let audioModels: [UInt8: String] = [
        0x02: "AirPods (1st gen)", 0x0F: "AirPods (2nd gen)", 0x13: "AirPods (3rd gen)", 0x0E: "AirPods Pro",
        0x14: "AirPods Pro (2nd gen)", 0x0A: "AirPods Max", 0x03: "Powerbeats3", 0x05: "BeatsX",
        0x06: "Beats Solo3", 0x0B: "Powerbeats Pro",
    ]

    /// Advertised service ids used by location trackers.
    static let trackerServices: [String: String] = [
        "FEED": "Tile tracker", "FEEC": "Tile tracker", "FD5A": "Samsung SmartTag", "FD59": "Samsung SmartTag",
        "FE33": "Chipolo tracker",
    ]

    static let services: [String: String] = [
        "180F": "Battery", "180A": "Device info", "180D": "Heart rate", "1812": "HID (keyboard / mouse)",
        "FE9F": "Google Fast Pair", "FEAA": "Eddystone beacon", "FD6F": "Exposure notification",
        "FE2C": "Google Fast Pair", "FCF1": "Google", "FD5A": "Samsung SmartTag", "FEED": "Tile",
        "1826": "Fitness machine", "181A": "Environment sensor", "FEF3": "Google Nearby",
    ]
}

@MainActor
final class BluetoothScanner: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published var devices: [BTDevice] = []
    @Published var state: CBManagerState = .unknown
    @Published var started = false

    private var central: CBCentralManager?
    private var found: [String: BTDevice] = [:]
    private var timer: Timer?

    var stateText: String {
        switch state {
        case .poweredOn: return "Scanning"
        case .poweredOff: return "Bluetooth is off"
        case .unauthorized: return "Bluetooth access denied"
        case .unsupported: return "Bluetooth unsupported"
        default: return "Starting…"
        }
    }

    /// Created lazily so the permission prompt appears only when the Bluetooth layer is opened.
    func start() {
        guard !started else { return }
        started = true
        central = CBCentralManager(delegate: self, queue: .main)
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.flush() }
        }
    }

    private func flush() {
        let now = Date()
        for (id, var d) in found {
            let age = now.timeIntervalSince(d.lastSeen)
            if age > 45 {
                found[id] = nil
                continue
            }
            d.history.append(age < 3 ? Double(d.rssi) : nil)
            if d.history.count > 60 { d.history.removeFirst() }
            found[id] = d
        }
        devices = found.values.sorted { $0.rssi > $1.rssi }
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let s = central.state
        if s == .poweredOn {
            central.scanForPeripherals(withServices: nil,
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        }
        Task { @MainActor in self.state = s }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let rssi = RSSI.intValue
        guard rssi < 0, rssi > -110 else { return }       // 127 means "unavailable"
        let id = peripheral.identifier.uuidString
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        var company: Int?
        var apple: String?
        var model: String?
        var battery: String?
        var tracker: String?
        if let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, data.count >= 2 {
            let m = [UInt8](data)
            company = Int(m[0]) | Int(m[1]) << 8
            if company == 0x004C {
                // Apple's payload is a list of (type, length, bytes) records.
                var i = 2
                while i + 1 < m.count {
                    let type = m[i], len = Int(m[i + 1])
                    let body = Array(m[min(i + 2, m.count)..<min(i + 2 + len, m.count)])
                    if apple == nil { apple = BTCatalog.appleTypes[type] }
                    if type == 0x07, body.count >= 6, body[2] == 0x20 {
                        // prefix, model (2 bytes), status, earbud levels (two nibbles), charging flags + case level
                        model = BTCatalog.audioModels[body[1]]
                        func pct(_ nibble: UInt8) -> String? { nibble <= 10 ? "\(Int(nibble) * 10)%" : nil }
                        let buds = [pct(body[4] >> 4), pct(body[4] & 0x0F)].compactMap { $0 }
                        var parts: [String] = []
                        if !buds.isEmpty { parts.append(buds.joined(separator: " / ")) }
                        if let c = pct(body[5] & 0x0F) { parts.append("case \(c)") }
                        if !parts.isEmpty { battery = parts.joined(separator: ", ") }
                    }
                    // A full-length Find My record is what an item broadcasts when its owner is not around.
                    if type == 0x12, len == 0x19 { tracker = "Find My item away from its owner" }
                    i += 2 + len
                }
            }
        }
        let uuidList = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let dataKeys = (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?.keys.map { $0 } ?? []
        let uuids = (uuidList + dataKeys).map(\.uuidString)
        if tracker == nil { tracker = uuids.compactMap { BTCatalog.trackerServices[$0] }.first }
        let connectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue
        let tx = (advertisementData[CBAdvertisementDataTxPowerLevelKey] as? NSNumber)?.intValue

        Task { @MainActor in
            var d = self.found[id] ?? BTDevice(id: id, rssi: rssi)
            // Smooth the reading: BLE RSSI jumps several dB between packets.
            d.rssi = self.found[id] == nil ? rssi : Int((Double(d.rssi) * 0.7 + Double(rssi) * 0.3).rounded())
            if let name { d.name = name }
            if let company { d.companyID = company }
            if let apple { d.appleType = apple }
            if let model { d.model = model }
            if let battery { d.battery = battery }
            if let tracker { d.tracker = tracker }
            for u in uuids where !d.services.contains(u) { d.services.append(u) }
            if let connectable { d.connectable = connectable }
            if let tx { d.txPower = tx }
            d.lastSeen = Date()
            self.found[id] = d
        }
    }
}
