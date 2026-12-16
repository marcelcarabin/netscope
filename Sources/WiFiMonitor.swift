import Foundation
import CoreWLAN
import CoreLocation
import SwiftUI

enum Band: String, CaseIterable, Identifiable {
    case g2 = "2.4 GHz"
    case g5 = "5 GHz"
    case g6 = "6 GHz"
    case unknown = "—"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .g2: return Theme.amber
        case .g5: return Theme.cyan
        case .g6: return Theme.violet
        case .unknown: return Theme.dim
        }
    }

    init(_ b: CWChannelBand) {
        switch b {
        case .band2GHz: self = .g2
        case .band5GHz: self = .g5
        case .band6GHz: self = .g6
        default: self = .unknown
        }
    }

    func frequencyMHz(channel: Int) -> Int {
        switch self {
        case .g2: return channel == 14 ? 2484 : 2407 + 5 * channel
        case .g5: return 5000 + 5 * channel
        case .g6: return 5950 + 5 * channel
        case .unknown: return 0
        }
    }
}

struct WiFiLink {
    var ifName = "en0"
    var powerOn = false
    var ssid: String?
    var bssid: String?
    var rssi = 0
    var noise = 0
    var txRate = 0.0
    var txPower = 0
    var channel = 0
    var band = Band.unknown
    var width = 0
    var phy = "—"
    var security = "—"
    var country: String?
    var mac: String?
    var mode = "—"

    var connected: Bool { powerOn && channel != 0 && rssi != 0 }
    var snr: Int { rssi - noise }
}

struct WiFiNetwork: Identifiable {
    let id: String
    var ssid: String?
    var bssid: String?
    var rssi: Int
    var noise: Int
    var channel: Int
    var band: Band
    var width: Int
    var security: String
    var securityLevel: Int          // 0 open, 1 legacy, 2 WPA2, 3 WPA3
    var phyModes: [String]
    var generation: String?
    var beaconInterval: Int
    var country: String?
    var ibss: Bool
    var stations: Int?
    var utilization: Double?
    var wps = false
    var dot11k = false
    var dot11r = false
    var dot11v = false
    var vendor: String?
    var firstSeen = Date()
    var lastSeen = Date()
    var history: [Double?] = []
    var isCurrent = false
    var isMine = false               // same SSID as the connected network

    var name: String { ssid?.isEmpty == false ? ssid! : "Hidden network" }
    var frequency: Int { band.frequencyMHz(channel: channel) }

    /// Free-space path loss estimate. Walls make the real distance shorter.
    var distance: Double? {
        let f = Double(frequency)
        guard f > 0, rssi < 0 else { return nil }
        return pow(10, (27.55 - 20 * log10(f) + Double(abs(rssi))) / 20)
    }

    var securityColor: Color {
        switch securityLevel {
        case 0: return Theme.red
        case 1: return Theme.amber
        case 3: return Theme.mint
        default: return Theme.dim
        }
    }
}

enum WiFiNames {
    static func phy(_ m: CWPHYMode) -> String {
        switch m.rawValue {
        case 1: return "802.11a"
        case 2: return "802.11b"
        case 3: return "802.11g"
        case 4: return "802.11n (Wi-Fi 4)"
        case 5: return "802.11ac (Wi-Fi 5)"
        case 6: return "802.11ax (Wi-Fi 6)"
        case 7: return "802.11be (Wi-Fi 7)"
        default: return "—"
        }
    }

    static func security(_ s: CWSecurity) -> (String, Int) {
        switch s.rawValue {
        case 0: return ("Open", 0)
        case 1: return ("WEP", 1)
        case 2: return ("WPA Personal", 1)
        case 3: return ("WPA/WPA2 Personal", 1)
        case 4: return ("WPA2 Personal", 2)
        case 5: return ("Personal", 2)
        case 6: return ("Dynamic WEP", 1)
        case 7: return ("WPA Enterprise", 1)
        case 8: return ("WPA/WPA2 Enterprise", 1)
        case 9: return ("WPA2 Enterprise", 2)
        case 10: return ("Enterprise", 2)
        case 11: return ("WPA3 Personal", 3)
        case 12: return ("WPA3 Enterprise", 3)
        case 13: return ("WPA2/WPA3 Personal", 3)
        case 14: return ("Enhanced Open (OWE)", 2)
        case 15: return ("OWE Transition", 1)
        default: return ("Unknown", 2)
        }
    }

