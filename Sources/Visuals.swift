import SwiftUI

// MARK: - Signal gauge

struct SignalGauge: View {
    let rssi: Int
    let connected: Bool

    private var fraction: Double {
        guard connected else { return 0 }
        return min(max((Double(rssi) + 95) / 60, 0.03), 1)
    }

    var body: some View {
        let color = connected ? Theme.signal(rssi) : Theme.faint
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Color.white.opacity(0.07), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * fraction)
                .stroke(AngularGradient(colors: [color.opacity(0.45), color], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(270 * fraction)),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(135))
                .shadow(color: color.opacity(0.55), radius: 7)
                .animation(.easeOut(duration: 0.6), value: fraction)
            VStack(spacing: 0) {
                Text(connected ? "\(rssi)" : "—")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
                    .contentTransition(.numericText())
                Text("dBm")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.faint)
            }
        }
    }
}

// MARK: - Topology map

struct TopologyView: View {
    let devices: [LANDevice]
    let ispName: String?
    let online: Bool
    @Binding var selected: String?

    private struct Placed: Identifiable {
        let device: LANDevice
        let point: CGPoint
        var id: String { device.id }
    }

    private func layout(_ size: CGSize) -> (center: CGPoint, placed: [Placed], hidden: Int, radii: [CGFloat]) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2 + 14)
        let maxR = min(size.width / 2 - 62, size.height / 2 - 62)
        let others = devices.filter { !$0.isGateway }
        let caps = [9, 15, 22]
        var ringCount = 1
        var capacity = caps[0]
        while capacity < others.count, ringCount < caps.count {
            capacity += caps[ringCount]
            ringCount += 1
        }
        let radii: [CGFloat] = (0..<ringCount).map { i in
            ringCount == 1 ? maxR * 0.72 : maxR * (0.42 + 0.58 * CGFloat(i) / CGFloat(ringCount - 1))
        }
        var placed: [Placed] = []
        var index = 0
        for ring in 0..<ringCount {
            let remainingRings = ringCount - ring
            let remaining = min(others.count, capacity) - index
            let take = ring == ringCount - 1 ? remaining : min(caps[ring], Int((Double(remaining) / Double(remainingRings)).rounded(.up)))
            guard take > 0 else { continue }
            // Leave a gap at the top for the internet uplink.
            let gap = 50.0
            let span = 360.0 - gap
            for k in 0..<take {
                let t = take == 1 ? 0.5 : Double(k) / Double(take - 1)
                let deg = -90 + gap / 2 + span * t + (ring % 2 == 1 && take > 1 ? 0 : 0)
                let a = deg * .pi / 180
                let p = CGPoint(x: center.x + radii[ring] * CGFloat(cos(a)), y: center.y + radii[ring] * CGFloat(sin(a)))
                placed.append(Placed(device: others[index], point: p))
                index += 1
            }
        }
        return (center, placed, others.count - index, radii)
    }

    var body: some View {
        GeometryReader { geo in
            let l = layout(geo.size)
            let router = devices.first { $0.isGateway }
            let internet = CGPoint(x: l.center.x, y: 34)
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
                    Canvas { ctx, _ in
                        let t = tl.date.timeIntervalSinceReferenceDate
                        for r in l.radii {
                            ctx.stroke(Path(ellipseIn: CGRect(x: l.center.x - r, y: l.center.y - r, width: r * 2, height: r * 2)),
                                       with: .color(Color.white.opacity(0.05)),
                                       style: StrokeStyle(lineWidth: 1, dash: [3, 6]))
                        }
                        // Uplink
                        var up = Path()
                        up.move(to: l.center)
                        up.addLine(to: internet)
                        ctx.stroke(up, with: .color((online ? Theme.mint : Theme.red).opacity(0.35)),
                                   style: StrokeStyle(lineWidth: 1.5, dash: [4, 4], dashPhase: CGFloat(-t * 14)))
                        for p in l.placed {
                            let isSel = p.device.id == selected
                            let base = p.device.online ? p.device.kind.color : Theme.faint
                            var path = Path()
                            path.move(to: l.center)
                            path.addLine(to: p.point)
                            ctx.stroke(path, with: .linearGradient(
                                Gradient(colors: [Theme.mint.opacity(isSel ? 0.7 : 0.28), base.opacity(isSel ? 0.7 : 0.14)]),
                                startPoint: l.center, endPoint: p.point), lineWidth: isSel ? 1.6 : 1)
                            guard p.device.online else { continue }
                            // A pulse travelling along the link, phase-shifted per device.
                            let phase = Double(stableHash(p.device.id) % 1000) / 1000
                            let f = CGFloat((t * 0.35 + phase).truncatingRemainder(dividingBy: 1))
                            let pos = CGPoint(x: l.center.x + (p.point.x - l.center.x) * f,
                                              y: l.center.y + (p.point.y - l.center.y) * f)
                            ctx.fill(Path(ellipseIn: CGRect(x: pos.x - 1.8, y: pos.y - 1.8, width: 3.6, height: 3.6)),
                                     with: .color(base.opacity(0.9 * Double(sin(.pi * f)))))
                        }
                    }
                }

                // Internet
                VStack(spacing: 3) {
                    ZStack {
                        Circle().fill(Theme.bg1)
                        Circle().strokeBorder((online ? Theme.mint : Theme.red).opacity(0.6), lineWidth: 1.2)
                        Image(systemName: online ? "globe" : "wifi.exclamationmark")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(online ? Theme.mint : Theme.red)
                    }
                    .frame(width: 36, height: 36)
                    Text(ispName ?? (online ? "Internet" : "Offline"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                        .frame(maxWidth: 220)
                }
                .position(x: internet.x, y: internet.y + 8)

                // Router
                NodeView(device: router, fallbackName: "Router", size: 66, selected: router != nil && router?.id == selected)
                    .position(l.center)
                    .onTapGesture { if let router { toggle(router.id) } }

                ForEach(l.placed) { p in
                    NodeView(device: p.device, fallbackName: "", size: l.radii.count > 1 ? 38 : 46,
                             selected: p.device.id == selected)
                        .position(p.point)
                        .onTapGesture { toggle(p.device.id) }
                }

                if l.hidden > 0 {
                    Text("+\(l.hidden) more in the list")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.dim)
                        .position(x: geo.size.width - 80, y: geo.size.height - 14)
                }
            }
        }
    }

    private func toggle(_ id: String) {
        withAnimation(.snappy(duration: 0.25)) { selected = selected == id ? nil : id }
    }
}

