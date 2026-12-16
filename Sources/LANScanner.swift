import Foundation
import SwiftUI

struct BonjourService: Identifiable, Hashable {
    var id: String { "\(type)|\(name)|\(port)" }
    let type: String
    let name: String
    let port: Int
    let host: String?
    let txt: [String: String]

    var prettyType: String { BonjourCatalog.names[type] ?? type }
}

enum DeviceKind: String {
    case router = "Router"
    case thisMac = "This Mac"
    case computer = "Computer"
    case phone = "Phone"
    case tablet = "Tablet"
    case tv = "TV / Streamer"
    case speaker = "Speaker"
    case printer = "Printer"
    case nas = "Storage"
    case console = "Game console"
    case iot = "Smart home"
    case camera = "Camera"
    case watch = "Watch"
    case unknown = "Device"

    var icon: String {
        switch self {
        case .router: return "wifi.router.fill"
        case .thisMac: return "laptopcomputer"
        case .computer: return "desktopcomputer"
        case .phone: return "iphone"
        case .tablet: return "ipad"
        case .tv: return "tv.fill"
        case .speaker: return "hifispeaker.fill"
        case .printer: return "printer.fill"
        case .nas: return "externaldrive.fill.badge.wifi"
        case .console: return "gamecontroller.fill"
        case .iot: return "lightbulb.fill"
        case .camera: return "video.fill"
        case .watch: return "applewatch"
        case .unknown: return "questionmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .router: return Theme.mint
        case .thisMac: return Theme.cyan
        case .unknown: return Theme.dim
        case .iot, .camera: return Theme.amber
        case .tv, .speaker, .console: return Theme.violet
        default: return Theme.cyan
        }
    }
}

struct LANDevice: Identifiable {
    var id: String { ip }
    let ip: String
    var mac: String                 // empty when it cannot be learned (see LANScanner)
    var vendor: String?
    var ttl: Int?                   // IP time-to-live of its ping reply, a hint at the operating system
    var netbiosName: String?
    var upnp: UPnPInfo?
    var hostname: String?
    var services: [BonjourService] = []
    var rtt: Double?
    var isGateway = false
    var isSelf = false
    var online = true
    var firstSeen = Date()
    var lastSeen = Date()
    var openPorts: [Int]?
    var portScanning = false
    var customName: String?         // set by the user, remembered across launches
    var trusted = false
    var isNew = false               // first seen during this session, on a network already known

    var randomizedMAC: Bool { !mac.isEmpty && MAC.isRandomized(mac) }

    /// Operating-system family guessed from the reply's starting TTL (64, 128 or 255).
    var systemGuess: String? {
        guard let ttl else { return nil }
        switch ttl {
        case 33...64: return "Apple, Linux or Android"
        case 65...128: return "Windows"
        case 129...255: return "Network equipment or embedded"
        default: return nil
        }
    }

    var bonjourName: String? {
        // Prefer a human-set name over a service instance id.
        let preferred = ["_companion-link._tcp.", "_airplay._tcp.", "_googlecast._tcp.", "_device-info._tcp.",
                         "_smb._tcp.", "_ipp._tcp.", "_hap._tcp.", "_sonos._tcp."]
        for t in preferred {
            if let s = services.first(where: { $0.type == t }) {
                if t == "_googlecast._tcp.", let fn = s.txt["fn"], !fn.isEmpty { return fn }
                return s.name
            }
        }
        return nil
    }

    var model: String? {
        for s in services {
            for key in ["model", "md", "rpMd", "am", "ty", "usb_MDL"] {
                if let v = s.txt[key], !v.isEmpty { return v }
            }
        }
        return upnp?.model
    }

    var shortHost: String? {
        guard let h = hostname else { return nil }
        let trimmed = h.hasSuffix(".") ? String(h.dropLast()) : h
        return trimmed.components(separatedBy: ".").first
    }

    var name: String {
        if let customName, !customName.isEmpty { return customName }
        if isSelf, let h = hostname { return h }
        return detectedName
    }

    /// The name the device gives itself, ignoring any name the user set.
    var detectedName: String {
        if isSelf, let h = hostname { return h }
        return bonjourName ?? upnp?.friendlyName ?? shortHost ?? netbiosName
            ?? (isGateway ? "Router" : nil) ?? vendor ?? upnp?.manufacturer ?? ip
    }

