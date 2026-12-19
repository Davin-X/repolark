import Charts
import RepolarkCore
import SwiftUI

struct DownloadTrend: View {
    let samples: [DownloadSample]

    var body: some View {
        if samples.count > 1 {
            if let warning = samples.downloadAnomaly() {
                Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.rlWarning)
                Text("Latest day vs. previous six-day average · at least 3× higher or down by two thirds.")
                    .font(.rlMeta)
            }
            Text("Total downloads across tracked releases").font(.rlMeta).foregroundStyle(Color.rlMuted)
            Chart(samples, id: \.date) { sample in
                LineMark(x: .value("Date", sample.date), y: .value("Downloads", sample.total))
                    .interpolationMethod(.stepEnd)
            }.chartYScale(domain: .automatic(includesZero: false)).frame(height: 110)
        }
    }
}
