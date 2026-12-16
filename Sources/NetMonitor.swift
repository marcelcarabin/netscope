import Foundation
import SwiftUI

struct PublicInfo: Decodable {
    var ip: String
    var hostname: String?
    var city: String?
    var region: String?
    var country: String?
    var org: String?
    var timezone: String?
}

struct PingStats {
    var history: [Double?] = []

    var last: Double? { history.last ?? nil }
    var values: [Double] { history.compactMap { $0 } }
    var avg: Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
    var loss: Double { history.isEmpty ? 0 : Double(history.filter { $0 == nil }.count) / Double(history.count) * 100 }
    var jitter: Double? {
        let v = values
        guard v.count > 1 else { return nil }
        var sum = 0.0
        for i in 1..<v.count { sum += abs(v[i] - v[i - 1]) }
        return sum / Double(v.count - 1)
    }

    mutating func push(_ v: Double?) {
        history.append(v)
        if history.count > 60 { history.removeFirst() }
    }
}

@MainActor
final class NetMonitor: ObservableObject {
    @Published var ifName = "en0"
    @Published var ipv4: String?
    @Published var mask: String?
    @Published var ipv6: [String] = []
    @Published var gateway: String?
    @Published var dns: [String] = []
    @Published var hostname = Host.current().localizedName ?? "This Mac"
    @Published var publicInfo: PublicInfo?
    @Published var publicLoading = false

    @Published var downRate = 0.0       // bytes / s
    @Published var upRate = 0.0
    @Published var downHistory: [Double?] = []
    @Published var upHistory: [Double?] = []
    @Published var sessionDown: UInt64 = 0
    @Published var sessionUp: UInt64 = 0

    @Published var pingGateway = PingStats()
    @Published var pingInternet = PingStats()

    private var lastIn: UInt32?
    private var lastOut: UInt32?
    private var lastSample = Date()
    private var timer: Timer?
    private var tick = 0

    func start(ifName: String) {
        self.ifName = ifName
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        Task { await refreshRouting() }
        Task { await refreshPublic() }
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.pingRound()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func sample() {
        let snap = Self.readInterface(ifName)
        if snap.ipv4 != ipv4 {
            ipv4 = snap.ipv4
            Task { await refreshRouting(); await refreshPublic() }
        }
        mask = snap.mask
        ipv6 = snap.ipv6

        let now = Date()
        let dt = now.timeIntervalSince(lastSample)
        if let i = snap.inBytes, let o = snap.outBytes {
            if let li = lastIn, let lo = lastOut, dt > 0.2 {
                // Counters are 32-bit and wrap; wrapping subtraction stays correct.
                let di = i &- li
                let d0 = o &- lo
                downRate = Double(di) / dt
                upRate = Double(d0) / dt
                sessionDown += UInt64(di)
                sessionUp += UInt64(d0)
                downHistory.append(downRate)
                upHistory.append(upRate)
                if downHistory.count > 90 { downHistory.removeFirst() }
                if upHistory.count > 90 { upHistory.removeFirst() }
            }
            lastIn = i
            lastOut = o
            lastSample = now
        }
        tick += 1
        if tick % 30 == 0 { Task { await refreshRouting() } }
    }

    func refreshRouting() async {
        let route = await Shell.run("/sbin/route", ["-n", "get", "default"])
        var gw: String?
        for line in route.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("gateway:") { gw = t.dropFirst(8).trimmingCharacters(in: .whitespaces) }
        }
        gateway = gw

        let scutil = await Shell.run("/usr/sbin/scutil", ["--dns"])
        var servers: [String] = []
        for line in scutil.split(separator: "\n") where line.contains("nameserver[") {
            if let v = line.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces),
               !servers.contains(v) {
                servers.append(v)
            }
        }
        dns = servers
    }

    /// Public address and ISP. This is the one request that leaves the local network.
    func refreshPublic() async {
        guard !publicLoading, let url = URL(string: "https://ipinfo.io/json") else { return }
        publicLoading = true
        defer { publicLoading = false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let (data, _) = try? await URLSession.shared.data(for: req),
           let info = try? JSONDecoder().decode(PublicInfo.self, from: data) {
            publicInfo = info
        }
    }

    private func pingRound() async {
        let gw = gateway
        async let a: Double? = gw == nil ? nil : Self.ping(gw!)
        async let b: Double? = Self.ping("1.1.1.1")
        let (ga, ia) = await (a, b)
        if gw != nil { pingGateway.push(ga) }
        pingInternet.push(ia)
    }

    nonisolated static func ping(_ host: String, timeoutMs: Int = 1000) async -> Double? {
        let out = await Shell.run("/sbin/ping", ["-c", "1", "-W", "\(timeoutMs)", "-n", host], timeout: 3)
        guard let r = out.range(of: "time=") else { return nil }
        let tail = out[r.upperBound...]
        let num = tail.prefix { $0.isNumber || $0 == "." }
        return Double(num)
    }

    // MARK: Interface snapshot

    struct IfaceSnapshot {
        var ipv4: String?
        var mask: String?
        var ipv6: [String] = []
        var inBytes: UInt32?
        var outBytes: UInt32?
    }

    nonisolated static func readInterface(_ name: String) -> IfaceSnapshot {
        var snap = IfaceSnapshot()
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0 else { return snap }
        defer { freeifaddrs(ifap) }

        func numeric(_ sa: UnsafePointer<sockaddr>) -> String? {
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let r = getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            return r == 0 ? String(cString: host) : nil
        }

        var p = ifap
        while let a = p {
            defer { p = a.pointee.ifa_next }
            guard String(cString: a.pointee.ifa_name) == name, let sa = a.pointee.ifa_addr else { continue }
            switch Int32(sa.pointee.sa_family) {
            case AF_INET:
                snap.ipv4 = numeric(sa)
                if let m = a.pointee.ifa_netmask {
                    // The netmask sockaddr may report a short sa_len; read the address directly.
                    let addr = m.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                    var a4 = addr
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &a4, &buf, socklen_t(buf.count)) != nil { snap.mask = String(cString: buf) }
                }
            case AF_INET6:
                if let s = numeric(sa) { snap.ipv6.append(s.components(separatedBy: "%").first ?? s) }
            case AF_LINK:
                if let d = a.pointee.ifa_data {
                    let data = d.assumingMemoryBound(to: if_data.self).pointee
                    snap.inBytes = data.ifi_ibytes
                    snap.outBytes = data.ifi_obytes
                }
            default: break
            }
        }
        return snap
    }
}
