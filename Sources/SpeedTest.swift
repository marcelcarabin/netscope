import SwiftUI
import Foundation

struct SpeedResult: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var down: Double            // Mb/s
    var up: Double
    var ping: Double            // ms
    var jitter: Double
    var network: String?
}

/// Counts bytes moved by every task of a session and restarts tasks that finish early,
/// so the link stays loaded for the whole measurement.
private final class Meter: NSObject, URLSessionDataDelegate {
    private let lock = NSLock()
    private var bytes: Int64 = 0
    var restart: ((URLSession) -> Void)?
    var stopped = false

    var total: Int64 {
        lock.lock(); defer { lock.unlock() }
        return bytes
    }

    private func add(_ n: Int64) {
        lock.lock(); bytes += n; lock.unlock()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if restart != nil, dataTask.originalRequest?.httpMethod != "POST" { add(Int64(data.count)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        add(bytesSent)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if !stopped, error == nil { restart?(session) }
    }
}

/// Measures the internet connection against Cloudflare's public speed-test endpoints.
@MainActor
final class SpeedTest: ObservableObject {
    enum Phase: Equatable {
        case idle, ping, download, upload, done
        case failed(String)
    }

    @Published var phase: Phase = .idle
    @Published var live = 0.0                   // Mb/s during the running phase
    @Published var samples: [Double?] = []
    @Published var down: Double?
    @Published var up: Double?
    @Published var ping: Double?
    @Published var jitter: Double?
    @Published var history: [SpeedResult] = Store.load("speedtests.json", as: [SpeedResult].self) ?? []

    private static let base = "https://speed.cloudflare.com"
    var running: Bool { phase == .ping || phase == .download || phase == .upload }

    func run(network: String?) async {
        guard !running else { return }
        down = nil; up = nil; ping = nil; jitter = nil
        samples = []
        live = 0

        phase = .ping
        guard let latency = await measurePing() else {
            phase = .failed("Could not reach the test server.")
            return
        }
        ping = latency.0
        jitter = latency.1

        phase = .download
        let d = await load(upload: false)
        down = d
        samples = []

        phase = .upload
        let u = await load(upload: true)
        up = u
        live = 0

        guard d > 0 || u > 0 else {
            phase = .failed("The test server did not send data.")
            return
        }
        history.insert(SpeedResult(down: d, up: u, ping: latency.0, jitter: latency.1, network: network), at: 0)
        if history.count > 60 { history.removeLast(history.count - 60) }
        Store.save(history, "speedtests.json")
        phase = .done
    }

    /// Round-trip time of tiny requests over one warm connection: (best, average change between samples).
    private func measurePing() async -> (Double, Double)? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        guard let url = URL(string: "\(Self.base)/__down?bytes=0") else { return nil }
        var times: [Double] = []
        for i in 0..<8 {
            var req = URLRequest(url: url)
            req.timeoutInterval = 4
            let t0 = DispatchTime.now().uptimeNanoseconds
            guard (try? await session.data(for: req)) != nil else { continue }
            // The first request pays for the TLS handshake.
            if i > 0 { times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000) }
        }
        guard times.count >= 3, let best = times.min() else { return nil }
        var diff = 0.0
        for i in 1..<times.count { diff += abs(times[i] - times[i - 1]) }
        return (best, diff / Double(times.count - 1))
    }

    /// Four parallel streams for eight seconds. The first second is ramp-up and is left out of the result.
    private func load(upload: Bool) async -> Double {
        let meter = Meter()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: cfg, delegate: meter, delegateQueue: nil)
        let payload = upload ? Data(count: 4_000_000) : Data()
        let start: (URLSession) -> Void = { s in
            if upload {
                var req = URLRequest(url: URL(string: "\(Self.base)/__up")!)
                req.httpMethod = "POST"
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                s.uploadTask(with: req, from: payload).resume()
            } else {
                s.dataTask(with: URL(string: "\(Self.base)/__down?bytes=25000000")!).resume()
            }
        }
        meter.restart = start
        for _ in 0..<4 { start(session) }

