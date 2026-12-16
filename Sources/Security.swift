import SwiftUI
import Foundation
import CoreWLAN

// MARK: - Router details over UPnP

struct PortMapping: Identifiable {
    var id: String { "\(proto)\(externalPort)" }
    let externalPort: Int
    let internalPort: Int
    let internalClient: String
    let proto: String
    let description: String
}

struct IGDInfo {
    var externalIP: String?
    var status: String?
    var uptime: Int?
    var accessType: String?
    var downMax: Int?           // bit / s
    var upMax: Int?
    var bytesReceived: UInt64?
    var bytesSent: UInt64?
    var mappings: [PortMapping] = []
    var mappingsReadable = false
}

/// Asks the router, read-only, what it reports through its UPnP Internet Gateway service.
@MainActor
final class RouterInfo: ObservableObject {
    enum State { case idle, loading, unavailable, loaded }
    @Published var state: State = .idle
    @Published var info = IGDInfo()

    func load(location: String?) async {
        guard state != .loading else { return }
        guard let location, let base = URL(string: location) else {
            state = .unavailable
            return
        }
        state = .loading
        guard let xml = await Self.get(base) else {
            state = .unavailable
            return
        }
        // The address must stay on the device that announced it.
        func control(_ types: [String]) -> (URL, String)? {
            for type in types {
                guard let t = xml.range(of: "<serviceType>\(type)</serviceType>"),
                      let a = xml.range(of: "<controlURL>", range: t.upperBound..<xml.endIndex),
                      let b = xml.range(of: "</controlURL>", range: a.upperBound..<xml.endIndex),
                      let url = URL(string: String(xml[a.upperBound..<b.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines),
                                    relativeTo: base)?.absoluteURL,
                      url.host == base.host else { continue }
                return (url, type)
            }
            return nil
        }
        let wan = control(["urn:schemas-upnp-org:service:WANIPConnection:2",
                           "urn:schemas-upnp-org:service:WANIPConnection:1",
                           "urn:schemas-upnp-org:service:WANPPPConnection:1"])
        let common = control(["urn:schemas-upnp-org:service:WANCommonInterfaceConfig:1"])
        guard wan != nil || common != nil else {
            state = .unavailable
            return
        }
        var i = IGDInfo()
        if let (url, type) = wan {
            i.externalIP = await Self.soap(url, type, "GetExternalIPAddress")?["NewExternalIPAddress"]
            if let s = await Self.soap(url, type, "GetStatusInfo") {
                i.status = s["NewConnectionStatus"]
                i.uptime = s["NewUptime"].flatMap(Int.init)
            }
            for index in 0..<40 {
                guard let m = await Self.soap(url, type, "GetGenericPortMappingEntry", ["NewPortMappingIndex": "\(index)"]) else { break }
                i.mappingsReadable = true
                guard let ext = m["NewExternalPort"].flatMap(Int.init) else { break }
                i.mappings.append(PortMapping(externalPort: ext,
                                              internalPort: m["NewInternalPort"].flatMap(Int.init) ?? ext,
                                              internalClient: m["NewInternalClient"] ?? "?",
                                              proto: m["NewProtocol"] ?? "?",
                                              description: m["NewPortMappingDescription"] ?? ""))
            }
            // An empty table answers the first request with an error, which still proves the service works.
            if i.externalIP != nil { i.mappingsReadable = true }
        }
        if let (url, type) = common {
            if let p = await Self.soap(url, type, "GetCommonLinkProperties") {
                i.accessType = p["NewWANAccessType"]
                i.downMax = p["NewLayer1DownstreamMaxBitRate"].flatMap(Int.init)
                i.upMax = p["NewLayer1UpstreamMaxBitRate"].flatMap(Int.init)
            }
            i.bytesReceived = await Self.soap(url, type, "GetTotalBytesReceived")?["NewTotalBytesReceived"].flatMap(UInt64.init)
            i.bytesSent = await Self.soap(url, type, "GetTotalBytesSent")?["NewTotalBytesSent"].flatMap(UInt64.init)
        }
        info = i
        state = .loaded
    }

    private nonisolated static func get(_ url: URL) async -> String? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 3
        guard let (data, _) = try? await URLSession.shared.data(for: req), data.count < 500_000 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// One SOAP call. Returns the response's leaf elements, or nil when the router refuses.
    private nonisolated static func soap(_ url: URL, _ type: String, _ action: String, _ args: [String: String] = [:]) async -> [String: String]? {
        let body = args.map { "<\($0.key)>\($0.value)</\($0.key)>" }.joined()
        let envelope = """
        <?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
        s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>\
        <u:\(action) xmlns:u="\(type)">\(body)</u:\(action)></s:Body></s:Envelope>
        """
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 3
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"\(type)#\(action)\"", forHTTPHeaderField: "SOAPAction")
        req.httpBody = envelope.data(using: .utf8)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let xml = String(data: data, encoding: .utf8) else { return nil }
        var out: [String: String] = [:]
        var rest = xml[...]
        while let open = rest.range(of: "<New") {
            guard let close = rest.range(of: ">", range: open.upperBound..<rest.endIndex) else { break }
            let tag = "New" + rest[open.upperBound..<close.lowerBound]
            guard let end = rest.range(of: "</\(tag)>", range: close.upperBound..<rest.endIndex) else {
                rest = rest[close.upperBound...]
                continue
            }
            out[String(tag)] = String(rest[close.upperBound..<end.lowerBound])
            rest = rest[end.upperBound...]
        }
        return out
    }
}

