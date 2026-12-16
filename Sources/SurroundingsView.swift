import SwiftUI

enum AirPage: String, CaseIterable {
    case live = "Live"
    case coverage = "Coverage"
    case history = "History"
}

enum AirLayer: String, CaseIterable {
    case wifi = "Wi-Fi"
    case bluetooth = "Bluetooth"
}

enum WiFiSort: String, CaseIterable {
    case signal = "Signal"
    case name = "Name"
    case channel = "Channel"
}

struct SurroundingsView: View {
    @EnvironmentObject var wifi: WiFiMonitor
    @EnvironmentObject var bt: BluetoothScanner
    @ViewState private var layer: AirLayer = .wifi
    @ViewState private var selected: String?
    @ViewState private var search = ""
    @ViewState private var sort: WiFiSort = .signal
    @ViewState private var band: Band = .g5
    @ViewState private var bandPicked = false

    private var blips: [RadarBlip] {
        switch layer {
        case .wifi:
            return wifi.networks.map {
                RadarBlip(id: $0.id, label: $0.name, rssi: $0.rssi, color: $0.isMine ? Theme.mint : $0.band.color, mine: $0.isMine)
            }
        case .bluetooth:
            return bt.devices.map {
                RadarBlip(id: $0.id, label: $0.title, rssi: $0.rssi,
                          color: $0.tracker != nil ? Theme.amber : $0.companyID == 0x004C ? Theme.cyan : Theme.violet, mine: false)
            }
        }
    }

    @ViewState private var page: AirPage = .live

    var body: some View {
        VStack(spacing: 12) {
            PageBar(options: AirPage.allCases, label: \.rawValue, selection: $page)
            switch page {
            case .live: live
            case .coverage: CoverageView()
            case .history:
                HStack(alignment: .top, spacing: 14) {
                    TimelineCard().frame(maxWidth: .infinity, maxHeight: .infinity)
                    ChannelAdviceCard().frame(width: 400).frame(maxHeight: .infinity)
                }
            }
        }
    }

    private var live: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 14) {
                radarCard
                if layer == .wifi { spectrumCard } else { BluetoothSummary() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 14) {
                if layer == .wifi {
                    if let id = selected, let n = wifi.networks.first(where: { $0.id == id }) {
                        WiFiDetail(network: n) { withAnimation(.snappy(duration: 0.25)) { selected = nil } }
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    WiFiList(selected: $selected, search: $search, sort: $sort)
                } else {
                    if let id = selected, let d = bt.devices.first(where: { $0.id == id }) {
                        BTDetail(device: d) { withAnimation(.snappy(duration: 0.25)) { selected = nil } }
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    BTList(selected: $selected, search: $search)
                }
            }
            .frame(width: 400)
        }
        .onChange(of: layer) { _, new in
            selected = nil
            search = ""
            if new == .bluetooth { bt.start() }
        }
        .onChange(of: wifi.link.band) { _, new in
            if !bandPicked, new != .unknown { band = new }
        }
        .onAppear {
            if !bandPicked, wifi.link.band != .unknown { band = wifi.link.band }
        }
    }

    private var radarCard: some View {
        VStack(spacing: 6) {
            SectionTitle("Around you", icon: "scope") {
                if layer == .wifi {
                    Text(wifi.scanning ? "scanning…" : wifi.lastScan.map { "updated \(Fmt.ago($0))" } ?? "")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                    IconButton(icon: "arrow.clockwise", spinning: wifi.scanning) { Task { await wifi.scan() } }
                } else {
                    Text(bt.stateText).font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
                Pill(options: AirLayer.allCases, label: \.rawValue, selection: $layer)
            }
            ZStack(alignment: .bottomLeading) {
                RadarView(blips: blips, selected: $selected)
                VStack(alignment: .leading, spacing: 4) {
                    if layer == .wifi {
                        legend(Theme.mint, "Your network")
                        legend(Theme.amber, "2.4 GHz")
                        legend(Theme.cyan, "5 GHz")
                        legend(Theme.violet, "6 GHz")
                    } else {
                        legend(Theme.cyan, "Apple")
                        legend(Theme.violet, "Other")
                        legend(Theme.amber, "Tracker")
                    }
                }
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Distance from centre = signal strength")
                    Text("Direction is not measurable, so angle is arbitrary")
                }
                .font(.system(size: 10))
                .foregroundStyle(Theme.faint)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .card()
        .frame(maxHeight: .infinity)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(t).font(.system(size: 10.5)).foregroundStyle(Theme.dim)
        }
    }

    private var spectrumCard: some View {
        VStack(spacing: 6) {
            SectionTitle("Channel usage", icon: "waveform.path.ecg") {
                if let best = SpectrumView.clearest(wifi.networks, band: band) {
                    HStack(spacing: 4) {
                        Text("Quietest channel").font(.system(size: 11)).foregroundStyle(Theme.dim)
                        Text("\(best)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Theme.mint)
                        if wifi.link.band == band, wifi.link.channel != 0 {
                            Text("· you are on \(wifi.link.channel)").font(.system(size: 11)).foregroundStyle(Theme.dim)
                        }
                    }
                }
                Pill(options: [Band.g2, .g5, .g6], label: \.rawValue,
                     selection: Binding(get: { band }, set: { band = $0; bandPicked = true }))
            }
            SpectrumView(networks: wifi.networks, band: band, selected: selected)
        }
        .card()
        .frame(height: 250)
    }
}

/// Secondary navigation inside a tab.
struct PageBar<T: Hashable>: View {
    let options: [T]
    let label: KeyPath<T, String>
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 18) {
            ForEach(options, id: \.self) { o in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = o }
                } label: {
                    VStack(spacing: 4) {
                        Text(o[keyPath: label])
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(selection == o ? Theme.text : Theme.dim)
                        Capsule().fill(selection == o ? Theme.mint : .clear).frame(height: 2)
                    }
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 6)
    }
}

