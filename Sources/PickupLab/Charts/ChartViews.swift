import Charts
import PickupLabCore
import SwiftUI

/// One line on a Bode plot.
struct BodeSeries: Identifiable {
    var id: String
    var label: String
    var color: Color
    var dashed = false
    var points: [Curves.Point]
}

extension BodeSeries {
    /// Standard series for a pickup: bench unloaded (dashed), bench loaded, in-guitar (amber).
    static func forView(_ v: PickupView, color: Color, prefix: String = "", includeUnloaded: Bool = true) -> [BodeSeries] {
        var out: [BodeSeries] = []
        if let b = v.bench {
            if includeUnloaded && b.hasUnloaded {
                out.append(BodeSeries(id: prefix + b.id + "u", label: prefix + "Unloaded", color: color.opacity(0.7), dashed: true,
                                      points: Curves.points(b.data, .unloaded)))
            }
            if b.hasLoaded {
                out.append(BodeSeries(id: prefix + b.id + "l", label: prefix + "Loaded", color: color, points: Curves.points(b.data, .loaded)))
            }
        }
        if let g = v.inGuitar {
            out.append(BodeSeries(id: prefix + g.id + "g", label: prefix + "In guitar", color: prefix.isEmpty ? Theme.inGuitar : color,
                                  dashed: !prefix.isEmpty, points: Curves.points(g.data, .loaded)))
        }
        return out
    }
}

/// Magnitude response on a log-frequency axis.
/// A labelled point on a Bode plot, e.g. a resonant peak.
struct PeakMarker: Identifiable {
    var id: String
    var f: Double
    var db: Double
    var color: Color
    var label: String? = nil
    var text: String { label ?? "\(Fmt.hz(f))  \(Fmt.db(db))" }
}

struct BodePlot: View {
    var series: [BodeSeries]
    var yLabel = "dB"
    var fMin: Double = 20
    var fMax: Double = Library.chartMaxHz
    var showLegend = true
    var compact = false
    var peaks: [PeakMarker] = []
    /// Fixed dB range. nil = scale to the data.
    var yDomain: ClosedRange<Double>? = nil

    /// Keeps lines inside a fixed range so very quiet settings run along the floor instead of off the chart.
    private func y(_ db: Double) -> Double {
        guard let d = yDomain else { return db }
        return min(max(db, d.lowerBound), d.upperBound)
    }

    /// Stacks labels of peaks that sit close together so they don't overlap.
    private var peakLayout: [(marker: PeakMarker, level: Int)] {
        var out: [(marker: PeakMarker, level: Int)] = []
        for m in peaks.filter({ $0.f >= fMin && $0.f <= fMax && $0.f.isFinite && $0.db.isFinite }).sorted(by: { $0.f < $1.f }) {
            let near = out.filter { abs(log10($0.marker.f / m.f)) < 0.18 }.map(\.level)
            var level = 0
            while near.contains(level) { level += 1 }
            out.append((m, level))
        }
        return out
    }

    private var yTicks: [Double]? {
        guard let d = yDomain else { return nil }
        let step: Double = d.upperBound - d.lowerBound > 50 ? 12 : 6
        // Ticks on whole steps from the bottom; the top keeps its exact headroom.
        return Array(stride(from: d.lowerBound, through: d.upperBound, by: step))
    }

    private static let ticks: [Double] = [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000]

