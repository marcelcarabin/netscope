import SwiftUI

enum HomePage: String, CaseIterable {
    case overview = "Overview"
    case tests = "Tests"
    case activity = "Activity"
    case security = "Security"
}

struct HomeView: View {
    @EnvironmentObject var wifi: WiFiMonitor
    @EnvironmentObject var net: NetMonitor
    @EnvironmentObject var lan: LANScanner
    @ViewState private var selected: String?
    @ViewState private var search = ""
    @ViewState private var page: HomePage = .overview

    var body: some View {
        VStack(spacing: 12) {
            PageBar(options: HomePage.allCases, label: \.rawValue, selection: $page)
            switch page {
            case .overview: overview
            case .tests:
                HStack(alignment: .top, spacing: 14) {
                    SpeedTestCard().frame(width: 400).frame(maxHeight: .infinity, alignment: .top)
                    TracerouteCard().frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: 14) { DNSCard(); Spacer(minLength: 0) }.frame(width: 360)
                }
            case .activity:
                HStack(alignment: .top, spacing: 14) {
                    AppTrafficCard().frame(maxWidth: .infinity, maxHeight: .infinity)
                    EventLogCard().frame(width: 440).frame(maxHeight: .infinity)
                }
            case .security:
                HStack(alignment: .top, spacing: 14) {
                    AuditCard().frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: 14) { RouterCard(); HelperCard(); Spacer(minLength: 0) }.frame(width: 420)
                }
            }
        }
    }

    private var overview: some View {
        HStack(alignment: .top, spacing: 14) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    LinkCard()
                    ThroughputCard()
                    LatencyCard()
                    AddressCard()
                    InternetCard()
                }
            }
            .frame(width: 336)

            VStack(spacing: 0) {
                SectionTitle("Network map", icon: "point.3.connected.trianglepath.dotted") {
                    Text("\(lan.devices.filter(\.online).count) online · \(lan.subnet)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.dim)
                    IconButton(icon: "arrow.clockwise", spinning: lan.scanning) { Task { await lan.scan() } }
                        .help("Rescan the network")
                }
                TopologyView(devices: lan.devices,
                             ispName: net.publicInfo?.org.map(Self.stripASN),
                             online: net.pingInternet.last != nil || net.publicInfo != nil,
                             selected: $selected)
            }
            .card()
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Group {
                if let id = selected, let device = lan.devices.first(where: { $0.id == id }) {
                    DeviceInspector(device: device) { withAnimation(.snappy(duration: 0.25)) { selected = nil } }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    DeviceList(selected: $selected, search: $search)
                        .transition(.opacity)
                }
            }
            .frame(width: 340)
        }
    }

    /// "AS8708 RCS & RDS SA" -> "RCS & RDS SA"
    static func stripASN(_ org: String) -> String {
        let parts = org.split(separator: " ", maxSplits: 1)
        if parts.count == 2, parts[0].hasPrefix("AS"), parts[0].dropFirst(2).allSatisfy(\.isNumber) { return String(parts[1]) }
        return org
    }
}

// MARK: - Left column

struct LinkCard: View {
    @EnvironmentObject var wifi: WiFiMonitor

    var body: some View {
        let l = wifi.link
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                SignalGauge(rssi: l.rssi, connected: l.connected)
                    .frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 6) {
                    Text(l.connected ? (l.ssid ?? "Wi-Fi network") : (l.powerOn ? "Not connected" : "Wi-Fi is off"))
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    if l.connected {
                        Text(Theme.quality(l.rssi) + " signal")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.signal(l.rssi))
                        HStack(spacing: 5) {
                            Chip(text: l.band.rawValue, color: l.band.color)
                            Chip(text: l.security, color: Theme.dim, icon: "lock.fill")
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if l.connected {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                    StatTile(label: "Noise", value: "\(l.noise)", unit: "dBm")
                    StatTile(label: "SNR", value: "\(l.snr)", unit: "dB",
                             color: l.snr >= 25 ? Theme.mint : l.snr >= 15 ? Theme.amber : Theme.red)
                    StatTile(label: "Link rate", value: String(format: "%.0f", l.txRate), unit: "Mb/s")
                    StatTile(label: "Channel", value: "\(l.channel)")
                    StatTile(label: "Width", value: "\(l.width)", unit: "MHz")
                    StatTile(label: "Tx power", value: "\(l.txPower)", unit: "mW")
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Signal, last 90 s").font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                        Spacer()
                        Text(l.phy).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.dim)
                    }
                    ZStack {
                        Sparkline(values: wifi.noiseHistory, color: Theme.faint, range: -105...(-25), fill: false)
                        Sparkline(values: wifi.rssiHistory, color: Theme.signal(l.rssi), range: -105...(-25))
                    }
                    .frame(height: 54)
                }
            }
        }
        .card()
    }
}