/// Small segmented control.
struct Pill<T: Hashable>: View {
    let options: [T]
    let label: KeyPath<T, String>
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options, id: \.self) { o in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = o }
                } label: {
                    Text(o[keyPath: label])
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(selection == o ? Color.black.opacity(0.85) : Theme.dim)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(selection == o ? Theme.mint : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.06)))
    }
}

// MARK: - Wi-Fi list and detail

struct WiFiList: View {
    @EnvironmentObject var wifi: WiFiMonitor
    @Binding var selected: String?
    @Binding var search: String
    @Binding var sort: WiFiSort

    private var rows: [WiFiNetwork] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        var list = wifi.networks
        if !q.isEmpty {
            list = list.filter {
                [$0.name, $0.bssid ?? "", $0.vendor ?? "", $0.security, "\($0.channel)"]
                    .joined(separator: " ").lowercased().contains(q)
            }
        }
        switch sort {
        case .signal: return list.sorted { $0.rssi > $1.rssi }
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .channel: return list.sorted { ($0.band.rawValue, $0.channel) < ($1.band.rawValue, $1.channel) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Networks", icon: "wifi") {
                Text("\(wifi.networks.count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(Theme.mint)
                Pill(options: WiFiSort.allCases, label: \.rawValue, selection: $sort)
            }
            SearchField(text: $search, prompt: "Name, BSSID, vendor, channel")
            if wifi.networks.isEmpty {
                VStack(spacing: 8) {
                    if let e = wifi.scanError {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.amber)
                        Text(e).font(.system(size: 12)).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Scanning the air…").font(.system(size: 12)).foregroundStyle(Theme.dim)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 3) {
                        ForEach(rows) { n in
                            WiFiRow(network: n, selected: n.id == selected)
                                .onTapGesture {
                                    withAnimation(.snappy(duration: 0.25)) { selected = selected == n.id ? nil : n.id }
                                }
                        }
                    }
                }
            }
        }
        .card()
        .frame(maxHeight: .infinity)
    }
}

