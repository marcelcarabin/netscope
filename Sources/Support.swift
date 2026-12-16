import SwiftUI
import Foundation

// MARK: - Theme

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}

enum Theme {
    static let bg0 = Color(hex: 0x05080F)
    static let bg1 = Color(hex: 0x0B1322)
    static let mint = Color(hex: 0x3DF5C4)
    static let cyan = Color(hex: 0x4CC9F0)
    static let amber = Color(hex: 0xFFB84D)
    static let violet = Color(hex: 0xB28DFF)
    static let red = Color(hex: 0xFF5C7A)
    static let text = Color.white.opacity(0.92)
    static let dim = Color.white.opacity(0.56)
    static let faint = Color.white.opacity(0.30)
    static let line = Color.white.opacity(0.08)

    static func signal(_ rssi: Int) -> Color {
        switch rssi {
        case (-55)...: return mint
        case (-67)...: return cyan
        case (-76)...: return amber
        default: return red
        }
    }

    static func quality(_ rssi: Int) -> String {
        switch rssi {
        case (-50)...: return "Excellent"
        case (-60)...: return "Very good"
        case (-67)...: return "Good"
        case (-76)...: return "Fair"
        case (-85)...: return "Weak"
        default: return "Poor"
        }
    }
}

/// `@State` is a macro in the macOS 27 SDK and its plugin ships only with Xcode.
/// Going through a typealias uses the plain property wrapper, so the app builds
/// with the Command Line Tools alone.
typealias ViewState<T> = SwiftUI.State<T>

// MARK: - Reusable views

struct CardStyle: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(
                                LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.04)],
                                               startPoint: .top, endPoint: .bottom),
                                lineWidth: 1)
                    )
            )
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View { modifier(CardStyle(padding: padding)) }
}

struct SectionTitle<Trailing: View>: View {
    let icon: String
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, icon: String, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.icon = icon
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.mint)
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.dim)
            Spacer(minLength: 4)
            trailing()
        }
    }
}

struct KV: View {
    let key: String
    let value: String
    var mono = false
    var color: Color = Theme.text

    init(_ key: String, _ value: String, mono: Bool = false, color: Color = Theme.text) {
        self.key = key
        self.value = value
        self.mono = mono
        self.color = color
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key)
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 12, weight: .medium, design: mono ? .monospaced : .default))
                .foregroundStyle(color)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .padding(.vertical, 3)
    }
}

struct Chip: View {
    let text: String
    var color: Color = Theme.dim
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 9, weight: .semibold)) }
            Text(text).font(.system(size: 10.5, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.13)))
    }
}

struct StatTile: View {
    let label: String
    let value: String
    var unit: String = ""
    var color: Color = Theme.text

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.dim)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.faint)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.04)))
    }
}

struct SignalBars: View {
    let rssi: Int
    var body: some View {
        let level: Int = rssi >= -55 ? 4 : rssi >= -67 ? 3 : rssi >= -76 ? 2 : rssi >= -85 ? 1 : 0
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.2)
                    .fill(i < level ? Theme.signal(rssi) : Color.white.opacity(0.14))
                    .frame(width: 3.5, height: CGFloat(5 + i * 3))
            }
        }
        .frame(height: 14, alignment: .bottom)
    }
}

/// Line chart for a short history. `nil` samples leave a gap.
struct Sparkline: View {
    let values: [Double?]
    var color: Color = Theme.mint
    var range: ClosedRange<Double>? = nil
    var fill = true