struct ThroughputCard: View {
    @EnvironmentObject var net: NetMonitor

    var body: some View {
        let peak = max((net.downHistory + net.upHistory).compactMap { $0 }.max() ?? 1, 12_500)
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Live traffic", icon: "arrow.up.arrow.down")
            HStack(spacing: 10) {
                rateBlock("Download", icon: "arrow.down", rate: net.downRate, total: net.sessionDown, color: Theme.mint)
                rateBlock("Upload", icon: "arrow.up", rate: net.upRate, total: net.sessionUp, color: Theme.violet)
            }
            ZStack {
                Sparkline(values: net.upHistory, color: Theme.violet, range: 0...peak)
                Sparkline(values: net.downHistory, color: Theme.mint, range: 0...peak)
            }
            .frame(height: 50)
        }
        .card()
    }

    private func rateBlock(_ title: String, icon: String, rate: Double, total: UInt64, color: Color) -> some View {
        let (v, u) = Fmt.rate(rate)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 9, weight: .bold)).foregroundStyle(color)
                Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.dim)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(v).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Theme.text)
                Text(u).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.faint)
            }
            Text(Fmt.bytes(total) + " this session").font(.system(size: 10)).foregroundStyle(Theme.faint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LatencyCard: View {
    @EnvironmentObject var net: NetMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Latency", icon: "timer")
            row("Router", net.gateway ?? "—", net.pingGateway)
            Divider().overlay(Theme.line)
            row("Internet", "1.1.1.1", net.pingInternet)
        }
        .card()
    }

    private func color(_ ms: Double?) -> Color {
        guard let ms else { return Theme.red }
        return ms < 30 ? Theme.mint : ms < 90 ? Theme.amber : Theme.red
    }

    private func row(_ title: String, _ host: String, _ s: PingStats) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Text(host).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.faint)
                Text("loss \(String(format: "%.0f", s.loss))% · jitter \(Fmt.ms(s.jitter)) ms")
                    .font(.system(size: 10)).foregroundStyle(s.loss > 2 ? Theme.amber : Theme.dim)
            }
            .frame(width: 122, alignment: .leading)
            Sparkline(values: s.history, color: color(s.avg))
                .frame(height: 34)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(Fmt.ms(s.last))
                    .font(.system(size: 18, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(color(s.last))
                Text("ms").font(.system(size: 10)).foregroundStyle(Theme.faint)
            }
            .frame(width: 58, alignment: .trailing)
        }
    }
}

struct AddressCard: View {
    @EnvironmentObject var wifi: WiFiMonitor
    @EnvironmentObject var net: NetMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("This Mac", icon: "laptopcomputer")
            KV("Name", net.hostname)
            KV("IPv4", net.ipv4 ?? "—", mono: true)
            KV("Subnet mask", net.mask ?? "—", mono: true)
            KV("Router", net.gateway ?? "—", mono: true)
            KV("DNS", net.dns.isEmpty ? "—" : net.dns.prefix(4).joined(separator: "\n"), mono: true)
            ForEach(Array(net.ipv6.prefix(3).enumerated()), id: \.offset) { i, a in
                KV(i == 0 ? "IPv6" : "", a, mono: true)
            }
            KV("Wi-Fi MAC", wifi.link.mac ?? "—", mono: true)
            KV("Access point", wifi.link.bssid ?? "hidden", mono: true)
            if let v = wifi.link.bssid.flatMap({ OUI.shared.vendor(mac: $0) }) { KV("AP vendor", v) }
            KV("Interface", "\(wifi.link.ifName) · \(wifi.link.mode)")
            KV("Regulatory domain", wifi.link.country ?? "—")
        }
        .card()
    }
}

struct InternetCard: View {
    @EnvironmentObject var net: NetMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Internet", icon: "globe") {
                IconButton(icon: "arrow.clockwise", spinning: net.publicLoading) { Task { await net.refreshPublic() } }
            }
            if let p = net.publicInfo {
                KV("Public IP", p.ip, mono: true)
                if let o = p.org { KV("Provider", o) }
                let place = [p.city, p.region, p.country].compactMap { $0 }.joined(separator: ", ")
                if !place.isEmpty { KV("Location", place) }
                if let h = p.hostname { KV("Reverse DNS", h, mono: true) }
                if let t = p.timezone { KV("Time zone", t) }
            } else {
                Text(net.publicLoading ? "Looking up…" : "Could not reach ipinfo.io")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
            }
        }
        .card()
    }
}

// MARK: - Right column

struct DeviceList: View {
    @EnvironmentObject var lan: LANScanner
    @Binding var selected: String?
    @Binding var search: String

