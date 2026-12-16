import SwiftUI
import Foundation

// MARK: - Traceroute

struct Hop: Identifiable {
    let id: Int
    var ip: String?
    var ms: Double?
    var host: String?
}

/// Runs the system `traceroute` and reports each hop as it is printed.
@MainActor
final class Tracer: ObservableObject {
    @Published var hops: [Hop] = []
    @Published var running = false
    @Published var target = "1.1.1.1"
    @Published var error: String?

    private var process: Process?

    func start() {
        let host = target.trimmingCharacters(in: .whitespaces)
        // The host is passed as a single argument; a leading dash would be read as an option.
        guard !running, !host.isEmpty, !host.hasPrefix("-"),
              host.allSatisfy({ $0.isLetter || $0.isNumber || ".-:_".contains($0) }) else {
            error = "Enter a host name or an IP address."
            return
        }
        error = nil
        hops = []
        running = true

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/traceroute")
        p.arguments = ["-n", "-q", "1", "-w", "1", "-m", "24", host]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        let lines = LineBuffer()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            for line in lines.feed(h.availableData) {
                Task { @MainActor in self?.parse(line) }
            }
        }
        p.terminationHandler = { [weak self] _ in
            // The last hop can still be in the pipe when the process exits.
            pipe.fileHandleForReading.readabilityHandler = nil
            let rest = lines.feed(pipe.fileHandleForReading.readDataToEndOfFile(), flush: true)
            Task { @MainActor in
                for line in rest { self?.parse(line) }
                self?.running = false
                if self?.hops.isEmpty == true { self?.error = "No route found. Check the address." }
            }
        }
        do { try p.run() } catch {
            running = false
            self.error = "Could not start traceroute."
            return
        }
        process = p
    }

    func stop() {
        process?.terminate()
    }

    private func parse(_ line: String) {
        //  3  203.0.113.9  5.547 ms      or      4  *
        let t = line.split(separator: " ")
        guard t.count >= 2, let n = Int(t[0]) else { return }
        var hop = Hop(id: n)
        if t[1] != "*" {
            hop.ip = String(t[1])
            if t.count >= 3 { hop.ms = Double(t[2]) }
        }
        guard !hops.contains(where: { $0.id == n }) else { return }
        hops.append(hop)
        hops.sort { $0.id < $1.id }
        if let ip = hop.ip {
            Task {
                let name = await Task.detached { LANScanner.reverseLookup(ip) }.value
                if let i = self.hops.firstIndex(where: { $0.id == n }) { self.hops[i].host = name }
            }
        }
    }
}

/// Splits a byte stream into lines. Safe to feed from any thread.
final class LineBuffer {
    private var text = ""
    private let lock = NSLock()

    func feed(_ data: Data, flush: Bool = false) -> [String] {
        lock.lock(); defer { lock.unlock() }
        text += String(data: data, encoding: .utf8) ?? ""
        var out: [String] = []
        while let nl = text.firstIndex(of: "\n") {
            out.append(String(text[..<nl]))
            text = String(text[text.index(after: nl)...])
        }
        if flush, !text.isEmpty {
            out.append(text)
            text = ""
        }
        return out
    }
}

struct TracerouteCard: View {
    @EnvironmentObject var tracer: Tracer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Route to a host", icon: "point.topleft.down.to.point.bottomright.curvepath") {
                if tracer.running { ProgressView().controlSize(.small) }
            }
            HStack(spacing: 8) {
                SearchFieldPlain(text: $tracer.target, prompt: "Host or IP", icon: "network") { tracer.start() }
                Button(tracer.running ? "Stop" : "Trace") { tracer.running ? tracer.stop() : tracer.start() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Capsule().fill(tracer.running ? Theme.amber : Theme.mint))
            }
            if let e = tracer.error {
                Text(e).font(.system(size: 11.5)).foregroundStyle(Theme.amber)
            }
            if tracer.hops.isEmpty && !tracer.running {
                Text("Shows every router between this Mac and the destination, with the delay to each.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                let worst = max(tracer.hops.compactMap(\.ms).max() ?? 1, 20)
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(tracer.hops) { hop in
                            HStack(spacing: 10) {
                                // Rail: a dot per hop joined by a line.
                                ZStack {
                                    Rectangle().fill(Theme.line).frame(width: 1.5)
                                    Circle()
                                        .fill(hop.ip == nil ? Theme.faint : color(hop.ms))
                                        .frame(width: 9, height: 9)
                                }
                                .frame(width: 14)
                                Text("\(hop.id)")
                                    .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.faint)
                                    .frame(width: 18, alignment: .trailing)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(hop.host ?? hop.ip ?? "no reply")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(hop.ip == nil ? Theme.faint : Theme.text)
                                        .lineLimit(1)
                                    if hop.host != nil, let ip = hop.ip {
                                        Text(ip).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.faint)
                                    }
                                }
                                Spacer(minLength: 6)
                                if let ms = hop.ms {
                                    Capsule().fill(color(ms).opacity(0.6))
                                        .frame(width: max(4, 90 * ms / worst), height: 5)
                                    Text("\(Fmt.ms(ms)) ms")
                                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(color(ms))
                                        .frame(width: 58, alignment: .trailing)
                                }
                            }
                            .frame(height: 34)
                        }
                    }
                }
            }
        }
        .card()
    }

    private func color(_ ms: Double?) -> Color {
        guard let ms else { return Theme.faint }
        return ms < 30 ? Theme.mint : ms < 100 ? Theme.amber : Theme.red
    }
}