    static func width(_ w: CWChannelWidth) -> Int {
        switch w {
        case .width20MHz: return 20
        case .width40MHz: return 40
        case .width80MHz: return 80
        case .width160MHz: return 160
        default: return w.rawValue == 5 ? 320 : 20
        }
    }
}

/// One entry in the connection log.
struct WiFiEvent: Codable, Identifiable {
    enum Kind: String, Codable { case connected, disconnected, roamed, channel, weak, recovered, power }
    var id = UUID()
    var date = Date()
    var kind: Kind
    var text: String

    var icon: String {
        switch kind {
        case .connected: return "wifi"
        case .disconnected: return "wifi.slash"
        case .roamed: return "arrow.left.arrow.right"
        case .channel: return "dial.medium"
        case .weak: return "arrow.down.right"
        case .recovered: return "arrow.up.right"
        case .power: return "power"
        }
    }

    var color: Color {
        switch kind {
        case .connected, .recovered: return Theme.mint
        case .disconnected: return Theme.red
        case .weak: return Theme.amber
        default: return Theme.cyan
        }
    }
}

/// Running average of how busy one channel has been.
struct ChannelStat: Codable {
    var sum = 0.0                   // summed interference, in mW
    var samples = 0
    var mean: Double { samples == 0 ? 0 : sum / Double(samples) }
}

struct ChannelHistory: Codable {
    var since = Date()
    var stats: [String: ChannelStat] = [:]      // key "2.4 GHz:6"
}