    var kind: DeviceKind {
        if isSelf { return .thisMac }
        if isGateway { return .router }
        let types = Set(services.map(\.type))
        let hay = [name, model ?? "", vendor ?? "", hostname ?? "", upnp?.manufacturer ?? "", upnp?.server ?? "",
                   upnp?.deviceType ?? ""].joined(separator: " ").lowercased()
        func has(_ words: String...) -> Bool { words.contains { hay.contains($0) } }

        if has("appletv", "apple tv", "chromecast", "fire tv", "firetv", "roku", "bravia", "shield", "mediarenderer") { return .tv }
        if has("homepod", "audioaccessory", "sonos", "speaker", "echo") { return .speaker }
        if has("iphone") { return .phone }
        if has("ipad") { return .tablet }
        if has("watch") { return .watch }
        if has("macbook", "imac", "mac mini", "macmini", "mac studio", "macpro", "mac pro") { return .computer }
        if types.contains("_ipp._tcp.") || types.contains("_ipps._tcp.") || types.contains("_printer._tcp.")
            || types.contains("_pdl-datastream._tcp.") || has("printer", "laserjet", "officejet") { return .printer }
        if has("synology", "qnap", "nas", "diskstation") { return .nas }
        if has("playstation", "sony interactive", "nintendo", "xbox") { return .console }
        if has("camera", "hikvision", "dahua", "reolink", "ring ") { return .camera }
        if types.contains("_googlecast._tcp.") || types.contains("_androidtvremote2._tcp.")
            || types.contains("_mediaremotetv._tcp.") || has("samsung", "lg electronics", "tcl", "hisense", "vizio") && has("tv") { return .tv }
        if types.contains("_spotify-connect._tcp.") || types.contains("_raop._tcp.") && !types.contains("_smb._tcp.") { return .speaker }
        if types.contains("_hap._tcp.") || types.contains("_matter._tcp.") || types.contains("_esphomelib._tcp.")
            || types.contains("_hue._tcp.")
            || has("espressif", "tuya", "shelly", "philips lighting", "signify", "ikea", "xiaomi", "aqara", "sonoff", "tp-link") { return .iot }
        if types.contains("_ssh._tcp.") || types.contains("_smb._tcp.") || types.contains("_afpovertcp._tcp.")
            || types.contains("_rfb._tcp.") || types.contains("_workstation._tcp.") { return .computer }
        if types.contains("_companion-link._tcp.") { return .phone }
        if has("internetgatewaydevice", "wfadevice", "router", "access point") { return .router }
        if netbiosName != nil || ttl.map({ $0 > 64 && $0 <= 128 }) == true { return .computer }
        return .unknown
    }

    var ipNumber: UInt32 { LANScanner.ipToInt(ip) ?? .max }
}

/// A device remembered between launches.
struct KnownDevice: Codable {
    var key: String                 // MAC address, or "ip:<address>" when the MAC is unknown
    var customName: String?
    var trusted = false
    var firstSeen: Date
    var lastSeen: Date
    var name: String
    var ip: String
    var mac: String
    var vendor: String?
}

/// What a device says about itself in its UPnP description.
struct UPnPInfo: Equatable {
    var friendlyName: String?
    var manufacturer: String?
    var model: String?
    var deviceType: String?
    var server: String?
    var location: String?
}

enum BonjourCatalog {
    static let names: [String: String] = [
        "_airplay._tcp.": "AirPlay", "_raop._tcp.": "AirPlay audio", "_googlecast._tcp.": "Google Cast",
        "_hap._tcp.": "HomeKit", "_homekit._tcp.": "HomeKit", "_ipp._tcp.": "Printing (IPP)",
        "_ipps._tcp.": "Printing (IPPS)", "_printer._tcp.": "Printing (LPD)", "_pdl-datastream._tcp.": "Printing (raw)",
        "_smb._tcp.": "File sharing (SMB)", "_afpovertcp._tcp.": "File sharing (AFP)", "_ssh._tcp.": "SSH",
        "_sftp-ssh._tcp.": "SFTP", "_http._tcp.": "Web server", "_https._tcp.": "Web server (TLS)",
        "_companion-link._tcp.": "Apple Continuity", "_device-info._tcp.": "Device info",
        "_spotify-connect._tcp.": "Spotify Connect", "_sonos._tcp.": "Sonos", "_rfb._tcp.": "Screen sharing (VNC)",
        "_sleep-proxy._udp.": "Sleep proxy", "_matter._tcp.": "Matter", "_matterc._udp.": "Matter commissioning",
        "_meshcop._udp.": "Thread border router", "_homeassistant._tcp.": "Home Assistant",
        "_esphomelib._tcp.": "ESPHome", "_scanner._tcp.": "Scanner", "_uscan._tcp.": "Scanner (eSCL)",
        "_daap._tcp.": "Music sharing", "_mediaremotetv._tcp.": "Apple TV remote",
        "_androidtvremote2._tcp.": "Android TV remote", "_amzn-wplay._tcp.": "Amazon Fire",
        "_hue._tcp.": "Philips Hue", "_mqtt._tcp.": "MQTT", "_workstation._tcp.": "Workstation",
        "_nvstream._tcp.": "GameStream", "_apple-mobdev2._tcp.": "iOS Wi-Fi sync", "_touch-able._tcp.": "Remote control",
        "_airdrop._tcp.": "AirDrop", "_miio._udp.": "Xiaomi Mi Home",
    ]
    static var types: [String] { names.keys.sorted() }
}

