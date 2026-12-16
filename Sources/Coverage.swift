import SwiftUI
import Foundation

/// One signal measurement taken at a place in the house.
struct Spot: Codable, Identifiable {
    var id = UUID()
    var name: String
    var rssi: Int
    var noise: Int
    var rate: Double
    var ping: Double?
    var channel: Int
    var band: String
    var bssid: String?
    var network: String?
    var date = Date()
    var x = 0.5                 // position on the sketch, 0...1
    var y = 0.5
}

@MainActor
final class Coverage: ObservableObject {
    @Published var spots: [Spot] = Store.load("coverage.json", as: [Spot].self) ?? []
    @Published var measuring = false
    @Published var progress = 0.0

    func save() { Store.save(spots, "coverage.json") }

    /// Averages the link for five seconds, so one unlucky reading does not decide the result.
    func measure(name: String, wifi: WiFiMonitor, net: NetMonitor) async {
        guard !measuring, wifi.link.connected else { return }
        measuring = true
        progress = 0
        defer { measuring = false }
        var rssi: [Int] = [], noise: [Int] = [], rate: [Double] = []
        for i in 0..<5 {
            let l = wifi.link
            if l.connected {
                rssi.append(l.rssi); noise.append(l.noise); rate.append(l.txRate)
            }
            progress = Double(i + 1) / 5
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard !rssi.isEmpty else { return }
        let l = wifi.link
        let label = name.trimmingCharacters(in: .whitespaces)
        // New spots fan out around the middle so they do not stack on top of each other.
        let angle = Double(spots.count) * 2.4
        let radius = 0.12 + 0.035 * Double(spots.count % 7)
        spots.append(Spot(name: label.isEmpty ? "Spot \(spots.count + 1)" : label,
                          rssi: rssi.reduce(0, +) / rssi.count,
                          noise: noise.reduce(0, +) / noise.count,
                          rate: rate.reduce(0, +) / Double(rate.count),
                          ping: net.pingGateway.last,
                          channel: l.channel, band: l.band.rawValue, bssid: l.bssid, network: l.ssid,
                          x: min(max(0.5 + radius * cos(angle), 0.08), 0.92),
                          y: min(max(0.5 + radius * sin(angle), 0.1), 0.9)))
        save()
    }

    func remove(_ id: UUID) {
        spots.removeAll { $0.id == id }
        save()
    }
}

struct CoverageView: View {
    @EnvironmentObject var coverage: Coverage
    @EnvironmentObject var wifi: WiFiMonitor
    @EnvironmentObject var net: NetMonitor
    @ViewState private var name = ""
    @ViewState private var selected: UUID?
    @ViewState private var dragStart: (UUID, Double, Double)?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 6) {
                SectionTitle("Coverage sketch", icon: "map") {
                    Text("Drag each spot to where it is in your home").font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
                GeometryReader { geo in
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(0.02))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 5])))
                        // Soft blobs first, so they blend into a rough heat map.
                        ForEach(coverage.spots) { s in
                            Circle()
                                .fill(RadialGradient(colors: [Theme.signal(s.rssi).opacity(0.42), .clear],
                                                     center: .center, startRadius: 0, endRadius: 130))
                                .frame(width: 260, height: 260)
                                .position(x: geo.size.width * s.x, y: geo.size.height * s.y)
                                .blendMode(.plusLighter)
                                .allowsHitTesting(false)
                        }
                        ForEach(coverage.spots) { s in
                            VStack(spacing: 3) {
                                ZStack {
                                    Circle().fill(Theme.bg1)
                                    Circle().strokeBorder(Theme.signal(s.rssi), lineWidth: selected == s.id ? 2.5 : 1.5)
                                    Text("\(s.rssi)")
                                        .font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit()
                                        .foregroundStyle(Theme.signal(s.rssi))
                                }
                                .frame(width: 44, height: 44)
                                .shadow(color: Theme.signal(s.rssi).opacity(0.5), radius: selected == s.id ? 12 : 5)
                                Text(s.name)
                                    .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.text)
                                    .lineLimit(1).frame(width: 110)
                            }
                            .position(x: geo.size.width * s.x, y: geo.size.height * s.y + 8)
                            .gesture(
                                DragGesture(minimumDistance: 2)
                                    .onChanged { v in
                                        if dragStart?.0 != s.id { dragStart = (s.id, s.x, s.y) }
                                        guard let start = dragStart, let i = coverage.spots.firstIndex(where: { $0.id == s.id }) else { return }
                                        coverage.spots[i].x = min(max(start.1 + v.translation.width / geo.size.width, 0.04), 0.96)
                                        coverage.spots[i].y = min(max(start.2 + v.translation.height / geo.size.height, 0.06), 0.92)
                                    }
                                    .onEnded { _ in
                                        dragStart = nil
                                        coverage.save()
                                    }
                            )
                            .onTapGesture { selected = selected == s.id ? nil : s.id }
                        }
                        if coverage.spots.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "figure.walk").font(.system(size: 26)).foregroundStyle(Theme.faint)
                                Text("Carry the Mac to a room, name it on the right, and measure.\nRepeat around the house to see where the signal is weak.")
                                    .font(.system(size: 12)).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                            }
                        }
                    }
                }
            }
            .card()
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Measure here", icon: "dot.scope")
                    HStack(spacing: 10) {
                        Text(wifi.link.connected ? "\(wifi.link.rssi)" : "—")
                            .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(wifi.link.connected ? Theme.signal(wifi.link.rssi) : Theme.faint)
                            .contentTransition(.numericText())
                        VStack(alignment: .leading, spacing: 1) {
                            Text("dBm right now").font(.system(size: 11)).foregroundStyle(Theme.dim)
                            Text(wifi.link.connected ? Theme.quality(wifi.link.rssi) : "Not connected")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                        }
                    }
                    SearchFieldPlain(text: $name, prompt: "Room or place, e.g. Kitchen", icon: "mappin") { measure() }
                    Button(action: measure) {
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.mint.opacity(coverage.measuring ? 0.25 : 1))
                            if coverage.measuring {
                                GeometryReader { g in
                                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.mint)
                                        .frame(width: g.size.width * coverage.progress)
                                        .animation(.linear(duration: 1), value: coverage.progress)
                                }
                            }
                            Text(coverage.measuring ? "Measuring, hold still…" : "Measure (5 s)")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.black.opacity(0.85))
                                .frame(maxWidth: .infinity)
                        }
                        .frame(height: 30)
                    }
                    .buttonStyle(.plain)
                    .disabled(coverage.measuring || !wifi.link.connected)
                }
                .card()

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Measurements", icon: "list.number") {
                        Text("\(coverage.spots.count)").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(Theme.mint)
                    }
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 4) {
                            ForEach(coverage.spots.sorted { $0.rssi > $1.rssi }) { s in
                                HStack(spacing: 10) {
                                    SignalBars(rssi: s.rssi).frame(width: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(s.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                        Text("SNR \(s.rssi - s.noise) dB · \(String(format: "%.0f", s.rate)) Mb/s · ch \(s.channel)"
                                             + (s.ping.map { " · \(Fmt.ms($0)) ms" } ?? ""))
                                            .font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    Text("\(s.rssi)").font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(Theme.signal(s.rssi))
                                    Button { coverage.remove(s.id) } label: {
                                        Image(systemName: "trash").font(.system(size: 10)).foregroundStyle(Theme.faint)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(selected == s.id ? Theme.mint.opacity(0.12) : .clear))
                                .contentShape(Rectangle())
                                .onTapGesture { selected = selected == s.id ? nil : s.id }
                                .help("\(s.network ?? "") \(s.bssid ?? "") · \(s.band) · measured \(s.date.formatted(date: .abbreviated, time: .shortened))")
                            }
                        }
                    }
                }
                .card()
                .frame(maxHeight: .infinity)
            }
            .frame(width: 360)
        }
    }

    private func measure() {
        let n = name
        name = ""
        Task { await coverage.measure(name: n, wifi: wifi, net: net) }
    }
}