/// Text field with an icon and a submit action.
struct SearchFieldPlain: View {
    @Binding var text: String
    let prompt: String
    let icon: String
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Theme.faint)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .onSubmit(submit)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

// MARK: - DNS check

struct DNSResult: Identifiable {
    var id: String { server }
    let server: String
    let label: String
    var times: [Double?] = []

    var answered: [Double] { times.compactMap { $0 } }
    var median: Double? {
        let s = answered.sorted()
        return s.isEmpty ? nil : s[s.count / 2]
    }
    var failures: Int { times.filter { $0 == nil }.count }
}

/// Times plain DNS lookups against the configured resolvers and three public ones.
@MainActor
final class DNSCheck: ObservableObject {
    @Published var results: [DNSResult] = []
    @Published var running = false
    @Published var skipped = 0            // configured resolvers that are IPv6 and not tested

    private static let names = ["apple.com", "google.com", "wikipedia.org", "github.com", "cloudflare.com"]
    private static let publicServers = [("1.1.1.1", "Cloudflare"), ("8.8.8.8", "Google"), ("9.9.9.9", "Quad9")]

    func run(system: [String]) async {
        guard !running else { return }
        running = true
        defer { running = false }
        let v4 = system.filter { LANScanner.ipToInt($0) != nil }
        skipped = system.count - v4.count
        var list = v4.map { DNSResult(server: $0, label: "Your DNS") }
        for (ip, name) in Self.publicServers where !v4.contains(ip) { list.append(DNSResult(server: ip, label: name)) }
        results = list
        for name in Self.names {
            for i in results.indices {
                let server = results[i].server
                let t = await Task.detached { Self.query(server: server, name: name) }.value
                results[i].times.append(t)
            }
        }
    }

    /// One A-record query over UDP. Returns the time to the matching answer in ms.
    nonisolated static func query(server: String, name: String, timeoutMs: Int32 = 1500) -> Double? {
        guard let ip = LANScanner.ipToInt(server) else { return nil }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let id = UInt16.random(in: 1...UInt16.max)
        // Header: id, flags (recursion desired), one question.
        var pkt: [UInt8] = [UInt8(id >> 8), UInt8(id & 0xFF), 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]
        for label in name.split(separator: ".") {
            pkt.append(UInt8(label.utf8.count))
            pkt += Array(label.utf8)
        }
        pkt += [0, 0, 1, 0, 1]           // end of name, type A, class IN
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(53).bigEndian
        addr.sin_addr.s_addr = ip.bigEndian
        let t0 = DispatchTime.now().uptimeNanoseconds
        let sent = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, pkt, pkt.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent == pkt.count else { return nil }
        var buf = [UInt8](repeating: 0, count: 512)
        while true {
            let elapsed = Int32((DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
            guard elapsed < timeoutMs else { return nil }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&pfd, 1, timeoutMs - elapsed) > 0 else { return nil }
            let n = recv(fd, &buf, buf.count, 0)
            // Accept only the reply to this query, with a "no error" response code.
            if n >= 12, buf[0] == pkt[0], buf[1] == pkt[1], buf[2] & 0x80 != 0, buf[3] & 0x0F == 0 {
                return Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000
            }
        }
    }
}

struct DNSCard: View {
    @EnvironmentObject var dns: DNSCheck
    @EnvironmentObject var net: NetMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("DNS speed", icon: "text.magnifyingglass") {
                IconButton(icon: "arrow.clockwise", spinning: dns.running) { Task { await dns.run(system: net.dns) } }
            }
            if dns.results.isEmpty {
                Text("Compares how fast your DNS servers answer with Cloudflare, Google and Quad9.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let worst = max(dns.results.compactMap(\.median).max() ?? 1, 30)
                let best = dns.results.compactMap(\.median).min()
                ForEach(dns.results) { r in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(r.label).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(r.label == "Your DNS" ? Theme.mint : Theme.text)
                            Text(r.server).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.faint)
                        }
                        .frame(width: 104, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.05))
                                if let m = r.median {
                                    Capsule()
                                        .fill(m == best ? Theme.mint : Theme.cyan.opacity(0.7))
                                        .frame(width: max(6, g.size.width * m / worst))
                                }
                            }
                        }
                        .frame(height: 7)
                        Group {
                            if let m = r.median {
                                Text("\(Fmt.ms(m)) ms").foregroundStyle(m == best ? Theme.mint : Theme.text)
                            } else if r.times.isEmpty {
                                Text("…").foregroundStyle(Theme.faint)
                            } else {
                                Text("no answer").foregroundStyle(Theme.red)
                            }
                        }
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .frame(width: 74, alignment: .trailing)
                    }
                    .help(r.failures > 0 ? "\(r.failures) of \(r.times.count) lookups got no answer" : "")
                }
                if dns.skipped > 0 {
                    Text("\(dns.skipped) IPv6 resolver\(dns.skipped == 1 ? "" : "s") not tested.")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.faint)
                }
            }
        }
        .card()
        // Runs once the system's resolvers are known, and again if they change.
        .task(id: net.dns) { if !net.dns.isEmpty { await dns.run(system: net.dns) } }
    }
}