@MainActor
final class WiFiMonitor: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var events: [WiFiEvent] = Store.load("events.json", as: [WiFiEvent].self) ?? []
    @Published var channelHistory = Store.load("channels.json", as: ChannelHistory.self) ?? ChannelHistory()
    /// One row per scan: when it ran and the signal of every network it saw.
    @Published var timeline: [(date: Date, rssi: [String: Int])] = []
    private(set) var timelineNames: [String: String] = [:]
    private var previous: WiFiLink?
    private var weakSince: Date?
    private var isWeak = false
    private var scanCount = 0

    @Published var link = WiFiLink()
    @Published var rssiHistory: [Double?] = []
    @Published var noiseHistory: [Double?] = []
    @Published var rateHistory: [Double?] = []
    @Published var networks: [WiFiNetwork] = []
    @Published var scanning = false
    @Published var lastScan: Date?
    @Published var scanError: String?
    @Published var locationStatus: CLAuthorizationStatus = .notDetermined

    private let client = CWWiFiClient.shared()
    private let location = CLLocationManager()
    private var known: [String: WiFiNetwork] = [:]
    private var timer: Timer?
    private var scanTask: Task<Void, Never>?

    var ifName: String { client.interface()?.interfaceName ?? "en0" }
    var locationGranted: Bool { locationStatus == .authorizedAlways || locationStatus == .authorized }

    func start() {
        location.delegate = self
        locationStatus = location.authorizationStatus
        if locationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        refreshLink()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshLink() }
        }
        scanTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.scan()
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
    }

    func requestLocation() {
        if locationStatus == .notDetermined {
            location.requestWhenInUseAuthorization()
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.locationStatus = status
            self.refreshLink()
            await self.scan()
        }
    }

    private func refreshLink() {
        guard let iface = client.interface() else {
            link = WiFiLink()
            return
        }
        var l = WiFiLink()
        l.ifName = iface.interfaceName ?? "en0"
        l.powerOn = iface.powerOn()
        l.ssid = iface.ssid()
        l.bssid = iface.bssid().map(MAC.normalize)
        l.rssi = iface.rssiValue()
        l.noise = iface.noiseMeasurement()
        l.txRate = iface.transmitRate()
        l.txPower = iface.transmitPower()
        if let ch = iface.wlanChannel() {
            l.channel = ch.channelNumber
            l.band = Band(ch.channelBand)
            l.width = WiFiNames.width(ch.channelWidth)
        }
        l.phy = WiFiNames.phy(iface.activePHYMode())
        l.security = WiFiNames.security(iface.security()).0
        l.country = iface.countryCode()
        l.mac = iface.hardwareAddress().map(MAC.normalize)
        switch iface.interfaceMode() {
        case .station: l.mode = "Station"
        case .hostAP: l.mode = "Access point"
        case .IBSS: l.mode = "Ad-hoc"
        default: l.mode = "—"
        }
        logChanges(from: previous, to: l)
        previous = l
        link = l

        func push(_ arr: inout [Double?], _ v: Double?) {
            arr.append(v)
            if arr.count > 90 { arr.removeFirst(arr.count - 90) }
        }
        push(&rssiHistory, l.connected ? Double(l.rssi) : nil)
        push(&noiseHistory, l.connected ? Double(l.noise) : nil)
        push(&rateHistory, l.connected ? l.txRate : nil)
    }

    private func log(_ kind: WiFiEvent.Kind, _ text: String) {
        events.insert(WiFiEvent(kind: kind, text: text), at: 0)
        if events.count > 400 { events.removeLast(events.count - 400) }
        Store.save(events, "events.json")
    }

    func clearEvents() {
        events = []
        Store.save(events, "events.json")
    }

    private func logChanges(from old: WiFiLink?, to new: WiFiLink) {
        guard let old else { return }
        let name = new.ssid ?? "Wi-Fi"
        if old.powerOn != new.powerOn { log(.power, new.powerOn ? "Wi-Fi turned on" : "Wi-Fi turned off") }
        if !old.connected && new.connected {
            log(.connected, "Connected to \(name) on channel \(new.channel) (\(new.band.rawValue)), \(new.rssi) dBm")
        } else if old.connected && !new.connected {
            log(.disconnected, "Disconnected from \(old.ssid ?? "Wi-Fi") (last signal \(old.rssi) dBm)")
            isWeak = false
            weakSince = nil
        } else if old.connected && new.connected {
            if let a = old.bssid, let b = new.bssid, a != b {
                log(.roamed, "Moved to another access point: \(a) → \(b), channel \(old.channel) → \(new.channel), now \(new.rssi) dBm")
            } else if old.channel != new.channel {
                log(.channel, "Channel changed \(old.channel) → \(new.channel) (\(new.band.rawValue), \(new.width) MHz)")
            }
            // A drop counts once it has lasted five seconds; recovery needs a clear margin.
            if new.rssi <= -78 {
                if weakSince == nil { weakSince = Date() }
                if !isWeak, let since = weakSince, Date().timeIntervalSince(since) >= 5 {
                    isWeak = true
                    log(.weak, "Signal dropped to \(new.rssi) dBm")
                }
            } else {
                weakSince = nil
                if isWeak, new.rssi >= -72 {
                    isWeak = false
                    log(.recovered, "Signal recovered to \(new.rssi) dBm")
                }
            }
        }
    }

    func resetChannelHistory() {
        channelHistory = ChannelHistory()
        Store.save(channelHistory, "channels.json")
    }

    /// Feeds one scan into the long-running channel statistics and the timeline.
    private func record(_ nets: [WiFiNetwork]) {
        for band in [Band.g2, .g5] where nets.contains(where: { $0.band == band }) {
            for ch in SpectrumView.candidates(band) {
                var st = channelHistory.stats["\(band.rawValue):\(ch)"] ?? ChannelStat()
                st.sum += SpectrumView.load(nets, band: band, channel: ch)
                st.samples += 1
                channelHistory.stats["\(band.rawValue):\(ch)"] = st
            }
        }
        scanCount += 1
        if scanCount % 6 == 0 { Store.save(channelHistory, "channels.json") }

        var row: [String: Int] = [:]
        for n in nets where Date().timeIntervalSince(n.lastSeen) < 2 {
            row[n.id] = n.rssi
            timelineNames[n.id] = n.name
        }
        timeline.append((Date(), row))
        if timeline.count > 500 { timeline.removeFirst(timeline.count - 500) }
    }

    func scan() async {
        guard !scanning, let iface = client.interface(), iface.powerOn() else { return }
        scanning = true
        let result: Result<[WiFiNetwork], Error> = await Task.detached(priority: .utility) {
            do {
                let found = try iface.scanForNetworks(withName: nil)
                return .success(found.enumerated().map { WiFiMonitor.convert($1, index: $0) })
            } catch {
                return .failure(error)
            }
        }.value
        scanning = false
        switch result {
        case .failure(let e):
            scanError = e.localizedDescription
        case .success(let found):
            scanError = nil
            merge(found)
            lastScan = Date()
        }
    }

    private func merge(_ found: [WiFiNetwork]) {
        let now = Date()
        var seen = Set<String>()
        for var n in found {
            seen.insert(n.id)
            if let old = known[n.id] {
                n.firstSeen = old.firstSeen
                n.history = old.history
            }
            n.history.append(Double(n.rssi))
            if n.history.count > 60 { n.history.removeFirst() }
            n.lastSeen = now
            known[n.id] = n
        }
        // A missed beacon leaves a gap; drop networks unseen for a minute.
        for (id, var n) in known where !seen.contains(id) {
            if now.timeIntervalSince(n.lastSeen) > 60 {
                known[id] = nil
            } else {
                n.history.append(nil)
                if n.history.count > 60 { n.history.removeFirst() }
                known[id] = n
            }
        }
        let currentBSSID = link.bssid
        let currentSSID = link.ssid
        networks = known.values.map { n in
            var n = n
            n.isCurrent = currentBSSID != nil && n.bssid == currentBSSID
            n.isMine = n.isCurrent || (currentSSID != nil && n.ssid == currentSSID)
            return n
        }.sorted { $0.rssi > $1.rssi }
        record(networks)
    }

    // MARK: Conversion (runs off the main thread)

    nonisolated static func convert(_ n: CWNetwork, index: Int) -> WiFiNetwork {
        let bssid = n.bssid.map(MAC.normalize)
        let ch = n.wlanChannel
        let band = ch.map { Band($0.channelBand) } ?? .unknown
        let channel = ch?.channelNumber ?? 0

        var secName = "Unknown"
        var secLevel = 2
        // Fallback only: `supportsSecurity` answers yes to several types at once, so the
        // beacon's own security element (parsed below) wins whenever it is present.
        for raw in [0, 1, 3, 8, 2, 7, 13, 11, 12, 4, 9, 14, 15, 6] {
            if let s = CWSecurity(rawValue: raw), n.supportsSecurity(s) {
                (secName, secLevel) = WiFiNames.security(s)
                break
            }
        }

        var modes: [String] = []
        for raw in 1...7 {
            if let m = CWPHYMode(rawValue: raw), n.supportsPHYMode(m) {
                modes.append(WiFiNames.phy(m).components(separatedBy: " ").first ?? "")
            }
        }

        // Without Location access macOS hides SSID and BSSID, so fall back to a positional id.
        let id = bssid ?? "anon-\(channel)-\(index)"
        var net = WiFiNetwork(
            id: id, ssid: n.ssid, bssid: bssid,
            rssi: n.rssiValue, noise: n.noiseMeasurement,
            channel: channel, band: band,
            width: ch.map { WiFiNames.width($0.channelWidth) } ?? 20,
            security: secName, securityLevel: secLevel,
            phyModes: modes, generation: nil,
            beaconInterval: n.beaconInterval,
            country: n.countryCode, ibss: n.ibss)

        if let bssid { net.vendor = OUI.shared.vendor(mac: bssid) }
        if let ie = n.informationElementData { parseIE(ie, into: &net) }
        if net.generation == nil {
            if modes.contains("802.11be") { net.generation = "Wi-Fi 7" }
            else if modes.contains("802.11ax") { net.generation = band == .g6 ? "Wi-Fi 6E" : "Wi-Fi 6" }
            else if modes.contains("802.11ac") { net.generation = "Wi-Fi 5" }
            else if modes.contains("802.11n") { net.generation = "Wi-Fi 4" }
        }
        return net
    }

    /// Walks the beacon's 802.11 information elements (id, length, payload).
    nonisolated static func parseIE(_ data: Data, into net: inout WiFiNetwork) {
        let b = [UInt8](data)
        var i = 0
        var ht = false, vht = false, he = false, eht = false
        var akms = Set<UInt8>()         // RSN key-management suites (00-0F-AC:n)
        var hasRSN = false, wpa1 = false, wpa1Enterprise = false
        while i + 2 <= b.count {
            let id = b[i]
            let len = Int(b[i + 1])
            let start = i + 2
            guard start + len <= b.count else { break }
            let body = b[start..<(start + len)]
            let p = Array(body)
            switch id {
            case 7 where p.count >= 2:
                if net.country == nil, let cc = String(bytes: p[0..<2], encoding: .ascii) { net.country = cc }
            case 11 where p.count >= 3:
                net.stations = Int(p[0]) | (Int(p[1]) << 8)
                net.utilization = Double(p[2]) / 255
            case 45: ht = true
            case 48 where p.count >= 8:
                // RSN: version, group cipher, pairwise list, then the key-management list.
                hasRSN = true
                let pairwise = Int(p[6]) | Int(p[7]) << 8
                let akmAt = 8 + pairwise * 4
                if p.count >= akmAt + 2 {
                    let n = Int(p[akmAt]) | Int(p[akmAt + 1]) << 8
                    for k in 0..<n {
                        let o = akmAt + 2 + k * 4
                        guard p.count >= o + 4 else { break }
                        if p[o] == 0x00, p[o + 1] == 0x0F, p[o + 2] == 0xAC { akms.insert(p[o + 3]) }
                    }
                }
            case 54: net.dot11r = true
            case 70: net.dot11k = true
            case 127 where p.count >= 3:
                if p[2] & 0x08 != 0 { net.dot11v = true }
            case 191: vht = true
            case 221 where p.count >= 4:
                if p[0] == 0x00, p[1] == 0x50, p[2] == 0xF2, p[3] == 0x04 { net.wps = true }
                if p[0] == 0x00, p[1] == 0x50, p[2] == 0xF2, p[3] == 0x01 {       // original WPA
                    wpa1 = true
                    // Same layout as RSN after the 4-byte vendor prefix; the last suite byte 1 means 802.1X.
                    if p.count >= 14 {
                        let pairwise = Int(p[10]) | Int(p[11]) << 8
                        let o = 12 + pairwise * 4 + 2
                        if p.count >= o + 4, p[o + 3] == 1 { wpa1Enterprise = true }
                    }
                }
            case 255 where p.count >= 1:
                if p[0] == 35 { he = true }
                if p[0] == 108 { eht = true }
            default: break
            }
            i = start + len
        }
        let sae = akms.contains(8) || akms.contains(9)
        let psk = akms.contains(2) || akms.contains(6)
        let eap = akms.contains(1) || akms.contains(5)
        let eap192 = akms.contains(12) || akms.contains(13)
        if hasRSN {
            if sae && psk { (net.security, net.securityLevel) = ("WPA2/WPA3 Personal", 3) }
            else if sae { (net.security, net.securityLevel) = ("WPA3 Personal", 3) }
            else if eap192 { (net.security, net.securityLevel) = ("WPA3 Enterprise", 3) }
            else if eap { (net.security, net.securityLevel) = (wpa1 ? "WPA/WPA2 Enterprise" : "WPA2 Enterprise", wpa1 ? 1 : 2) }
            else if psk { (net.security, net.securityLevel) = (wpa1 ? "WPA/WPA2 Personal" : "WPA2 Personal", wpa1 ? 1 : 2) }
            else if akms.contains(18) { (net.security, net.securityLevel) = ("Enhanced Open (OWE)", 2) }
        } else if wpa1 {
            (net.security, net.securityLevel) = (wpa1Enterprise ? "WPA Enterprise" : "WPA Personal", 1)
        }
        if eht { net.generation = "Wi-Fi 7" }
        else if he { net.generation = net.band == .g6 ? "Wi-Fi 6E" : "Wi-Fi 6" }
        else if vht { net.generation = "Wi-Fi 5" }
        else if ht { net.generation = "Wi-Fi 4" }
    }
}