struct NodeView: View {
    let device: LANDevice?
    let fallbackName: String
    let size: CGFloat
    let selected: Bool
    @ViewState private var hover = false

    var body: some View {
        let kind = device?.kind ?? .router
        let on = device?.online ?? true
        let color = on ? kind.color : Theme.faint
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [color.opacity(0.30), color.opacity(0.07)],
                                         center: .center, startRadius: 0, endRadius: size / 2))
                    .background(Circle().fill(Theme.bg1))
                Circle().strokeBorder(color.opacity(selected ? 1 : 0.55), lineWidth: selected ? 2 : 1.2)
                Image(systemName: kind.icon)
                    .font(.system(size: size * 0.38, weight: .medium))
                    .foregroundStyle(color)
            }
            .frame(width: size, height: size)
            .shadow(color: color.opacity(selected || hover ? 0.7 : 0.25), radius: selected || hover ? 14 : 6)
            .scaleEffect(hover ? 1.08 : 1)

            VStack(spacing: 0) {
                Text(device?.name ?? fallbackName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(on ? Theme.text : Theme.faint)
                    .lineLimit(1)
                if let d = device, d.name != d.ip {
                    Text(d.ip)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Theme.faint)
                }
            }
            .frame(width: 104)
        }
        // Offset so the circle, not the label block, sits on the layout point.
        .offset(y: 15)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .help(device.map { "\($0.name)\n\($0.ip)" + ($0.mac.isEmpty ? "" : " · \($0.mac)") } ?? "")
    }
}

// MARK: - Radar

struct RadarBlip: Identifiable {
    let id: String
    let label: String
    let rssi: Int
    let color: Color
    let mine: Bool
}

struct RadarView: View {
    let blips: [RadarBlip]
    @Binding var selected: String?
    @ViewState private var hover: String?