enum PortCatalog {
    static let names: [Int: String] = [
        21: "FTP", 22: "SSH", 23: "Telnet", 53: "DNS", 80: "HTTP", 88: "Kerberos", 139: "NetBIOS", 443: "HTTPS",
        445: "SMB", 515: "LPD", 548: "AFP", 554: "RTSP", 631: "IPP", 1883: "MQTT", 3000: "Dev server",
        3389: "RDP", 5000: "AirPlay / UPnP", 5900: "VNC", 7000: "AirPlay", 8008: "Cast", 8009: "Cast",
        8080: "HTTP alt", 8123: "Home Assistant", 8443: "HTTPS alt", 9100: "Printer", 32400: "Plex",
        49152: "UPnP", 62078: "iOS sync",
    ]
    static var ports: [Int] { names.keys.sorted() }
}

// MARK: - Bonjour

/// Browses a fixed list of service types and resolves each instance to an IPv4 address.
final class BonjourBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    var onResolve: ((String, BonjourService) -> Void)?
    private var browsers: [NetServiceBrowser] = []
    private var pending: [NetService] = []

    func start() {
        guard browsers.isEmpty else { return }
        for type in BonjourCatalog.types {
            let b = NetServiceBrowser()
            b.delegate = self
            b.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(b)
        }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        pending.append(service)
        service.resolve(withTimeout: 6)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        defer { pending.removeAll { $0 === sender } }
        var txt: [String: String] = [:]
        if let data = sender.txtRecordData() {
            for (k, v) in NetService.dictionary(fromTXTRecord: data) {
                if let s = String(data: v, encoding: .utf8), !s.isEmpty { txt[k] = s }
            }
        }
        let svc = BonjourService(type: sender.type, name: sender.name, port: sender.port,
                                 host: sender.hostName, txt: txt)
        for data in sender.addresses ?? [] {
            let ip: String? = data.withUnsafeBytes { raw -> String? in
                guard let base = raw.baseAddress,
                      Int32(base.assumingMemoryBound(to: sockaddr.self).pointee.sa_family) == AF_INET else { return nil }
                var addr = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                return inet_ntop(AF_INET, &addr, &buf, socklen_t(buf.count)) != nil ? String(cString: buf) : nil
            }
            if let ip { onResolve?(ip, svc) }
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        pending.removeAll { $0 === sender }
    }
}

// MARK: - Scanner

/// Finds the devices on the local subnet.
///
/// Hosts are found by ICMP echo plus a TCP probe for the ones that ignore ping. What each one is
/// comes from Bonjour, UPnP, NetBIOS and reverse DNS. MAC addresses are a best effort: recent
/// macOS hands apps an empty ARP table, so they appear only where the system or NetBIOS gives them.
@MainActor
final class LANScanner: ObservableObject {
    @Published var devices: [LANDevice] = []
    @Published var scanning = false
    @Published var lastScan: Date?
    @Published var subnet = "—"
    @Published var blocked = false
    @Published var macsHidden = false
    @Published var helperInstalled = ARPHelper.isInstalled
    @Published var helperError: String?

    private var registry: [String: KnownDevice] = [:]
    private var registryWasEmpty = true
    /// On the very first run everything found in the first ten minutes counts as already known.
    private var learningUntil = Date.distantPast
    private var scansDone = 0

    private var byIP: [String: LANDevice] = [:]
    private var pendingServices: [String: [BonjourService]] = [:]
    private weak var net: NetMonitor?
    private weak var wifi: WiFiMonitor?
    private let bonjour = BonjourBrowser()
    private var loop: Task<Void, Never>?
    private var detailsTask: Task<Void, Never>?

