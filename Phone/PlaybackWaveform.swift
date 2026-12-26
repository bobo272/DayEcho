import SwiftUI
#if canImport(DSWaveformImageViews)
import DSWaveformImage
import DSWaveformImageViews
#endif

struct PlaybackWaveform: View {
    let url: URL
    let progress: Double

    var body: some View {
        #if canImport(DSWaveformImageViews)
        WaveformView(audioURL: url, configuration: .init(
            style: .striped(.init(color: .systemBlue, width: 2, spacing: 1.5)),
            damping: .init(percentage: 0.045, sides: .both),
            verticalScalingFactor: 0.78
        )) { shape in
            let trace = shape.stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
            trace.foregroundStyle(.secondary.opacity(0.42))
                .overlay(alignment: .leading) {
                    trace.foregroundStyle(.tint)
                        .mask(alignment: .leading) {
                            Rectangle().padding(.vertical, -9).scaleEffect(x: min(max(progress, 0), 1), anchor: .leading)
                        }
                }
        }
        .accessibilityHidden(true)
        #else
        EmptyView()
        #endif
    }
}