struct RouterCard: View {
    @EnvironmentObject var router: RouterInfo
    @EnvironmentObject var lan: LANScanner

    private var gateway: LANDevice? { lan.devices.first { $0.isGateway } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Router", icon: "wifi.router.fill") {
                IconButton(icon: "arrow.clockwise", spinning: router.state == .loading) {
                    Task { await router.load(location: gateway?.upnp?.location) }
                }
            }
            if let g = gateway {
                KV("Address", g.ip, mono: true)
                if !g.mac.isEmpty { KV("MAC", g.mac, mono: true) }
                if let v = g.vendor ?? g.upnp?.manufacturer { KV("Maker", v) }
                if let m = g.model { KV("Model", m) }
            }
            switch router.state {
            case .idle, .loading:
                Text("Asking the router…").font(.system(size: 11.5)).foregroundStyle(Theme.dim)
            case .unavailable:
                Text("The router does not offer UPnP, so it reports nothing more here. That is also the safer setting.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            case .loaded:
                let i = router.info
                if let v = i.externalIP { KV("WAN address", v, mono: true) }
                if let v = i.status { KV("Line status", v, color: v == "Connected" ? Theme.mint : Theme.amber) }
                if let v = i.uptime { KV("Connected for", Self.duration(v)) }
                if let v = i.accessType { KV("Line type", v) }
                if let d = i.downMax, let u = i.upMax, d > 0 {
                    KV("Line speed", "\(Fmt.rate(Double(d) / 8).0) \(Fmt.rate(Double(d) / 8).1) down · \(Fmt.rate(Double(u) / 8).0) \(Fmt.rate(Double(u) / 8).1) up")
                }
                if let r = i.bytesReceived, let s = i.bytesSent { KV("Since restart", "\(Fmt.bytes(r)) in · \(Fmt.bytes(s)) out") }
                if i.mappingsReadable {
                    Divider().overlay(Theme.line).padding(.vertical, 2)
                    Text(i.mappings.isEmpty ? "No ports are forwarded through UPnP."
                                            : "\(i.mappings.count) port\(i.mappings.count == 1 ? "" : "s") opened to the internet by devices:")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(i.mappings.isEmpty ? Theme.dim : Theme.amber)
                    ForEach(i.mappings) { m in
                        HStack {
                            Text("\(m.proto) \(m.externalPort)").font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.amber)
                            Text("→ \(m.internalClient):\(m.internalPort)").font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Text(m.description).font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(1)
                        }
                    }
                }
            }
        }
        .card()
        .task(id: gateway?.upnp?.location) {
            if router.state == .idle || router.state == .unavailable { await router.load(location: gateway?.upnp?.location) }
        }
    }

    static func duration(_ s: Int) -> String {
        let d = s / 86_400, h = s % 86_400 / 3600, m = s % 3600 / 60
        return d > 0 ? "\(d) d \(h) h" : h > 0 ? "\(h) h \(m) min" : "\(m) min"
    }
}

// MARK: - Security check

struct Finding: Identifiable {
    enum Level: Int { case good, info, warn, bad }
    let id: String
    let level: Level
    let title: String
    let detail: String

    var color: Color {
        switch level {
        case .good: return Theme.mint
        case .info: return Theme.cyan
        case .warn: return Theme.amber
        case .bad: return Theme.red
        }
    }

    var icon: String {
        switch level {
        case .good: return "checkmark.shield.fill"
        case .info: return "info.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .bad: return "xmark.shield.fill"
        }
    }
}