    var body: some View {
        Chart {
            ForEach(series) { s in
                ForEach(s.points.filter { $0.f >= fMin && $0.f <= fMax }) { p in
                    LineMark(x: .value("Hz", p.f), y: .value(yLabel, y(p.db)), series: .value("Series", s.id))
                        .foregroundStyle(s.color)
                        .lineStyle(StrokeStyle(lineWidth: compact ? 1.2 : 1.8, dash: s.dashed ? [5, 3] : []))
                        .interpolationMethod(.monotone)
                }
            }
            ForEach(peakLayout, id: \.marker.id) { item in
                RuleMark(x: .value("Hz", item.marker.f))
                    .foregroundStyle(item.marker.color.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                PointMark(x: .value("Hz", item.marker.f), y: .value(yLabel, y(item.marker.db)))
                    .foregroundStyle(item.marker.color)
                    .symbolSize(compact ? 18 : 45)
                    .annotation(position: .top, spacing: 6 + CGFloat(item.level) * 20,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if !compact {
                            Text(item.marker.text)
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(item.marker.color)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(.background.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(item.marker.color.opacity(0.5), lineWidth: 0.5))
                        }
                    }
            }
        }
        .chartXScale(domain: fMin...fMax, type: .log)
        .chartXAxis {
            AxisMarks(values: compact ? [100, 1000, 10000] : Self.ticks.filter { $0 >= fMin && $0 <= fMax }) { v in
                AxisGridLine().foregroundStyle(.secondary.opacity(0.2))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.hzTick(d)) } }
            }
        }
        .chartYAxis {
            if let ticks = yTicks {
                AxisMarks(position: .leading, values: ticks) { _ in
                    AxisGridLine().foregroundStyle(.secondary.opacity(0.2))
                    AxisValueLabel()
                }
            } else {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(.secondary.opacity(0.2))
                    AxisValueLabel()
                }
            }
        }
        .chartYAxisLabel(compact ? "" : yLabel, position: .leading)
        .chartXAxisLabel(compact ? "" : "Frequency", alignment: .center)
        .chartLegend(.hidden)
        .modifier(FixedYDomain(domain: yDomain))
        .overlay(alignment: .topTrailing) {
            if showLegend && !compact { legend.padding(6) }
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(series) { s in
                HStack(spacing: 5) {
                    Path { p in p.move(to: CGPoint(x: 0, y: 4)); p.addLine(to: CGPoint(x: 18, y: 4)) }
                        .stroke(s.color, style: StrokeStyle(lineWidth: 2, dash: s.dashed ? [4, 2] : []))
                        .frame(width: 18, height: 8)
                    Text(s.label).font(.caption2)
                }
            }
        }
        .padding(6)
        .background(.background.opacity(0.75), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// Five-axis Tone DNA radar.
struct DnaRadar: View {
    struct Entry: Identifiable {
        var id: String
        var dna: ToneDna
        var color: Color
        var dashed = false
    }

    var entries: [Entry]
    var showLabels = true
    var labelColor: Color = .secondary

    var body: some View {
        Canvas { ctx, size in
            let axes = DnaAxis.allCases
            let inset: CGFloat = showLabels ? 34 : 4
            let r = max(4, min(size.width, size.height) / 2 - inset)
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            func pt(_ i: Int, _ v: Double) -> CGPoint {
                let a = -Double.pi / 2 + Double(i) * 2 * .pi / Double(axes.count)
                return CGPoint(x: c.x + CGFloat(cos(a) * v / 100) * r, y: c.y + CGFloat(sin(a) * v / 100) * r)
            }
            for ring in [25.0, 50, 75, 100] {
                var p = Path()
                for i in axes.indices { i == 0 ? p.move(to: pt(i, ring)) : p.addLine(to: pt(i, ring)) }
                p.closeSubpath()
                ctx.stroke(p, with: .color(.gray.opacity(ring == 100 ? 0.45 : 0.2)), lineWidth: 0.7)
            }
            for i in axes.indices {
                var p = Path(); p.move(to: c); p.addLine(to: pt(i, 100))
                ctx.stroke(p, with: .color(.gray.opacity(0.25)), lineWidth: 0.7)
            }
            for e in entries {
                var p = Path()
                for (i, a) in axes.enumerated() { i == 0 ? p.move(to: pt(i, e.dna[a])) : p.addLine(to: pt(i, e.dna[a])) }
                p.closeSubpath()
                ctx.fill(p, with: .color(e.color.opacity(0.18)))
                ctx.stroke(p, with: .color(e.color), style: StrokeStyle(lineWidth: 1.8, dash: e.dashed ? [4, 3] : []))
            }
            if showLabels {
                for (i, a) in axes.enumerated() {
                    let lp = pt(i, 122)
                    ctx.draw(Text(a.label).font(.system(size: 10, weight: .medium)).foregroundStyle(labelColor), at: lp)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Bars for one DNA profile, with numbers.
struct DnaBars: View {
    var dna: ToneDna
    var color: Color = Theme.gold
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(DnaAxis.allCases) { a in
                HStack(spacing: 8) {
                    Text(a.label).font(.caption).frame(width: 82, alignment: .leading).help(a.help)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.secondary.opacity(0.15))
                            Capsule().fill(color).frame(width: g.size.width * CGFloat(dna[a] / 100))
                        }
                    }
                    .frame(height: 6)
                    Text("\(Int(dna[a].rounded()))").font(.caption.monospacedDigit()).frame(width: 26, alignment: .trailing)
                }
            }
        }
    }
}

/// Small sparkline-style Bode for library cards.
struct MiniBode: View {
    @Environment(AppModel.self) private var model
    var view: PickupView
    var body: some View {
        BodePlot(series: BodeSeries.forView(view, color: Theme.gold), fMin: 50, showLegend: false, compact: true,
                 yDomain: model.library.responseRange)
            .chartYAxis(.hidden)
            .chartXAxis(.hidden)
    }
}

/// Applies a fixed Y scale only when one is given.
private struct FixedYDomain: ViewModifier {
    var domain: ClosedRange<Double>?
    func body(content: Content) -> some View {
        if let domain { content.chartYScale(domain: domain) } else { content }
    }
}