    private var filtered: [LANDevice] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return lan.devices }
        return lan.devices.filter {
            [$0.name, $0.ip, $0.mac, $0.vendor ?? "", $0.kind.rawValue].joined(separator: " ").lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Devices", icon: "square.grid.2x2.fill") {
                Text("\(lan.devices.count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.mint)
            }
            SearchField(text: $search, prompt: "Name, IP, MAC, vendor")
            if lan.blocked {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        Image(systemName: "lock.shield.fill").foregroundStyle(Theme.amber)
                        Text("macOS is blocking the device scan")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                    }
                    Text("Turn on MNet under Privacy & Security → Local Network. Devices appear a few seconds later.")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Settings") { lan.openPrivacySettings() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.85))
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .background(Capsule().fill(Theme.amber))
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.amber.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.amber.opacity(0.3)))
            }
            if lan.devices.isEmpty {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for devices…").font(.system(size: 12)).foregroundStyle(Theme.dim)
                    Text("If macOS asks for Local Network access, allow it.")
                        .font(.system(size: 11)).foregroundStyle(Theme.faint).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(filtered) { d in
                            DeviceRow(device: d)
                                .onTapGesture { withAnimation(.snappy(duration: 0.25)) { selected = d.id } }
                        }
                    }
                }
                if lan.macsHidden {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "eye.slash").font(.system(size: 10)).foregroundStyle(Theme.faint)
                        Text("macOS is not sharing hardware (MAC) addresses with this app. Turn on the helper under Security to see them and the makers.")
                            .font(.system(size: 10.5)).foregroundStyle(Theme.faint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .card()
        .frame(maxHeight: .infinity)
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.faint)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.faint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

struct DeviceRow: View {
    let device: LANDevice
    @ViewState private var hover = false

    var body: some View {
        let kind = device.kind
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(kind.color.opacity(0.13))
                Image(systemName: kind.icon).font(.system(size: 13, weight: .medium)).foregroundStyle(kind.color)
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(device.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if device.isNew { Chip(text: "New", color: Theme.amber) }
                }
                Text([device.name == device.ip ? nil : device.ip,
                      device.isSelf ? nil : device.randomizedMAC ? "private MAC" : (device.vendor ?? device.upnp?.manufacturer),
                      device.name == device.ip ? (device.systemGuess ?? "no name advertised") : nil]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if device.online {
                if let rtt = device.rtt, !device.isSelf {
                    Text("\(Fmt.ms(rtt)) ms")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.dim)
                }
                Circle().fill(Theme.mint).frame(width: 6, height: 6)
            } else {
                Circle().fill(Theme.faint).frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(hover ? 0.07 : 0)))
        .opacity(device.online ? 1 : 0.5)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

struct DeviceInspector: View {
    let device: LANDevice
    let close: () -> Void
    @EnvironmentObject var lan: LANScanner
    @ViewState private var nameDraft = ""