@MainActor
final class Audit: ObservableObject {
    @Published var findings: [Finding] = []
    @Published var running = false
    @Published var lastRun: Date?

    private static let wellKnownDNS: [String: String] = [
        "1.1.1.1": "Cloudflare", "1.0.0.1": "Cloudflare", "8.8.8.8": "Google", "8.8.4.4": "Google",
        "9.9.9.9": "Quad9", "149.112.112.112": "Quad9", "208.67.222.222": "OpenDNS", "208.67.220.220": "OpenDNS",
        "94.140.14.14": "AdGuard", "94.140.15.15": "AdGuard",
    ]

    func run(wifi: WiFiMonitor, net: NetMonitor, lan: LANScanner, router: RouterInfo) async {
        guard !running else { return }
        running = true
        defer { running = false; lastRun = Date() }
        // Right after launch the router, the first scans and the UPnP answer may not be in yet.
        for _ in 0..<24 where net.gateway == nil || lan.lastScan == nil || wifi.lastScan == nil || router.state == .loading {
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        var out: [Finding] = []
        let link = wifi.link

        // Wi-Fi encryption, read from the access point's own beacon when a scan has it.
        if link.connected {
            let ap = wifi.networks.first { $0.isCurrent }
            let sec = ap?.security ?? link.security
            let level = ap?.securityLevel ?? WiFiNames.security(CWSecurityShim.current(wifi)).1
            switch level {
            case 0:
                out.append(Finding(id: "enc", level: .bad, title: "Wi-Fi is not encrypted",
                                   detail: "Anyone in range can read traffic on \(link.ssid ?? "this network"). Turn on WPA2 or WPA3 in the router."))
            case 1:
                out.append(Finding(id: "enc", level: .warn, title: "Wi-Fi still accepts an old security mode (\(sec))",
                                   detail: "WEP and the original WPA can be broken. Set the router to WPA2 only, or WPA2/WPA3."))
            case 3:
                out.append(Finding(id: "enc", level: .good, title: "Wi-Fi uses \(sec)", detail: "The current best standard."))
            default:
                out.append(Finding(id: "enc", level: .good, title: "Wi-Fi uses \(sec)",
                                   detail: "Good. WPA3 is stronger if your router and devices support it."))
            }
            if ap?.wps == true {
                out.append(Finding(id: "wps", level: .warn, title: "WPS is switched on",
                                   detail: "The push-button / PIN pairing feature has known weaknesses. Turn it off in the router unless you use it."))
            }
        }

        // Services the router exposes to the local network.
        if let gw = net.gateway {
            let ports = [23, 80, 443, 22, 7547, 21]
            let open: [Int] = await Task.detached {
                ports.filter { LANScanner.isPortOpen(gw, port: $0, timeoutMs: 800) }
            }.value
            if open.contains(23) {
                out.append(Finding(id: "telnet", level: .bad, title: "Router accepts Telnet",
                                   detail: "Telnet sends passwords unencrypted and is a common way routers get taken over. Disable it."))
            }
            if open.contains(21) {
                out.append(Finding(id: "ftp", level: .warn, title: "Router runs an FTP server",
                                   detail: "FTP is unencrypted. Disable it unless you share a USB disk this way."))
            }
            if open.contains(80) && !open.contains(443) {
                out.append(Finding(id: "http", level: .info, title: "Router admin page is HTTP only",
                                   detail: "Its password travels unencrypted on your Wi-Fi. Fine at home with trusted devices; avoid logging in from guests' networks."))
            } else if open.contains(443) {
                out.append(Finding(id: "http", level: .good, title: "Router admin page offers HTTPS", detail: "Use https://\(gw) to log in."))
            }
            if open.contains(7547) {
                out.append(Finding(id: "tr069", level: .info, title: "Remote management port is open (TR-069)",
                                   detail: "Your provider uses port 7547 to configure the router. Normal for provider-supplied routers."))
            }
        }

        // UPnP port forwarding.
        if router.state == .loaded, router.info.mappingsReadable {
            let n = router.info.mappings.count
            out.append(Finding(id: "upnp", level: n > 0 ? .warn : .info,
                               title: n > 0 ? "\(n) port\(n == 1 ? " is" : "s are") open to the internet through UPnP" : "Router lets devices open ports (UPnP)",
                               detail: n > 0 ? "Devices on your network asked the router for these. See the Router card; turn UPnP off if you do not recognise them."
                                             : "Any device or app on the network can ask the router to expose it to the internet. Turn UPnP off if nothing needs it."))
        }

        // DNS resolvers.
        let v4 = net.dns.filter { LANScanner.ipToInt($0) != nil }
        let odd = v4.filter { ip in
            guard let n = LANScanner.ipToInt(ip) else { return false }
            let isPrivate = n >> 24 == 127 || n >> 24 == 10 || n >> 20 == 0xAC1 || n >> 16 == 0xC0A8 || n >> 22 == 0x191   // 10/8, 172.16/12, 192.168/16, 100.64/10
            return ip != net.gateway && !isPrivate && Self.wellKnownDNS[ip] == nil
        }
        if !odd.isEmpty {
            out.append(Finding(id: "dns", level: .info, title: "DNS server not recognised: \(odd.joined(separator: ", "))",
                               detail: "Usually this is your provider's resolver. If you did not expect it, check the router's DNS setting."))
        } else if !v4.isEmpty {
            let names = v4.map { $0 == net.gateway ? "your router" : $0.hasPrefix("127.") ? "a resolver on this Mac" : (Self.wellKnownDNS[$0] ?? $0) }
            out.append(Finding(id: "dns", level: .good, title: "DNS goes to \(Array(Set(names)).sorted().joined(separator: ", "))", detail: "Nothing unusual."))
        }

        // Devices.
        let unknown = lan.devices.filter { $0.online && !$0.trusted && !$0.isSelf && !$0.isGateway }
        if !unknown.isEmpty {
            out.append(Finding(id: "devices", level: .info,
                               title: "\(unknown.count) device\(unknown.count == 1 ? "" : "s") not marked as trusted",
                               detail: unknown.prefix(6).map(\.name).joined(separator: ", ") + ". Open each one in the device list and mark it trusted once you know what it is."))
        }
        let risky = lan.devices.filter { !$0.isGateway && ($0.openPorts ?? []).contains(23) }
        if !risky.isEmpty {
            out.append(Finding(id: "devtelnet", level: .warn, title: "Telnet open on \(risky.map(\.name).joined(separator: ", "))",
                               detail: "Typical of cheap cameras and old smart devices. Update or isolate them."))
        }

        // This Mac.
        let fw = await Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"])
        if fw.contains("enabled") {
            out.append(Finding(id: "fw", level: .good, title: "This Mac's firewall is on", detail: "Incoming connections are filtered."))
        } else if fw.contains("disabled") {
            out.append(Finding(id: "fw", level: .info, title: "This Mac's firewall is off",
                               detail: "Turn it on in System Settings → Network → Firewall, especially on networks you do not control."))
        }
        if let mac = link.mac, MAC.isRandomized(mac) {
            out.append(Finding(id: "private", level: .good, title: "Private Wi-Fi address in use",
                               detail: "This Mac shows the network a randomised hardware address, which limits tracking."))
        }

        findings = out.sorted { $0.level.rawValue > $1.level.rawValue }
    }
}

/// The connected interface's security type, for when no scan result is available yet.
enum CWSecurityShim {
    @MainActor static func current(_ wifi: WiFiMonitor) -> CWSecurity {
        CWWiFiClient.shared().interface()?.security() ?? .unknown
    }
}

struct AuditCard: View {
    @EnvironmentObject var audit: Audit
    @EnvironmentObject var wifi: WiFiMonitor
    @EnvironmentObject var net: NetMonitor
    @EnvironmentObject var lan: LANScanner
    @EnvironmentObject var router: RouterInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Security check", icon: "checkmark.shield") {
                if let d = audit.lastRun {
                    Text("checked \(Fmt.ago(d))").font(.system(size: 10.5)).foregroundStyle(Theme.faint)
                }
                IconButton(icon: "arrow.clockwise", spinning: audit.running) { run() }
            }
            if audit.findings.isEmpty {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking…").font(.system(size: 12)).foregroundStyle(Theme.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let problems = audit.findings.filter { $0.level == .warn || $0.level == .bad }.count
                Text(problems == 0 ? "No problems found." : "\(problems) thing\(problems == 1 ? "" : "s") worth fixing.")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(problems == 0 ? Theme.mint : Theme.amber)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(audit.findings) { f in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: f.icon).font(.system(size: 14)).foregroundStyle(f.color)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(f.detail).font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(f.color.opacity(0.07)))
                        }
                    }
                }
            }
        }
        .card()
        .task { if audit.findings.isEmpty { run() } }
    }

    private func run() {
        Task { await audit.run(wifi: wifi, net: net, lan: lan, router: router) }
    }
}