struct WiFiRow: View {
    let network: WiFiNetwork
    let selected: Bool
    @ViewState private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            SignalBars(rssi: network.rssi).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(network.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(network.ssid?.isEmpty == false ? Theme.text : Theme.dim)
                        .italic(network.ssid?.isEmpty != false)
                        .lineLimit(1)
                    if network.isCurrent {
                        Chip(text: "Connected", color: Theme.mint)
                    } else if network.isMine {
                        Chip(text: "Yours", color: Theme.mint)
                    }
                }
                HStack(spacing: 5) {
                    Text("ch \(network.channel)").foregroundStyle(network.band.color)
                    Text("·")
                    Text("\(network.width) MHz")
                    if let v = network.vendor {
                        Text("·")
                        Text(v).lineLimit(1)
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 4)
            Image(systemName: network.securityLevel == 0 ? "lock.open.fill" : "lock.fill")
                .font(.system(size: 10))
                .foregroundStyle(network.securityColor)
                .help(network.security)
            Text("\(network.rssi)")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.signal(network.rssi))
                .frame(width: 30, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(selected ? Theme.mint.opacity(0.12) : Color.white.opacity(hover ? 0.07 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

struct WiFiDetail: View {
    let network: WiFiNetwork
    let close: () -> Void

    var body: some View {
        let n = network
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(n.name)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Chip(text: n.band.rawValue, color: n.band.color)
                        if let g = n.generation { Chip(text: g, color: Theme.cyan) }
                        Chip(text: n.security, color: n.securityColor, icon: n.securityLevel == 0 ? "lock.open.fill" : "lock.fill")
                    }
                }
                Spacer()
                IconButton(icon: "xmark", action: close)
            }
            HStack(spacing: 7) {
                StatTile(label: "Signal", value: "\(n.rssi)", unit: "dBm", color: Theme.signal(n.rssi))
                StatTile(label: "SNR", value: "\(n.rssi - n.noise)", unit: "dB")
                StatTile(label: "Channel", value: "\(n.channel)", unit: "\(n.width) MHz")
            }
            Sparkline(values: n.history, color: Theme.signal(n.rssi), range: -100...(-25))
                .frame(height: 38)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    KV("BSSID", n.bssid ?? "hidden (needs Location access)", mono: true)
                    KV("Vendor", n.vendor ?? (n.bssid.map(MAC.isRandomized) == true ? "Locally administered address" : "Unknown"))
                    KV("Frequency", "\(n.frequency) MHz")
                    KV("Noise", "\(n.noise) dBm")
                    if let d = n.distance { KV("Distance (open air)", Fmt.distance(d)) }
                    KV("Standards", n.phyModes.isEmpty ? "—" : n.phyModes.joined(separator: ", "))
                    if let s = n.stations { KV("Connected clients", "\(s)") }
                    if let u = n.utilization { KV("Channel busy", String(format: "%.0f%%", u * 100),
                                                  color: u > 0.6 ? Theme.red : u > 0.3 ? Theme.amber : Theme.text) }
                    KV("Beacon interval", "\(n.beaconInterval) TU")
                    if let c = n.country { KV("Country", c) }
                    let extras = [n.wps ? "WPS" : nil, n.dot11k ? "802.11k" : nil, n.dot11r ? "802.11r" : nil,
                                  n.dot11v ? "802.11v" : nil, n.ibss ? "Ad-hoc" : nil].compactMap { $0 }
                    if !extras.isEmpty { KV("Features", extras.joined(separator: ", "), color: n.wps ? Theme.amber : Theme.text) }
                    KV("First seen", Fmt.ago(n.firstSeen))
                    KV("Last seen", Fmt.ago(n.lastSeen))
                }
            }
            .frame(maxHeight: 190)
        }
        .card()
    }
}

// MARK: - Bluetooth

struct BTList: View {
    @EnvironmentObject var bt: BluetoothScanner
    @Binding var selected: String?
    @Binding var search: String

    private var rows: [BTDevice] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return bt.devices }
        return bt.devices.filter { [$0.title, $0.company ?? "", $0.appleType ?? ""].joined(separator: " ").lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Bluetooth devices", icon: "dot.radiowaves.right") {
                Text("\(bt.devices.count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(Theme.mint)
            }
            SearchField(text: $search, prompt: "Name, maker, type")
            if bt.devices.isEmpty {
                VStack(spacing: 8) {
                    if bt.state == .poweredOn || bt.state == .unknown || bt.state == .resetting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.amber)
                    }
                    Text(bt.stateText).font(.system(size: 12)).foregroundStyle(Theme.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 3) {
                        ForEach(rows) { d in
                            HStack(spacing: 10) {
                                Image(systemName: d.category.icon)
                                    .font(.system(size: 12)).foregroundStyle(d.tracker != nil ? Theme.amber : Theme.dim)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text(d.title)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(d.name == nil && d.model == nil ? Theme.dim : Theme.text)
                                            .lineLimit(1)
                                        if d.tracker != nil { Chip(text: "Tracker", color: Theme.amber) }
                                    }
                                    Text([d.company, d.battery.map { "battery \($0)" }, d.distance.map(Fmt.distance)]
                                            .compactMap { $0 }.joined(separator: " · "))
                                        .font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text("\(d.rssi)")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Theme.signal(d.rssi - 10))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(d.id == selected ? Theme.mint.opacity(0.12) : .clear))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                withAnimation(.snappy(duration: 0.25)) { selected = selected == d.id ? nil : d.id }
                            }
                        }
                    }
                }
            }
        }
        .card()
        .frame(maxHeight: .infinity)
    }
}

