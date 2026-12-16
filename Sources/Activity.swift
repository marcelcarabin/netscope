import SwiftUI
import Foundation

struct AppUsage: Identifiable {
    let id: String              // "name.pid"
    let name: String
    var down = 0.0              // bytes / s
    var up = 0.0
    var totalDown: UInt64 = 0   // since the page was opened
    var totalUp: UInt64 = 0
}

/// Per-process traffic, sampled from the system `nettop` tool while the page is open.
@MainActor
final class AppTraffic: ObservableObject {
    @Published var apps: [AppUsage] = []
    @Published var failed = false

    private var last: [String: (UInt64, UInt64)] = [:]
    private var totals: [String: (UInt64, UInt64)] = [:]
    private var lastTime = Date()
    private var loop: Task<Void, Never>?

    func start() {
        guard loop == nil else { return }
        last = [:]
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private func sample() async {
        // One CSV snapshot: ",bytes_in,bytes_out," then "name.pid,123,456," per process. Counters are cumulative.
        var out = await Shell.run("/usr/bin/nettop", ["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"], timeout: 5)
        var now = Date()
        // macOS returns nothing to ordinary apps; the optional root helper leaves its own snapshot.
        if out.isEmpty, let snap = ARPHelper.freshFile(ARPHelper.nettopPath, maxAge: 30) {
            guard snap.date != lastTime else { return }       // same snapshot as last time
            out = snap.text
            now = snap.date
        }
        var current: [String: (UInt64, UInt64)] = [:]
        for line in out.split(separator: "\n").dropFirst() {
            let c = line.split(separator: ",", omittingEmptySubsequences: false)
            guard c.count >= 3, let i = UInt64(c[1]), let o = UInt64(c[2]) else { continue }
            current[String(c[0])] = (i, o)
        }
        failed = current.isEmpty
        guard !current.isEmpty else { return }
        let dt = now.timeIntervalSince(lastTime)
        var list: [AppUsage] = []
        if !last.isEmpty, dt > 0.3 {
            for (key, v) in current {
                guard let p = last[key], v.0 >= p.0, v.1 >= p.1 else { continue }
                let di = v.0 - p.0, d0 = v.1 - p.1
                var t = totals[key] ?? (0, 0)
                t.0 += di; t.1 += d0
                totals[key] = t
                guard t.0 + t.1 > 0 else { continue }
                // "Google Chrome H.1234" -> "Google Chrome H"
                let name = key.split(separator: ".").dropLast().joined(separator: ".")
                list.append(AppUsage(id: key, name: name.isEmpty ? key : name,
                                     down: Double(di) / dt, up: Double(d0) / dt, totalDown: t.0, totalUp: t.1))
            }
            apps = list.sorted { ($0.down + $0.up, $0.totalDown + $0.totalUp) > ($1.down + $1.up, $1.totalDown + $1.totalUp) }
        }
        last = current
        lastTime = now
    }
}

struct AppTrafficCard: View {
    @EnvironmentObject var traffic: AppTraffic

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Apps using the network", icon: "square.stack.3d.up.fill") {
                Text("all interfaces").font(.system(size: 10.5)).foregroundStyle(Theme.faint)
            }
            if traffic.failed {
                Text("macOS does not give apps per-process statistics.\nInstall the helper under Security to see them here.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if traffic.apps.isEmpty {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Sampling…").font(.system(size: 12)).foregroundStyle(Theme.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let peak = max(traffic.apps.map { $0.down + $0.up }.max() ?? 1, 10_000)
                HStack {
                    Text("Process").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Down").frame(width: 78, alignment: .trailing)
                    Text("Up").frame(width: 78, alignment: .trailing)
                    Text("Session").frame(width: 82, alignment: .trailing)
                }
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.faint)
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(traffic.apps.prefix(40)) { app in
                            VStack(spacing: 3) {
                                HStack {
                                    Text(app.name)
                                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    rate(app.down, Theme.mint).frame(width: 78, alignment: .trailing)
                                    rate(app.up, Theme.violet).frame(width: 78, alignment: .trailing)
                                    Text(Fmt.bytes(app.totalDown + app.totalUp))
                                        .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.dim)
                                        .frame(width: 82, alignment: .trailing)
                                }
                                GeometryReader { g in
                                    HStack(spacing: 1) {
                                        Capsule().fill(Theme.mint.opacity(0.8))
                                            .frame(width: g.size.width * app.down / peak)
                                        Capsule().fill(Theme.violet.opacity(0.8))
                                            .frame(width: g.size.width * app.up / peak)
                                        Spacer(minLength: 0)
                                    }
                                }
                                .frame(height: 3)
                            }
                        }
                    }
                }
            }
        }
        .card()
        .onAppear { traffic.start() }
        .onDisappear { traffic.stop() }
    }

    private func rate(_ v: Double, _ color: Color) -> some View {
        let (n, u) = Fmt.rate(v)
        return Text(v < 1 ? "—" : "\(n) \(u)")
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(v < 1 ? Theme.faint : color)
    }
}

struct EventLogCard: View {
    @EnvironmentObject var wifi: WiFiMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Connection log", icon: "list.bullet.rectangle") {
                if !wifi.events.isEmpty {
                    Button("Clear") { wifi.clearEvents() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.dim)
                }
            }
            if wifi.events.isEmpty {
                Text("Access point changes, disconnects and signal drops are recorded here while the app is open.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(wifi.events) { e in
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: e.icon)
                                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(e.color)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(e.color.opacity(0.14)))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(e.text).font(.system(size: 12)).foregroundStyle(Theme.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(e.date.formatted(date: .abbreviated, time: .standard))
                                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.faint)
                                }
                            }
                        }
                    }
                }
            }
        }
        .card()
    }
}