    func start(net: NetMonitor, wifi: WiFiMonitor) {
        self.net = net
        self.wifi = wifi
        loadRegistry()
        bonjour.onResolve = { [weak self] ip, svc in
            Task { @MainActor in self?.addService(ip: ip, svc) }
        }
        bonjour.start()
        loop = Task { [weak self] in
            // The first sweep may only trigger the Local Network prompt, so retry soon.
            var delay: UInt64 = 6
            while !Task.isCancelled {
                await self?.scan()
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                // While blocked, poll quickly so the list fills in right after the user allows access.
                delay = self?.blocked == true ? 5 : min(delay * 2, 40)
            }
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Root helper

    func installHelper() {
        helperError = ARPHelper.install()
        helperInstalled = ARPHelper.isInstalled
        if helperError == nil { Task { try? await Task.sleep(nanoseconds: 3_000_000_000); await scan() } }
    }

    func removeHelper() {
        helperError = ARPHelper.uninstall()
        helperInstalled = ARPHelper.isInstalled
    }

    // MARK: Remembered devices

    private static func key(_ d: LANDevice) -> String { d.mac.isEmpty ? "ip:\(d.ip)" : d.mac }

    private func loadRegistry() {
        let list = Store.load("devices.json", as: [KnownDevice].self) ?? []
        registryWasEmpty = list.isEmpty
        if list.isEmpty { learningUntil = Date().addingTimeInterval(600) }
        registry = Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        // Devices seen in the last week start out in the list as offline.
        for k in list where Date().timeIntervalSince(k.lastSeen) < 7 * 86_400 && byIP[k.ip] == nil {
            var d = LANDevice(ip: k.ip, mac: k.mac, firstSeen: k.firstSeen)
            d.vendor = k.vendor
            d.online = false
            d.lastSeen = k.lastSeen
            d.customName = k.customName
            d.trusted = k.trusted
            d.hostname = k.name == k.ip ? nil : k.name
            byIP[k.ip] = d
        }
        publish()
    }

    /// Matches every online device against what is remembered, and reports the ones never seen before.
    private func syncRegistry() {
        var fresh: [LANDevice] = []
        for (ip, d) in byIP where d.online {
            let key = Self.key(d)
            var known = registry[key]
            // A device first stored by IP gains its MAC once the helper is on: carry its record over.
            if known == nil, !d.mac.isEmpty, let old = registry["ip:\(ip)"] {
                known = old
                registry["ip:\(ip)"] = nil
            }
            if var k = known {
                k.key = key
                k.lastSeen = d.lastSeen
                k.name = d.detectedName
                k.ip = ip
                k.mac = d.mac
                k.vendor = d.vendor
                registry[key] = k
                byIP[ip]?.customName = k.customName
                byIP[ip]?.trusted = k.trusted
                byIP[ip]?.firstSeen = k.firstSeen
            } else {
                // The Mac itself and the router are trusted from the start; so is everything on a first run.
                let trusted = d.isSelf || d.isGateway || Date() < learningUntil
                registry[key] = KnownDevice(key: key, trusted: trusted, firstSeen: d.firstSeen, lastSeen: d.lastSeen,
                                            name: d.detectedName, ip: ip, mac: d.mac, vendor: d.vendor)
                byIP[ip]?.trusted = trusted
                if !trusted {
                    byIP[ip]?.isNew = true
                    fresh.append(d)
                }
            }
        }
        registryWasEmpty = false
        Store.save(Array(registry.values), "devices.json")
        if !fresh.isEmpty { Notifier.newDevices(fresh) }
    }

    func rename(_ ip: String, to name: String) {
        guard let d = byIP[ip] else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        byIP[ip]?.customName = trimmed.isEmpty ? nil : trimmed
        registry[Self.key(d)]?.customName = trimmed.isEmpty ? nil : trimmed
        Store.save(Array(registry.values), "devices.json")
        publish()
    }

    func setTrusted(_ ip: String, _ trusted: Bool) {
        guard let d = byIP[ip] else { return }
        byIP[ip]?.trusted = trusted
        if trusted { byIP[ip]?.isNew = false }
        registry[Self.key(d)]?.trusted = trusted
        Store.save(Array(registry.values), "devices.json")
        publish()
    }

    func forget(_ ip: String) {
        guard let d = byIP[ip], !d.online else { return }
        registry[Self.key(d)] = nil
        byIP[ip] = nil
        Store.save(Array(registry.values), "devices.json")
        publish()
    }

    private func addService(ip: String, _ svc: BonjourService) {
        if var d = byIP[ip] {
            if !d.services.contains(svc) {
                d.services.append(svc)
                if d.hostname == nil { d.hostname = svc.host }
                byIP[ip] = d
                publish()
            }
        } else {
            var list = pendingServices[ip] ?? []
            if !list.contains(svc) { list.append(svc) }
            pendingServices[ip] = list
        }
    }

    private func publish() {
        devices = byIP.values.sorted { a, b in
            if a.isGateway != b.isGateway { return a.isGateway }
            if a.isSelf != b.isSelf { return a.isSelf }
            if a.online != b.online { return a.online }
            return a.ipNumber < b.ipNumber
        }
    }

    private struct Probe {
        var alive: [UInt32: Double?] = [:]
        var ttl: [UInt32: Int] = [:]
        var netbios: [UInt32: (name: String?, mac: String?)] = [:]
        var ssdp: [String: (server: String?, location: String?)] = [:]
        var allSendsFailed = false
    }

    func scan() async {
        guard !scanning, let net, let ip = net.ipv4, let mask = net.mask,
              let ipN = Self.ipToInt(ip), let maskN = Self.ipToInt(mask) else { return }
        scanning = true
        defer { scanning = false }

        // Cap the sweep at a /22; on anything larger scan the /24 around this Mac.
        let effMask: UInt32 = maskN.nonzeroBitCount >= 22 ? maskN : 0xFFFF_FF00
        let network = ipN & effMask
        let broadcast = network | ~effMask
        subnet = "\(Self.intToIP(network))/\(effMask.nonzeroBitCount)"
        let hosts = (network + 1 < broadcast ? Array((network + 1)..<broadcast) : []).filter { $0 != ipN }
        let ifName = net.ifName
        let ownMAC = wifi?.link.mac ?? ""

        let probe = await Task.detached(priority: .utility) { () -> Probe in
            var p = Probe()
            let icmp = Self.icmpSweep(hosts)
            p.alive = icmp.alive
            p.ttl = icmp.ttl
            p.allSendsFailed = !hosts.isEmpty && icmp.failed == hosts.count
            for h in Self.tcpSweep(hosts.filter { p.alive[$0] == nil }) { p.alive[h] = .some(nil) }
            p.ssdp = Self.ssdpSearch(ifName: ifName)
            for (addr, _) in p.ssdp {
                if let n = Self.ipToInt(addr), n & effMask == network, n != ipN, p.alive[n] == nil { p.alive[n] = .some(nil) }
            }
            p.netbios = Self.netbiosSweep(Array(p.alive.keys))
            return p
        }.value
        var arpText = await Shell.run("/usr/sbin/arp", ["-an"])
        if Self.parseARP(arpText, iface: ifName).isEmpty, let helper = ARPHelper.freshTable() { arpText = helper }
        let macByIP = Self.parseARP(arpText, iface: ifName)
            .filter { Self.ipToInt($0.key).map { $0 & effMask == network && $0 != broadcast } == true && $0.value != "FF:FF:FF:FF:FF:FF" }

        blocked = probe.allSendsFailed && probe.alive.isEmpty
        macsHidden = macByIP.isEmpty

        let now = Date()
        var present = Set(probe.alive.keys.map(Self.intToIP))
        present.formUnion(macByIP.keys)
        present.remove(ip)
        for addr in present {
            var d = byIP[addr] ?? LANDevice(ip: addr, mac: "", firstSeen: now)
            let n = Self.ipToInt(addr) ?? 0
            if let mac = macByIP[addr] ?? probe.netbios[n]?.mac {
                d.mac = mac
                d.vendor = OUI.shared.vendor(mac: mac)
            }
            if let rtt = probe.alive[n] { d.rtt = rtt ?? d.rtt }
            if let ttl = probe.ttl[n] { d.ttl = ttl }
            if let name = probe.netbios[n]?.name { d.netbiosName = name }
            if let s = probe.ssdp[addr] {
                var info = d.upnp ?? UPnPInfo()
                info.server = s.server ?? info.server
                info.location = s.location ?? info.location
                d.upnp = info
            }
            d.online = true
            d.lastSeen = now
            byIP[addr] = d
        }

        var me = byIP[ip] ?? LANDevice(ip: ip, mac: ownMAC, firstSeen: now)
        me.isSelf = true
        me.hostname = net.hostname
        me.mac = ownMAC
        me.vendor = "Apple, Inc."
        me.online = true
        me.lastSeen = now
        me.rtt = 0
        byIP[ip] = me

        for key in byIP.keys {
            byIP[key]?.isGateway = key == net.gateway
            // Sleeping phones skip a probe now and then; give them two minutes before greying out.
            if let seen = byIP[key]?.lastSeen, now.timeIntervalSince(seen) > 120 { byIP[key]?.online = false }
            if let extra = pendingServices.removeValue(forKey: key) {
                for s in extra where byIP[key]?.services.contains(s) == false {
                    byIP[key]?.services.append(s)
                    if byIP[key]?.hostname == nil { byIP[key]?.hostname = s.host }
                }
            }
        }
        lastScan = now
        scansDone += 1
        // The first pass often runs before the Local Network prompt is answered; judge "new" from the second on.
        if scansDone >= 2 || !registryWasEmpty { syncRegistry() }
        publish()
        resolveDetails()
    }

    /// Reverse DNS names and UPnP descriptions. Slow per host, so they fill in after the scan reports done.
    private func resolveDetails() {
        guard detailsTask == nil else { return }
        let unnamed = byIP.values.filter { $0.online && !$0.isSelf && $0.hostname == nil }.map(\.ip)
        let undescribed = byIP.values.compactMap { d -> (String, String)? in
            guard d.upnp?.friendlyName == nil, let loc = d.upnp?.location else { return nil }
            return (d.ip, loc)
        }
        detailsTask = Task { [weak self] in
            await withTaskGroup(of: (String, String?, UPnPInfo?).self) { group in
                for t in unnamed { group.addTask { (t, await Task.detached { Self.reverseLookup(t) }.value, nil) } }
                for (t, loc) in undescribed { group.addTask { (t, nil, await Self.upnpDescription(loc)) } }
                for await (key, host, info) in group {
                    guard let self, self.byIP[key] != nil else { continue }
                    if let host { self.byIP[key]?.hostname = host }
                    if var info {
                        info.server = self.byIP[key]?.upnp?.server
                        self.byIP[key]?.upnp = info
                    }
                    if host != nil || info != nil { self.publish() }
                }
            }
            self?.detailsTask = nil
        }
    }

    /// TCP connect probe of well-known ports. Runs only when asked for one device.
    func scanPorts(_ ip: String) {
        guard byIP[ip]?.portScanning == false else { return }
        byIP[ip]?.portScanning = true
        publish()
        Task {
            let open: [Int] = await Task.detached(priority: .userInitiated) {
                let ports = PortCatalog.ports
                var result = [Bool](repeating: false, count: ports.count)
                result.withUnsafeMutableBufferPointer { buf in
                    let base = buf.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: ports.count) { i in
                        base[i] = Self.isPortOpen(ip, port: ports[i], timeoutMs: 700)
                    }
                }
                return zip(ports, result).filter { $0.1 }.map { $0.0 }
            }.value
            byIP[ip]?.openPorts = open
            byIP[ip]?.portScanning = false
            publish()
        }
    }

    // MARK: Low level

    nonisolated static func ipToInt(_ s: String) -> UInt32? {
        let p = s.split(separator: ".").compactMap { UInt32($0) }
        guard p.count == 4, p.allSatisfy({ $0 < 256 }) else { return nil }
        return p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]
    }