    var body: some View {
        Canvas { ctx, size in
            let present = values.compactMap { $0 }
            guard present.count > 1 else { return }
            let lo = range?.lowerBound ?? min(present.min() ?? 0, 0)
            var hi = range?.upperBound ?? (present.max() ?? 1)
            if hi - lo < 0.0001 { hi = lo + 1 }
            let n = max(values.count - 1, 1)
            func pt(_ i: Int, _ v: Double) -> CGPoint {
                let x = size.width * CGFloat(i) / CGFloat(n)
                let t = (min(max(v, lo), hi) - lo) / (hi - lo)
                return CGPoint(x: x, y: size.height - 2 - (size.height - 4) * CGFloat(t))
            }
            var line = Path()
            var area = Path()
            var started = false
            var segStartX: CGFloat = 0
            var lastPt = CGPoint.zero
            for (i, v) in values.enumerated() {
                guard let v else {
                    if started {
                        area.addLine(to: CGPoint(x: lastPt.x, y: size.height))
                        area.addLine(to: CGPoint(x: segStartX, y: size.height))
                        area.closeSubpath()
                        started = false
                    }
                    continue
                }
                let p = pt(i, v)
                if !started {
                    line.move(to: p)
                    area.move(to: p)
                    segStartX = p.x
                    started = true
                } else {
                    line.addLine(to: p)
                    area.addLine(to: p)
                }
                lastPt = p
            }
            if started {
                area.addLine(to: CGPoint(x: lastPt.x, y: size.height))
                area.addLine(to: CGPoint(x: segStartX, y: size.height))
                area.closeSubpath()
            }
            if fill {
                ctx.fill(area, with: .linearGradient(
                    Gradient(colors: [color.opacity(0.32), color.opacity(0.0)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: lastPt.x - 2.5, y: lastPt.y - 2.5, width: 5, height: 5)), with: .color(color))
        }
    }
}

struct IconButton: View {
    let icon: String
    var spinning = false
    let action: () -> Void
    @ViewState private var hover = false

    var body: some View {
        Button(action: action) {
            Group {
                if spinning {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(hover ? Theme.mint : Theme.dim)
                }
            }
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(hover ? 0.1 : 0.05)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Formatting

enum Fmt {
    static func rate(_ bytesPerSec: Double) -> (String, String) {
        let bits = bytesPerSec * 8
        if bits >= 1_000_000_000 { return (String(format: "%.2f", bits / 1_000_000_000), "Gb/s") }
        if bits >= 1_000_000 { return (String(format: "%.1f", bits / 1_000_000), "Mb/s") }
        if bits >= 1_000 { return (String(format: "%.0f", bits / 1_000), "kb/s") }
        return (String(format: "%.0f", bits), "b/s")
    }

    static func bytes(_ b: UInt64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .binary
        return f.string(fromByteCount: Int64(min(b, UInt64(Int64.max))))
    }

    static func ms(_ v: Double?) -> String {
        guard let v else { return "—" }
        return v < 10 ? String(format: "%.1f", v) : String(format: "%.0f", v)
    }

    static func ago(_ d: Date) -> String {
        let s = Int(Date().timeIntervalSince(d))
        if s < 5 { return "just now" }
        if s < 60 { return "\(s)s ago" }
        if s < 3600 { return "\(s / 60)m ago" }
        return "\(s / 3600)h ago"
    }

    static func distance(_ m: Double) -> String {
        m < 10 ? String(format: "~%.1f m", m) : String(format: "~%.0f m", m)
    }
}

/// Deterministic hash (Swift's `hashValue` is seeded per launch).
func stableHash(_ s: String) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for b in s.utf8 {
        h ^= UInt64(b)
        h = h &* 0x100000001b3
    }
    return h
}

// MARK: - Shell

enum Shell {
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 6) async -> String {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch {
                    cont.resume(returning: "")
                    return
                }
                let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                killer.cancel()
                cont.resume(returning: String(data: data, encoding: .utf8) ?? "")
            }
        }
    }
}

// MARK: - MAC / vendor lookup

enum MAC {
    /// "0:1b:c:..." -> "00:1B:0C:..."
    static func normalize(_ mac: String) -> String {
        mac.split(separator: ":").map { part -> String in
            let s = part.uppercased()
            return s.count == 1 ? "0" + s : s
        }.joined(separator: ":")
    }

    /// Locally administered bit set: a private / randomized address, no vendor.
    static func isRandomized(_ mac: String) -> Bool {
        let n = normalize(mac)
        guard n.count >= 2, let first = UInt8(n.prefix(2), radix: 16) else { return false }
        return first & 0x02 != 0
    }
}

/// Vendor lookup from the Wireshark `manuf` table bundled at build time.
final class OUI {
    static let shared = OUI()
    private var map: [UInt32: String] = [:]

    private init() {
        guard let url = Bundle.main.url(forResource: "manuf", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        map.reserveCapacity(60_000)
        for line in text.split(separator: "\n") {
            if line.hasPrefix("#") { continue }
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            // Columns are space-padded; longer prefixes (/28, /36) are skipped.
            let prefix = cols[0].trimmingCharacters(in: .whitespaces)
            guard cols.count >= 2, prefix.count == 8 else { continue }
            let hex = prefix.replacingOccurrences(of: ":", with: "")
            guard let key = UInt32(hex, radix: 16) else { continue }
            let long = cols.count >= 3 ? cols[2].trimmingCharacters(in: .whitespaces) : ""
            map[key] = long.isEmpty ? cols[1].trimmingCharacters(in: .whitespaces) : long
        }
    }

    var isLoaded: Bool { !map.isEmpty }

    func vendor(mac: String) -> String? {
        let hex = MAC.normalize(mac).replacingOccurrences(of: ":", with: "")
        guard hex.count >= 6, let key = UInt32(hex.prefix(6), radix: 16) else { return nil }
        return map[key]
    }
}
