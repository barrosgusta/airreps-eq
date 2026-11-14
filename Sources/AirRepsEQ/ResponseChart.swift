import Charts
import SwiftUI

struct ResponseChart: View {
    let draft: EQProfile
    let stored: EQProfile?
    @Binding var selected: Int?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private static let frequencies = [20.0, 50, 100, 200, 500, 1_000, 2_000, 5_000, 10_000, 20_000]
    private static let decibels = [-12.0, -6, 0, 6, 12]
    private static let domain = log10(20.0)...log10(20_000.0)
    private static let sampleCount = 240

    private var teal: Color {
        colorScheme == .dark ? Color(red: 0.29, green: 0.86, blue: 0.78)
            : Color(red: 0.00, green: 0.46, blue: 0.42)
    }

    var body: some View {
        let curve = samples(draft)
        let saved = stored.map(samples) ?? []
        let yLimit = max(12, ceil((curve + saved).map { abs($0.gain) }.max() ?? 0))
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                Text("Frequency response")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                legend("Draft", color: teal)
                if !saved.isEmpty { legend("Saved EQ", color: .secondary, dashed: true) }
            }
            Chart {
                RuleMark(y: .value("Unity", 0.0))
                    .foregroundStyle(Color(nsColor: .separatorColor))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                ForEach(curve) { sample in
                    responseArea(sample)
                }
                ForEach(saved) { sample in
                    responseLine(sample, saved: true)
                }
                ForEach(curve) { sample in
                    responseLine(sample, saved: false)
                }
                ForEach(draft.bands.indices, id: \.self) { index in
                    let band = draft.bands[index]
                    if band.isValid {
                        PointMark(x: .value("Band frequency", log10(band.frequency)),
                                  y: .value("Band gain", band.gain))
                            .symbol {
                                let highlighted = selected == index
                                Circle()
                                    .strokeBorder(teal, lineWidth: 1.5)
                                    .background(highlighted ? teal : Color(nsColor: .controlBackgroundColor),
                                                in: Circle())
                                    .frame(width: highlighted ? 12 : 8, height: highlighted ? 12 : 8)
                            }
                    }
                }
            }
            .chartXScale(domain: Self.domain, range: .plotDimension(startPadding: 11, endPadding: 25))
            .chartYScale(domain: (-yLimit)...yLimit, range: .plotDimension(padding: 8))
            .chartXAxis {
                AxisMarks(values: Self.frequencies.map { log10($0) }) { value in
                    AxisGridLine().foregroundStyle(Color(nsColor: .separatorColor).opacity(contrast == .increased ? 0.9 : 0.45))
                    if let position = value.as(Double.self) {
                        AxisValueLabel(collisionResolution: .disabled) {
                            Text(frequencyLabel(pow(10, position)))
                                .monospacedDigit()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: Self.decibels) { value in
                    AxisGridLine().foregroundStyle(Color(nsColor: .separatorColor).opacity(contrast == .increased ? 0.9 : 0.45))
                    if let gain = value.as(Double.self) {
                        AxisValueLabel {
                            Text(gainLabel(gain))
                                .monospacedDigit()
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let plot = proxy.plotFrame {
                        let origin = geometry[plot].origin
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .gesture(SpatialTapGesture().onEnded { event in
                                let point = CGPoint(x: event.location.x - origin.x, y: event.location.y - origin.y)
                                selectBand(near: point, in: proxy)
                            })
                    }
                }
                .accessibilityHidden(true)
            }
            .accessibilityLabel("Modeled equalizer frequency response before headroom")
            .accessibilityValue(responseSummary(curve))
            .accessibilityHint("Select a filter using the Bands controls below.")
            Text("Frequency in Hz · 48 kHz model before headroom")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: contrast == .increased ? 1.5 : 1)
                .allowsHitTesting(false)
        }
    }

    private func responseSummary(_ samples: [Sample]) -> String {
        guard let peak = samples.max(by: { $0.gain < $1.gain }),
              let dip = samples.min(by: { $0.gain < $1.gain }) else { return "" }
        if abs(peak.gain) < 0.05 && abs(dip.gain) < 0.05 { return "Flat response" }
        let decibels = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return "Draft range: \(dip.gain.formatted(decibels)) to \(peak.gain.formatted(decibels)) decibels"
    }

    private func responseArea(_ sample: Sample) -> some ChartContent {
        let x = PlottableValue<Double>.value("Frequency", sample.position)
        let baseline = PlottableValue<Double>.value("Unity", 0)
        let gain = PlottableValue<Double>.value("Draft gain", sample.gain)
        let fill = teal.opacity(colorScheme == .dark ? 0.14 : 0.10)
        return AreaMark(x: x, yStart: baseline, yEnd: gain)
            .foregroundStyle(fill)
    }

    private func responseLine(_ sample: Sample, saved: Bool) -> some ChartContent {
        let stroke = saved ? StrokeStyle(lineWidth: 1.6, dash: [5, 4])
                           : StrokeStyle(lineWidth: contrast == .increased ? 3 : 2)
        return LineMark(x: .value("Frequency", sample.position),
                        y: .value("Gain", sample.gain),
                        series: .value("Curve", saved ? "Saved EQ" : "Draft"))
            .foregroundStyle(saved ? Color(nsColor: .secondaryLabelColor) : teal)
            .lineStyle(stroke)
    }

    private struct Sample: Identifiable {
        let position: Double
        let gain: Double
        var id: Double { position }
    }

    private func samples(_ profile: EQProfile) -> [Sample] {
        let response = DSP.response(for: profile.bands)
        return (0...Self.sampleCount).map { step in
            let progress = Double(step) / Double(Self.sampleCount)
            let position = Self.domain.lowerBound + progress * (Self.domain.upperBound - Self.domain.lowerBound)
            return Sample(position: position, gain: response(pow(10, position)))
        }
    }

    private func selectBand(near point: CGPoint, in proxy: ChartProxy) {
        let closest = draft.bands.enumerated().compactMap { index, band -> (Int, CGFloat)? in
            guard band.isValid,
                  let x = proxy.position(forX: log10(band.frequency)),
                  let y = proxy.position(forY: band.gain) else { return nil }
            return (index, hypot(x - point.x, y - point.y))
        }.min { $0.1 < $1.1 }
        if let closest, closest.1 <= 20 { selected = closest.0 }
    }

    private func gainLabel(_ gain: Double) -> String {
        let value = Int(gain)
        if value == 0 { return "0 dB" }
        return value > 0 ? "+\(value)" : "−\(-value)"
    }

    private func frequencyLabel(_ frequency: Double) -> String {
        let rounded = Int(frequency.rounded())
        return rounded < 1_000 ? String(rounded) : "\(rounded / 1_000)k"
    }

    private func legend(_ title: String, color: Color, dashed: Bool = false) -> some View {
        HStack(spacing: 6) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 4))
                path.addLine(to: CGPoint(x: 18, y: 4))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dashed ? [4, 3] : []))
            .frame(width: 18, height: 8)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
