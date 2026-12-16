import SwiftUI

/// When each nearby network was visible, one row per network, coloured by signal.
struct TimelineCard: View {
    @EnvironmentObject var wifi: WiFiMonitor

    private struct Row {
        let id: String
        let name: String
        let best: Int
        let seen: Int
    }

    private var rows: [Row] {
        var best: [String: Int] = [:], seen: [String: Int] = [:]
        for t in wifi.timeline {
            for (id, r) in t.rssi {
                best[id] = max(best[id] ?? -200, r)
                seen[id, default: 0] += 1
            }
        }
        return best.map { Row(id: $0.key, name: wifi.timelineNames[$0.key] ?? "?", best: $0.value, seen: seen[$0.key] ?? 0) }
            .sorted { $0.best > $1.best }
    }

    var body: some View {
        let list = Array(rows.prefix(28))
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Network timeline", icon: "calendar.day.timeline.left") {
                if let first = wifi.timeline.first?.date {
                    Text("since \(first.formatted(date: .omitted, time: .shortened)) · \(rows.count) networks seen")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
            }
            if wifi.timeline.count < 2 {
                Text("Fills in as scans come in, one every few seconds.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Canvas { ctx, size in
                    let labelW: CGFloat = 150, right: CGFloat = 44, bottom: CGFloat = 16
                    let plotW = size.width - labelW - right
                    let rowH = min((size.height - bottom) / CGFloat(max(list.count, 1)), 22)
                    let t0 = wifi.timeline.first!.date.timeIntervalSinceReferenceDate
                    let t1 = max(wifi.timeline.last!.date.timeIntervalSinceReferenceDate, t0 + 60)
                    func x(_ d: Date) -> CGFloat { labelW + plotW * CGFloat((d.timeIntervalSinceReferenceDate - t0) / (t1 - t0)) }
                    // A scan stands for the time until the next one (capped, so a pause shows as a gap).
                    for (ri, row) in list.enumerated() {
                        let y = CGFloat(ri) * rowH
                        ctx.draw(Text(row.name).font(.system(size: 10.5, weight: .medium)).foregroundColor(Theme.text),
                                 at: CGPoint(x: labelW - 8, y: y + rowH / 2), anchor: .trailing)
                        ctx.fill(Path(roundedRect: CGRect(x: labelW, y: y + rowH * 0.3, width: plotW, height: rowH * 0.4), cornerRadius: 2),
                                 with: .color(Color.white.opacity(0.03)))
                        for (i, t) in wifi.timeline.enumerated() {
                            guard let r = t.rssi[row.id] else { continue }
                            let next = i + 1 < wifi.timeline.count ? wifi.timeline[i + 1].date : t.date.addingTimeInterval(10)
                            let end = min(next, t.date.addingTimeInterval(25))
                            let rect = CGRect(x: x(t.date), y: y + rowH * 0.22, width: max(x(end) - x(t.date) + 0.5, 1.5), height: rowH * 0.56)
                            ctx.fill(Path(rect), with: .color(Theme.signal(r).opacity(0.85)))
                        }
                        ctx.draw(Text("\(row.best)").font(.system(size: 9.5, design: .monospaced)).foregroundColor(Theme.signal(row.best)),
                                 at: CGPoint(x: size.width - 4, y: y + rowH / 2), anchor: .trailing)
                    }
                    let axisY = CGFloat(list.count) * rowH + 9
                    let fmt = Date.FormatStyle(date: .omitted, time: .shortened)
                    ctx.draw(Text(wifi.timeline.first!.date.formatted(fmt)).font(.system(size: 9)).foregroundColor(Theme.faint),
                             at: CGPoint(x: labelW, y: axisY), anchor: .leading)
                    ctx.draw(Text("now").font(.system(size: 9)).foregroundColor(Theme.faint),
                             at: CGPoint(x: labelW + plotW, y: axisY), anchor: .trailing)
                }
            }
        }
        .card()
    }
}

/// Channel recommendation from everything sampled so far, not just the current scan.
struct ChannelAdviceCard: View {
    @EnvironmentObject var wifi: WiFiMonitor

    private func stats(_ band: Band) -> [(channel: Int, stat: ChannelStat)] {
        SpectrumView.candidates(band).compactMap { ch in
            wifi.channelHistory.stats["\(band.rawValue):\(ch)"].map { (ch, $0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Best channel over time", icon: "chart.bar.xaxis") {
                Button("Reset") { wifi.resetChannelHistory() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.dim)
            }
            let samples = wifi.channelHistory.stats.values.map(\.samples).max() ?? 0
            let hours = Date().timeIntervalSince(wifi.channelHistory.since) / 3600
            Text(samples == 0 ? "No samples yet."
                              : "\(samples) scans since \(wifi.channelHistory.since.formatted(date: .abbreviated, time: .shortened))"
                                + (hours < 12 ? ". Leave the app open through an evening for a reliable answer." : "."))
                .font(.system(size: 11)).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach([Band.g2, .g5]) { band in
                        let list = stats(band)
                        if !list.isEmpty {
                            let worst = max(list.map(\.stat.mean).max() ?? 0, 1e-12)
                            let best = list.min { $0.stat.mean < $1.stat.mean }!.channel
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(band.rawValue).font(.system(size: 12, weight: .semibold)).foregroundStyle(band.color)
                                    Spacer()
                                    if list.allSatisfy({ $0.stat.mean == 0 }) {
                                        Text("Every channel is quiet").font(.system(size: 11)).foregroundStyle(Theme.mint)
                                    } else {
                                        Text("Use channel").font(.system(size: 11)).foregroundStyle(Theme.dim)
                                        Text("\(best)").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Theme.mint)
                                    }
                                    if wifi.link.band == band, wifi.link.channel != 0, !list.allSatisfy({ $0.stat.mean == 0 }) {
                                        Text(wifi.link.channel == best ? "· you are on it" : "· you are on \(wifi.link.channel)")
                                            .font(.system(size: 11)).foregroundStyle(wifi.link.channel == best ? Theme.mint : Theme.amber)
                                    }
                                }
                                ForEach(list, id: \.channel) { item in
                                    HStack(spacing: 8) {
                                        Text("\(item.channel)").font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(item.channel == best ? Theme.mint : Theme.dim)
                                            .frame(width: 28, alignment: .trailing)
                                        GeometryReader { g in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Color.white.opacity(0.05))
                                                Capsule().fill(item.channel == best ? Theme.mint : band.color.opacity(0.7))
                                                    .frame(width: max(3, g.size.width * item.stat.mean / worst))
                                            }
                                        }
                                        .frame(height: 6)
                                        // Average interference as a power level; lower is quieter.
                                        Text(item.stat.mean > 0 ? String(format: "%.0f dBm", 10 * log10(item.stat.mean)) : "clear")
                                            .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.dim)
                                            .frame(width: 62, alignment: .trailing)
                                    }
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