    nonisolated static func intToIP(_ n: UInt32) -> String {
        "\(n >> 24).\((n >> 16) & 255).\((n >> 8) & 255).\(n & 255)"
    }

    private nonisolated static func sockaddr4(_ host: UInt32, port: UInt16 = 0) -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = host.bigEndian
        return a
    }

    /// ICMP echo to every host over an unprivileged datagram socket. Returns round-trip times in ms.
    nonisolated static func icmpSweep(_ hosts: [UInt32]) -> (alive: [UInt32: Double?], ttl: [UInt32: Int], failed: Int) {
        var alive: [UInt32: Double?] = [:]
        var ttls: [UInt32: Int] = [:]
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return (alive, ttls, hosts.count) }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        var sentAt: [UInt32: UInt64] = [:]
        var failed = 0

        func send(_ targets: [UInt32], seq: UInt16) {
            for (i, h) in targets.enumerated() {
                // type 8 (echo request), code 0, checksum, identifier, sequence, 8 bytes of payload
                var pkt: [UInt8] = [8, 0, 0, 0, 0x4E, 0x53, UInt8(seq >> 8), UInt8(seq & 0xFF), 0, 1, 2, 3, 4, 5, 6, 7]
                var sum: UInt32 = 0
                for j in stride(from: 0, to: pkt.count, by: 2) { sum += UInt32(pkt[j]) << 8 | UInt32(pkt[j + 1]) }
                while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
                let ck = ~UInt16(sum)
                pkt[2] = UInt8(ck >> 8)
                pkt[3] = UInt8(ck & 0xFF)
                var addr = sockaddr4(h)
                let r = withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, pkt, pkt.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                if r < 0 { failed += 1 } else { sentAt[h] = DispatchTime.now().uptimeNanoseconds }
                if i % 8 == 7 { collect(for: 3) }         // pace the burst; read replies promptly so timings hold
            }
        }

        func collect(for ms: Int) {
            let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(ms) * 1_000_000
            var buf = [UInt8](repeating: 0, count: 256)
            while true {
                let nowNs = DispatchTime.now().uptimeNanoseconds
                guard nowNs < deadline else { return }
                var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                guard poll(&pfd, 1, Int32((deadline - nowNs) / 1_000_000) + 1) > 0 else { return }
                var from = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n = withUnsafeMutablePointer(to: &from) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &len) }
                }
                guard n > 0 else { continue }
                // The datagram arrives with its IP header in front.
                let hl = buf[0] >> 4 == 4 ? Int(buf[0] & 0x0F) * 4 : 0
                guard n > hl, buf[hl] == 0 else { continue }          // type 0: echo reply
                let src = UInt32(bigEndian: from.sin_addr.s_addr)
                if alive[src] == nil, let t0 = sentAt[src] {
                    alive[src] = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000
                    if hl >= 20 { ttls[src] = Int(buf[8]) }
                }
            }
        }

        send(hosts, seq: 1)
        collect(for: 700)
        // Second chance: the first packet is often lost while the kernel resolves the address.
        failed = 0
        send(hosts.filter { alive[$0] == nil }, seq: 2)
        collect(for: 800)
        return (alive, ttls, failed)
    }

    /// For hosts that ignore ping: a TCP connect that is accepted or refused still proves the host is there.
    nonisolated static func tcpSweep(_ hosts: [UInt32]) -> [UInt32] {
        var found: [UInt32] = []
        // Small batches keep the process well under its file-descriptor limit.
        for batch in stride(from: 0, to: hosts.count, by: 64).map({ Array(hosts[$0..<min($0 + 64, hosts.count)]) }) {
            var fds: [(Int32, UInt32)] = []
            for h in batch {
                for port in [UInt16(80), 443] {
                    let fd = socket(AF_INET, SOCK_STREAM, 0)
                    guard fd >= 0 else { continue }
                    _ = fcntl(fd, F_SETFL, O_NONBLOCK)
                    var addr = sockaddr4(h, port: port)
                    let r = withUnsafePointer(to: &addr) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                    if r == 0 || errno == ECONNREFUSED {
                        found.append(h)
                        close(fd)
                    } else if errno == EINPROGRESS {
                        fds.append((fd, h))
                    } else {
                        close(fd)
                    }
                }
            }
            var pfds = fds.map { pollfd(fd: $0.0, events: Int16(POLLOUT), revents: 0) }
            let deadline = DispatchTime.now().uptimeNanoseconds + 700_000_000
            var done = Set<Int>()
            while done.count < pfds.count {
                let nowNs = DispatchTime.now().uptimeNanoseconds
                guard nowNs < deadline, poll(&pfds, nfds_t(pfds.count), Int32((deadline - nowNs) / 1_000_000) + 1) > 0 else { break }
                for i in pfds.indices where !done.contains(i) && pfds[i].revents != 0 {
                    done.insert(i)
                    var err: Int32 = 0
                    var len = socklen_t(MemoryLayout<Int32>.size)
                    getsockopt(pfds[i].fd, SOL_SOCKET, SO_ERROR, &err, &len)
                    if err == 0 || err == ECONNREFUSED { found.append(fds[i].1) }
                    pfds[i].fd = -1                                   // poll ignores negative descriptors
                }
            }
            for (fd, _) in fds { close(fd) }
        }
        return Array(Set(found))
    }

    /// Parses `arp -an`. macOS returns the table empty to apps it does not trust with it,
    /// in which case MAC addresses simply stay unknown.
    nonisolated static func parseARP(_ text: String, iface: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            // ? (192.168.1.1) at aa:bb:cc:dd:ee:ff on en0 ifscope [ethernet]
            let t = line.split(separator: " ")
            guard t.count >= 6, t[2] == "at", t[4] == "on", t[5] == Substring(iface), t[3].contains(":") else { continue }
            out[String(t[1].dropFirst().dropLast())] = MAC.normalize(String(t[3]))
        }
        return out
    }

    /// NetBIOS node status query (UDP 137). Windows PCs, NAS boxes and many printers answer
    /// with their name and their MAC address.
    nonisolated static func netbiosSweep(_ hosts: [UInt32]) -> [UInt32: (name: String?, mac: String?)] {
        var out: [UInt32: (name: String?, mac: String?)] = [:]
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0, !hosts.isEmpty else { return out }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        // Header, then the wildcard name "*" in NetBIOS encoding, type NBSTAT (0x21), class IN.
        var pkt: [UInt8] = [0x4E, 0x53, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0x20, 0x43, 0x4B]
        pkt += [UInt8](repeating: 0x41, count: 30) + [0, 0, 0x21, 0, 1]
        for h in hosts {
            var addr = sockaddr4(h, port: 137)
            withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = sendto(fd, pkt, pkt.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        let deadline = DispatchTime.now().uptimeNanoseconds + 900_000_000
        var buf = [UInt8](repeating: 0, count: 1024)
        while true {
            let nowNs = DispatchTime.now().uptimeNanoseconds
            guard nowNs < deadline else { break }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&pfd, 1, Int32((deadline - nowNs) / 1_000_000) + 1) > 0 else { break }
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &len) }
            }
            // Answer layout: 12-byte header, 34-byte name, 10 bytes of type/class/ttl/length, then the name table.
            guard n > 57 else { continue }
            let count = Int(buf[56])
            let table = 57
            guard n >= table + count * 18 + 6 else { continue }
            var name: String?
            for i in 0..<count {
                let o = table + i * 18
                let isGroup = buf[o + 16] & 0x80 != 0
                if buf[o + 15] == 0x00, !isGroup {            // suffix 0x00, unique: the machine name
                    name = String(bytes: buf[o..<(o + 15)], encoding: .ascii)?.trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            let m = buf[(table + count * 18)..<(table + count * 18 + 6)]
            let mac = m.allSatisfy { $0 == 0 } ? nil : m.map { String(format: "%02X", $0) }.joined(separator: ":")
            out[UInt32(bigEndian: from.sin_addr.s_addr)] = (name, mac)
        }
        return out
    }

    /// UPnP discovery: one multicast M-SEARCH, then every device that answers names itself.
    nonisolated static func ssdpSearch(ifName: String) -> [String: (server: String?, location: String?)] {
        var out: [String: (server: String?, location: String?)] = [:]
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return out }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        // Keep the query on the Wi-Fi interface even when a VPN owns the default route.
        var idx = if_nametoindex(ifName)
        setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &idx, socklen_t(MemoryLayout<UInt32>.size))
        let msg = Array("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: ssdp:all\r\n\r\n".utf8)
        var addr = sockaddr4(ipToInt("239.255.255.250")!, port: 1900)
        for _ in 0..<2 {
            withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = sendto(fd, msg, msg.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            usleep(100_000)
        }
        let deadline = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
            let nowNs = DispatchTime.now().uptimeNanoseconds
            guard nowNs < deadline else { break }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&pfd, 1, Int32((deadline - nowNs) / 1_000_000) + 1) > 0 else { break }
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &len) }
            }
            guard n > 0, let text = String(bytes: buf[0..<n], encoding: .utf8) else { continue }
            let ip = intToIP(UInt32(bigEndian: from.sin_addr.s_addr))
            var entry = out[ip] ?? (nil, nil)
            for line in text.components(separatedBy: "\r\n") {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = line[..<colon].lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if key == "server", entry.server == nil { entry.server = value }
                // Only trust a description hosted by the device that answered.
                if key == "location", entry.location == nil, URL(string: value)?.host == ip { entry.location = value }
            }
            out[ip] = entry
        }
        return out
    }

    nonisolated static func upnpDescription(_ location: String) async -> UPnPInfo? {
        guard let url = URL(string: location), url.scheme == "http" || url.scheme == "https" else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3
        guard let (data, _) = try? await URLSession.shared.data(for: req), data.count < 500_000,
              let xml = String(data: data, encoding: .utf8) else { return nil }
        func tag(_ name: String) -> String? {
            guard let a = xml.range(of: "<\(name)>"), let b = xml.range(of: "</\(name)>", range: a.upperBound..<xml.endIndex) else { return nil }
            let v = xml[a.upperBound..<b.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? nil : v.replacingOccurrences(of: "&amp;", with: "&")
        }
        let model = [tag("modelName"), tag("modelNumber")].compactMap { $0 }
        var uniq: [String] = []
        for m in model where !uniq.contains(m) { uniq.append(m) }
        return UPnPInfo(friendlyName: tag("friendlyName"), manufacturer: tag("manufacturer"),
                        model: uniq.isEmpty ? nil : uniq.joined(separator: " "),
                        deviceType: tag("deviceType"), server: nil, location: location)
    }

    nonisolated static func reverseLookup(_ ip: String) -> String? {
        var sa = sockaddr4(ipToInt(ip) ?? 0)
        guard sa.sin_addr.s_addr != 0 else { return nil }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let r = withUnsafePointer(to: &sa) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD)
            }
        }
        return r == 0 ? String(cString: host) : nil
    }

    nonisolated static func isPortOpen(_ ip: String, port: Int, timeoutMs: Int32) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var sa = sockaddr4(ipToInt(ip) ?? 0, port: UInt16(port))
        let r = withUnsafePointer(to: &sa) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if r == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&pfd, 1, timeoutMs) > 0 else { return false }
        var err: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
        return err == 0
    }
}