    private func geometry(_ size: CGSize) -> (CGPoint, CGFloat) {
        (CGPoint(x: size.width / 2, y: size.height / 2), max(min(size.width, size.height) / 2 - 22, 40))
    }

    private func angle(_ b: RadarBlip) -> Double {
        Double(stableHash(b.id) % 36000) / 36000 * 2 * .pi
    }

    private func position(_ b: RadarBlip, _ c: CGPoint, _ r: CGFloat) -> CGPoint {
        let f = min(max((-30 - Double(b.rssi)) / 65, 0.07), 1)
        let a = angle(b)
        return CGPoint(x: c.x + r * CGFloat(f * cos(a)), y: c.y + r * CGFloat(f * sin(a)))
    }

    private func nearest(_ p: CGPoint, _ size: CGSize) -> String? {
        let (c, r) = geometry(size)
        var best: (String, CGFloat)?
        for b in blips {
            let q = position(b, c, r)
            let d = hypot(q.x - p.x, q.y - p.y)
            if d < 16, d < (best?.1 ?? .infinity) { best = (b.id, d) }
        }
        return best?.0
    }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
                Canvas { ctx, size in
                    draw(&ctx, size, tl.date.timeIntervalSinceReferenceDate)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { p in
                let hit = nearest(p, geo.size)
                withAnimation(.snappy(duration: 0.2)) { selected = hit == selected ? nil : hit }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hover = nearest(p, geo.size)
                case .ended: hover = nil
                }
            }
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let (c, r) = geometry(size)
        let full = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        ctx.fill(full, with: .radialGradient(Gradient(colors: [Theme.mint.opacity(0.07), Theme.mint.opacity(0.01)]),
                                             center: c, startRadius: 0, endRadius: r))
        // Range rings, labelled with the signal level they stand for.
        for (i, dbm) in [-46, -62, -78, -95].enumerated() {
            let rr = r * CGFloat((-30 - Double(dbm)) / 65)
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)),
                       with: .color(Theme.mint.opacity(i == 3 ? 0.30 : 0.12)), lineWidth: 1)
            ctx.draw(Text("\(dbm)").font(.system(size: 9, design: .monospaced)).foregroundColor(Theme.faint),
                     at: CGPoint(x: c.x + 4, y: c.y - rr + 7), anchor: .leading)
        }
        var cross = Path()
        cross.move(to: CGPoint(x: c.x - r, y: c.y)); cross.addLine(to: CGPoint(x: c.x + r, y: c.y))
        cross.move(to: CGPoint(x: c.x, y: c.y - r)); cross.addLine(to: CGPoint(x: c.x, y: c.y + r))
        ctx.stroke(cross, with: .color(Theme.mint.opacity(0.07)), lineWidth: 1)

        // Sweep: a conic gradient whose bright edge sits at the sweep angle.
        let sweep = (t * 0.9).truncatingRemainder(dividingBy: 2 * .pi)
        ctx.fill(full, with: .conicGradient(
            Gradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.78),
                             .init(color: Theme.mint.opacity(0.26), location: 1)]),
            center: c, angle: .radians(sweep)))
        var arm = Path()
        arm.move(to: c)
        arm.addLine(to: CGPoint(x: c.x + r * CGFloat(cos(sweep)), y: c.y + r * CGFloat(sin(sweep))))
        ctx.stroke(arm, with: .color(Theme.mint.opacity(0.55)), lineWidth: 1.2)

        // This Mac
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(.white))
        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)),
                   with: .color(Color.white.opacity(0.3)), lineWidth: 1)

        let labelled = Set(blips.sorted { $0.rssi > $1.rssi }.prefix(12).map(\.id))
        var labelRects: [CGRect] = []
        // Strongest first, so when labels collide the nearer network keeps its name.
        for b in blips.sorted(by: { $0.rssi > $1.rssi }) {
            let p = position(b, c, r)
            var delta = (sweep - angle(b)).truncatingRemainder(dividingBy: 2 * .pi)
            if delta < 0 { delta += 2 * .pi }
            let glow = exp(-delta * 1.1)                       // brightest just after the arm passes
            let isSel = b.id == selected
            let isHover = b.id == hover
            let rad: CGFloat = (b.mine ? 5.5 : 4) + (isSel || isHover ? 1.5 : 0)
            let halo = rad + 5 + CGFloat(glow) * 9
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - halo, y: p.y - halo, width: halo * 2, height: halo * 2)),
                     with: .radialGradient(Gradient(colors: [b.color.opacity(0.20 + 0.45 * glow), .clear]),
                                           center: p, startRadius: 0, endRadius: halo))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)),
                     with: .color(b.color.opacity(0.65 + 0.35 * glow)))
            if b.mine || isSel {
                let ring = rad + 4
                ctx.stroke(Path(ellipseIn: CGRect(x: p.x - ring, y: p.y - ring, width: ring * 2, height: ring * 2)),
                           with: .color((isSel ? Color.white : b.color).opacity(0.9)), lineWidth: 1.3)
            }
            if isSel || isHover || b.mine || labelled.contains(b.id) {
                let strong = isSel || isHover
                let rect = CGRect(x: p.x - CGFloat(b.label.count) * 3, y: p.y - rad - 16,
                                  width: CGFloat(b.label.count) * 6, height: 13)
                if !strong, !b.mine, labelRects.contains(where: { $0.intersects(rect) }) { continue }
                labelRects.append(rect)
                ctx.draw(Text(b.label)
                            .font(.system(size: strong ? 11 : 9.5, weight: strong ? .semibold : .medium))
                            .foregroundColor(strong ? .white : Color.white.opacity(0.62)),
                         at: CGPoint(x: p.x, y: p.y - rad - 9))
            }
        }
    }
}