struct BTDetail: View {
    let device: BTDevice
    let close: () -> Void

    var body: some View {
        let d = device
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(d.title).font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.text).lineLimit(1)
                    HStack(spacing: 5) {
                        if let c = d.company { Chip(text: c, color: Theme.cyan) }
                        if let t = d.appleType { Chip(text: t, color: Theme.violet) }
                    }
                }
                Spacer()
                IconButton(icon: "xmark", action: close)
            }
            Sparkline(values: d.history, color: Theme.violet, range: -105...(-30)).frame(height: 38)
            VStack(spacing: 0) {
                KV("Kind", d.category.label)
                if let m = d.model { KV("Model", m) }
                if let b = d.battery { KV("Battery", b) }
                if let t = d.tracker { KV("Tracker", t, color: Theme.amber) }
                KV("In range for", d.minutesNearby < 1 ? "under a minute" : "\(d.minutesNearby) min")
                KV("Signal", "\(d.rssi) dBm")
                if let m = d.distance { KV("Distance (rough)", Fmt.distance(m)) }
                if let c = d.connectable { KV("Connectable", c ? "Yes" : "No") }
                if let t = d.txPower { KV("Tx power", "\(t) dBm") }
                if !d.services.isEmpty {
                    KV("Services", d.services.prefix(5).map { BTCatalog.services[$0] ?? $0 }.joined(separator: "\n"))
                }
                KV("Identifier", String(d.id.prefix(18)) + "…", mono: true)
                KV("First seen", Fmt.ago(d.firstSeen))
                KV("Last seen", Fmt.ago(d.lastSeen))
            }
            Text("macOS gives apps a per-Mac identifier, not the real Bluetooth address.")
                .font(.system(size: 10)).foregroundStyle(Theme.faint)
        }
        .card()
    }
}

struct BluetoothSummary: View {
    @EnvironmentObject var bt: BluetoothScanner

    var body: some View {
        let groups = Dictionary(grouping: bt.devices) { $0.company ?? "Unknown maker" }
            .map { ($0.key, $0.value.count) }
            .sorted { $0.1 > $1.1 }
        let top = groups.first?.1 ?? 1
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Who is broadcasting", icon: "chart.bar.fill") {
                Text("\(bt.devices.filter { $0.rssi > -70 }.count) within a few metres")
                    .font(.system(size: 11)).foregroundStyle(Theme.dim)
            }
            let trackers = bt.devices.filter { $0.tracker != nil }
            if !trackers.isEmpty {
                let lingering = trackers.filter { $0.minutesNearby >= 10 }.count
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "tag.fill").font(.system(size: 11)).foregroundStyle(Theme.amber)
                    Text("\(trackers.count) location tracker\(trackers.count == 1 ? "" : "s") in range"
                         + (lingering > 0 ? ", \(lingering) for over 10 minutes" : "")
                         + ". Trackers that belong to people nearby are normal; one that stays with you everywhere is not.")
                        .font(.system(size: 11)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.amber.opacity(0.10)))
            }
            if groups.isEmpty {
                Text(bt.stateText).font(.system(size: 12)).foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(groups.prefix(8), id: \.0) { name, count in
                            HStack(spacing: 10) {
                                Text(name).font(.system(size: 11.5)).foregroundStyle(Theme.text)
                                    .frame(width: 150, alignment: .leading).lineLimit(1)
                                GeometryReader { g in
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(LinearGradient(colors: [Theme.violet, Theme.cyan], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: max(g.size.width * CGFloat(count) / CGFloat(top), 4))
                                }
                                .frame(height: 9)
                                Text("\(count)").font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Theme.dim).frame(width: 26, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
        .card()
        .frame(height: 250)
    }
}