        let t0 = Date()
        var last = (time: t0, bytes: Int64(0))
        var afterRamp: (time: Date, bytes: Int64)?
        while Date().timeIntervalSince(t0) < 8 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let now = Date()
            let total = meter.total
            live = Double(total - last.bytes) * 8 / now.timeIntervalSince(last.time) / 1_000_000
            samples.append(live)
            last = (now, total)
            if afterRamp == nil, now.timeIntervalSince(t0) >= 1 { afterRamp = (now, total) }
        }
        meter.stopped = true
        session.invalidateAndCancel()
        guard let ramp = afterRamp, last.time > ramp.time else { return 0 }
        return Double(last.bytes - ramp.bytes) * 8 / last.time.timeIntervalSince(ramp.time) / 1_000_000
    }
}

// MARK: - View

struct SpeedTestCard: View {
    @EnvironmentObject var speed: SpeedTest
    @EnvironmentObject var wifi: WiFiMonitor

    private var title: String {
        switch speed.phase {
        case .idle: return "Ready"
        case .ping: return "Measuring latency"
        case .download: return "Download"
        case .upload: return "Upload"
        case .done: return "Finished"
        case .failed(let m): return m
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Speed test", icon: "speedometer") {
                Text("against speed.cloudflare.com").font(.system(size: 10.5)).foregroundStyle(Theme.faint)
            }
            HStack(alignment: .center, spacing: 18) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.07), lineWidth: 8)
                    if speed.running {
                        Circle()
                            .trim(from: 0, to: min(max(log10(max(speed.live, 1)) / 3, 0.02), 1))   // 1 Mb/s … 1 Gb/s
                            .stroke(speed.phase == .upload ? Theme.violet : Theme.mint,
                                    style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.easeOut(duration: 0.25), value: speed.live)
                    }
                    VStack(spacing: 0) {
                        Text(speed.running ? (speed.phase == .ping ? "…" : String(format: "%.0f", speed.live))
                                           : (speed.down.map { String(format: "%.0f", $0) } ?? "GO"))
                            .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(Theme.text)
                        Text(speed.running || speed.down != nil ? "Mb/s" : "")
                            .font(.system(size: 10)).foregroundStyle(Theme.faint)
                    }
                }
                .frame(width: 118, height: 118)
                .contentShape(Circle())
                .onTapGesture { Task { await speed.run(network: wifi.link.ssid) } }

                VStack(alignment: .leading, spacing: 10) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle({ if case .failed = speed.phase { return Theme.red } else { return Theme.text } }())
                    HStack(spacing: 7) {
                        StatTile(label: "Download", value: speed.down.map { String(format: "%.1f", $0) } ?? "—", unit: "Mb/s", color: Theme.mint)
                        StatTile(label: "Upload", value: speed.up.map { String(format: "%.1f", $0) } ?? "—", unit: "Mb/s", color: Theme.violet)
                    }
                    HStack(spacing: 7) {
                        StatTile(label: "Latency", value: Fmt.ms(speed.ping), unit: "ms")
                        StatTile(label: "Jitter", value: Fmt.ms(speed.jitter), unit: "ms")
                    }
                }
            }
            if speed.running, speed.phase != .ping {
                Sparkline(values: speed.samples, color: speed.phase == .upload ? Theme.violet : Theme.mint)
                    .frame(height: 40)
            }
            Button {
                Task { await speed.run(network: wifi.link.ssid) }
            } label: {
                Text(speed.running ? "Running…" : "Run test")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(speed.running ? Theme.faint : Theme.mint))
            }
            .buttonStyle(.plain)
            .disabled(speed.running)

            if !speed.history.isEmpty {
                Divider().overlay(Theme.line)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("History").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                        Spacer()
                        Sparkline(values: speed.history.reversed().map { Optional($0.down) }, color: Theme.mint)
                            .frame(width: 120, height: 22)
                    }
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 3) {
                            ForEach(speed.history.prefix(30)) { r in
                                HStack(spacing: 8) {
                                    Text(r.date.formatted(date: .abbreviated, time: .shortened))
                                        .foregroundStyle(Theme.dim)
                                    Spacer()
                                    Text(String(format: "↓ %.0f", r.down)).foregroundStyle(Theme.mint)
                                    Text(String(format: "↑ %.0f", r.up)).foregroundStyle(Theme.violet)
                                    Text(String(format: "%.0f ms", r.ping)).foregroundStyle(Theme.dim)
                                        .frame(width: 48, alignment: .trailing)
                                }
                                .font(.system(size: 11, design: .monospaced))
                            }
                        }
                    }
                }
            }
        }
        .card()
    }
}