// MARK: - Channel spectrum

struct SpectrumView: View {
    let networks: [WiFiNetwork]
    let band: Band
    let selected: String?

    private static let slots5: [Int] = Array(stride(from: 36, through: 64, by: 4))
        + Array(stride(from: 100, through: 144, by: 4)) + Array(stride(from: 149, through: 177, by: 4))
    private static let slots6: [Int] = Array(stride(from: 1, through: 233, by: 4))

    /// Centre and half-width on a unit axis (0...1) for the block of channels a network occupies.
    static func span(_ n: WiFiNetwork) -> (center: Double, half: Double)? {
        let count = max(n.width / 20, 1)
        switch n.band {
        case .g2:
            // Axis runs from channel -1 to 15; 20 MHz is four channel numbers wide.
            return ((Double(n.channel) + 1) / 16, Double(n.width) / 10 / 2 / 16)
        case .g5:
            guard let idx = slots5.firstIndex(of: n.channel) else { return nil }
            let blockStart = idx < 8 ? 0 : idx < 20 ? 8 : 20
            let start = blockStart + (idx - blockStart) / count * count
            return ((Double(start) + Double(count) / 2) / Double(slots5.count), Double(count) / 2 / Double(slots5.count))
        case .g6:
            guard let idx = slots6.firstIndex(of: n.channel) else { return nil }
            let start = idx / count * count
            return ((Double(start) + Double(count) / 2) / Double(slots6.count), Double(count) / 2 / Double(slots6.count))
        case .unknown:
            return nil
        }
    }