    var body: some View {
        let kind = device.kind
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(kind.color.opacity(0.15))
                    Image(systemName: kind.icon).font(.system(size: 22, weight: .medium)).foregroundStyle(kind.color)
                }
                .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(device.name)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                    HStack(spacing: 5) {
                        Chip(text: kind.rawValue, color: kind.color)
                        Chip(text: device.online ? "Online" : "Offline", color: device.online ? Theme.mint : Theme.faint)
                        if device.isNew { Chip(text: "New", color: Theme.amber) }
                    }
                }
                Spacer(minLength: 0)
                IconButton(icon: "xmark", action: close)
            }

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if !device.isSelf {
                        VStack(spacing: 8) {
                            SearchFieldPlain(text: $nameDraft, prompt: "Give it a name: \(device.detectedName)", icon: "pencil") {
                                lan.rename(device.ip, to: nameDraft)
                            }
                            HStack(spacing: 8) {
                                Button {
                                    lan.setTrusted(device.ip, !device.trusted)
                                } label: {
                                    Label(device.trusted ? "Trusted" : "Mark as trusted",
                                          systemImage: device.trusted ? "checkmark.seal.fill" : "seal")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(device.trusted ? Theme.mint : Theme.text)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill((device.trusted ? Theme.mint : Color.white).opacity(0.09)))
                                }
                                .buttonStyle(.plain)
                                if !device.online {
                                    Button {
                                        lan.forget(device.ip)
                                        close()
                                    } label: {
                                        Label("Forget", systemImage: "trash")
                                            .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.red)
                                            .padding(.horizontal, 12).padding(.vertical, 6)
                                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.red.opacity(0.10)))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .onAppear { nameDraft = device.customName ?? "" }
                        .onChange(of: device.ip) { _, _ in nameDraft = device.customName ?? "" }
                    }
                    VStack(spacing: 0) {
                        KV("IP address", device.ip, mono: true)
                        if device.mac.isEmpty {
                            KV("MAC address", "hidden by macOS", color: Theme.dim)
                        } else {
                            KV("MAC address", device.mac, mono: true)
                            if device.randomizedMAC, !device.isSelf {
                                KV("Vendor", "Private (randomized) address", color: Theme.amber)
                            } else {
                                KV("Vendor", device.vendor ?? "Unknown")
                            }
                        }
                        if let m = device.upnp?.manufacturer { KV("Maker", m) }
                        if let h = device.hostname { KV("Hostname", h, mono: true) }
                        if let m = device.model { KV("Model", m) }
                        if let n = device.netbiosName { KV("NetBIOS name", n, mono: true) }
                        if let t = device.upnp?.deviceType { KV("UPnP type", t.components(separatedBy: ":").dropLast().last ?? t) }
                        if let sv = device.upnp?.server { KV("Software", sv) }
                        if let g = device.systemGuess, let ttl = device.ttl, !device.isSelf { KV("System (TTL \(ttl))", g) }
                        if !device.isSelf { KV("Latency", device.rtt.map { "\(Fmt.ms($0)) ms" } ?? "no ping reply") }
                        KV("First seen", Fmt.ago(device.firstSeen))
                        KV("Last seen", Fmt.ago(device.lastSeen))
                    }

                    if !device.services.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionTitle("Advertised services", icon: "bonjour")
                            ForEach(device.services.sorted { $0.prettyType < $1.prettyType }) { s in
                                HStack {
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(s.prettyType).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                                        Text(s.name).font(.system(size: 10)).foregroundStyle(Theme.faint).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(":\(s.port)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.dim)
                                }
                            }
                        }
                        let txt = mergedTXT
                        if !txt.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                SectionTitle("Service details", icon: "text.alignleft")
                                ForEach(txt, id: \.0) { k, v in KV(k, v, mono: true) }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle("Open ports", icon: "door.left.hand.open")
                        if let ports = device.openPorts {
                            if ports.isEmpty {
                                Text("None of \(PortCatalog.ports.count) common ports answered.")
                                    .font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                            } else {
                                ForEach(ports, id: \.self) { p in
                                    HStack {
                                        Text("\(p)").font(.system(size: 12, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(Theme.mint)
                                        Text(PortCatalog.names[p] ?? "").font(.system(size: 12)).foregroundStyle(Theme.text)
                                        Spacer()
                                    }
                                }
                            }
                        }
                        Button {
                            lan.scanPorts(device.ip)
                        } label: {
                            HStack(spacing: 6) {
                                if device.portScanning { ProgressView().controlSize(.mini) }
                                Text(device.portScanning ? "Probing…" : device.openPorts == nil ? "Check common ports" : "Check again")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(Theme.mint)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.mint.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                        .disabled(device.portScanning || !device.online)
                    }
                }
            }
        }
        .card()
        .frame(maxHeight: .infinity)
    }

    private var mergedTXT: [(String, String)] {
        var out: [String: String] = [:]
        for s in device.services {
            for (k, v) in s.txt where v.count <= 60 && out[k] == nil { out[k] = v }
        }
        return out.sorted { $0.key < $1.key }.prefix(18).map { ($0.key, $0.value) }
    }
}

/// Explains the optional root helper and installs or removes it.
struct HelperCard: View {
    @EnvironmentObject var lan: LANScanner

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("System helper", icon: "cpu") {
                Chip(text: lan.helperInstalled ? "Installed" : "Not installed", color: lan.helperInstalled ? Theme.mint : Theme.amber)
            }
            Text(lan.helperInstalled
                 ? "A system helper passes the address table and per-app traffic counters to MNet."
                 : "macOS gives apps an empty address table and no per-app traffic counters, so devices show no MAC address or maker and the Activity page stays empty. A small system helper fixes both.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            Text("What it is: a launchd job running as root that executes Apple's own arp and nettop tools every 5 seconds and writes their output to \(ARPHelper.outputDir). No other code runs as root. The two files are readable only by your user account.")
                .font(.system(size: 10.5)).foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
            if let e = lan.helperError {
                Text(e).font(.system(size: 11)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
            }
            Button {
                lan.helperInstalled ? lan.removeHelper() : lan.installHelper()
            } label: {
                Text(lan.helperInstalled ? "Remove helper…" : "Install helper… (asks for your password)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(lan.helperInstalled ? Theme.text : Color.black.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(lan.helperInstalled ? Color.white.opacity(0.08) : Theme.mint))
            }
            .buttonStyle(.plain)
        }
        .card()
    }
}