    private var ticks: [(Double, String)] {
        switch band {
        case .g2: return (1...13).map { ((Double($0) + 1) / 16, "\($0)") }
        case .g5: return Self.slots5.enumerated().map { ((Double($0) + 0.5) / Double(Self.slots5.count), "\($1)") }
        case .g6: return Self.slots6.enumerated().filter { $0.offset % 4 == 0 }
            .map { ((Double($0.offset) + 0.5) / Double(Self.slots6.count), "\($0.element)") }
        case .unknown: return []
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let left: CGFloat = 30, bottom: CGFloat = 18, top: CGFloat = 14
            let w = size.width - left - 6
            let h = size.height - bottom - top
            let baseY = top + h
            func y(_ rssi: Double) -> CGFloat { baseY - h * CGFloat(min(max((rssi + 100) / 75, 0), 1)) }

            for dbm in stride(from: -90.0, through: -30.0, by: 20.0) {
                var g = Path()
                g.move(to: CGPoint(x: left, y: y(dbm)))
                g.addLine(to: CGPoint(x: left + w, y: y(dbm)))
                ctx.stroke(g, with: .color(Color.white.opacity(0.05)), lineWidth: 1)
                ctx.draw(Text("\(Int(dbm))").font(.system(size: 9, design: .monospaced)).foregroundColor(Theme.faint),
                         at: CGPoint(x: left - 5, y: y(dbm)), anchor: .trailing)
            }
            for (pos, label) in ticks {
                ctx.draw(Text(label).font(.system(size: 9, design: .monospaced)).foregroundColor(Theme.faint),
                         at: CGPoint(x: left + w * CGFloat(pos), y: baseY + 10))
            }
            var axis = Path()
            axis.move(to: CGPoint(x: left, y: baseY))
            axis.addLine(to: CGPoint(x: left + w, y: baseY))
            ctx.stroke(axis, with: .color(Color.white.opacity(0.15)), lineWidth: 1)

            // Weakest first, so strong networks are drawn on top.
            let list = networks.filter { $0.band == band }.sorted { $0.rssi < $1.rssi }
            for n in list {
                guard let s = Self.span(n) else { continue }
                let cx = left + w * CGFloat(s.center)
                let hw = w * CGFloat(s.half)
                let peak = y(Double(n.rssi))
                let isSel = n.id == selected
                let color: Color = n.isMine ? Theme.mint : Color(hue: Double(stableHash(n.id) % 360) / 360, saturation: 0.55, brightness: 0.95)
                var p = Path()
                p.move(to: CGPoint(x: cx - hw, y: baseY))
                p.addCurve(to: CGPoint(x: cx, y: peak),
                           control1: CGPoint(x: cx - hw * 0.72, y: baseY), control2: CGPoint(x: cx - hw * 0.72, y: peak))
                p.addCurve(to: CGPoint(x: cx + hw, y: baseY),
                           control1: CGPoint(x: cx + hw * 0.72, y: peak), control2: CGPoint(x: cx + hw * 0.72, y: baseY))
                let emphasis = n.isMine || isSel
                ctx.fill(p, with: .linearGradient(
                    Gradient(colors: [color.opacity(emphasis ? 0.38 : 0.16), color.opacity(0.02)]),
                    startPoint: CGPoint(x: cx, y: peak), endPoint: CGPoint(x: cx, y: baseY)))
                ctx.stroke(p, with: .color(color.opacity(emphasis ? 1 : 0.6)), lineWidth: emphasis ? 2 : 1)
                if emphasis || n.rssi > -80 {
                    ctx.draw(Text(n.name)
                                .font(.system(size: 9.5, weight: emphasis ? .bold : .medium))
                                .foregroundColor(color.opacity(emphasis ? 1 : 0.85)),
                             at: CGPoint(x: cx, y: max(peak - 7, 6)))
                }
            }
        }
    }

    static func candidates(_ band: Band) -> [Int] {
        switch band {
        case .g2: return [1, 6, 11]
        case .g5: return [36, 40, 44, 48, 149, 153, 157, 161]
        default: return []
        }
    }

    /// Interference a 20 MHz channel would suffer: the received power (mW) of every other
    /// network overlapping it, weighted by how much of the channel each one covers.
    static func load(_ networks: [WiFiNetwork], band: Band, channel: Int) -> Double {
        var probe = WiFiNetwork(id: "", ssid: nil, bssid: nil, rssi: 0, noise: 0, channel: channel, band: band, width: 20,
                                security: "", securityLevel: 0, phyModes: [], generation: nil,
                                beaconInterval: 0, country: nil, ibss: false)
        probe.width = 20
        guard let a = span(probe) else { return .infinity }
        var sum = 0.0
        for n in networks where n.band == band && !n.isMine {
            guard let b = span(n) else { continue }
            let overlap = min(a.center + a.half, b.center + b.half) - max(a.center - a.half, b.center - b.half)
            if overlap > 0 { sum += pow(10, Double(n.rssi) / 10) * overlap / (2 * a.half) }
        }
        return sum
    }

    /// Least-interfered 20 MHz channel among the usual choices, ignoring the user's own network.
    static func clearest(_ networks: [WiFiNetwork], band: Band) -> Int? {
        guard networks.contains(where: { $0.band == band }) else { return nil }
        return candidates(band).min { load(networks, band: band, channel: $0) < load(networks, band: band, channel: $1) }
    }
}
