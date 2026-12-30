import SwiftUI
import Charts

struct InsightsView: View {
    @EnvironmentObject var store: AppStore
    @State private var hosts: [Storage.HostStat] = []
    @State private var aggregate = Storage.AggregateStat(total: 0, bytes: 0, errors: 0, avgMs: 0)
    @State private var hourly: [(hour: Int, count: Int)] = []
    @State private var statusDistribution: [(label: String, count: Int)] = []
    @State private var topPaths: [(path: String, count: Int)] = []
    @State private var loaded = false

    private var totalBytes: Int { aggregate.bytes }
    private var errorRate: Double { aggregate.total > 0 ? Double(aggregate.errors) / Double(aggregate.total) : 0 }

    var body: some View {
        NavigationStack {
            ZStack {
                FL.bg.ignoresSafeArea()
                if store.flows.isEmpty {
                    EmptyStateView(icon: "chart.bar.xaxis", title: "No insights yet", message: "Capture traffic and FlowLens will chart latency, errors, hosts and the busiest paths here.")
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            statGrid
                            throughputCard
                            statusCard
                            hostsCard
                            pathsCard
                        }
                        .padding(14)
                    }
                }
            }
            .navigationTitle("Insights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { load() } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .onAppear { if !loaded || store.statsVersion > 0 { load() } }
            .onChange(of: store.statsVersion) { _ in load() }
        }
    }

    private func load() {
        hosts = Storage.shared.hostStats()
        aggregate = Storage.shared.aggregateStats()
        hourly = Storage.shared.hourlyCounts(hours: 24)
        // Status distribution from in-memory flows
        var buckets: [String: Int] = [:]
        for f in store.flows {
            if let s = f.status {
                buckets["\(s / 100)xx", default: 0] += 1
            } else {
                buckets["Err", default: 0] += 1
            }
        }
        statusDistribution = buckets.map { (label: $0.key, count: $0.value) }.sorted { $0.label < $1.label }
        // Top paths
        var paths: [String: Int] = [:]
        for f in store.flows {
            let basePath = f.path.split(separator: "?").first.map(String.init) ?? f.path
            let key = f.host + basePath
            paths[key, default: 0] += 1
        }
        topPaths = paths.map { (path: $0.key, count: $0.value) }.sorted { $0.count > $1.count }.prefix(8).map { $0 }
        loaded = true
    }

    private var statGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            statTile(icon: "waveform", color: FL.accent, title: "Captured flows", value: "\(aggregate.total)")
            statTile(icon: "clock", color: FL.violet, title: "Avg latency", value: String(format: "%.0f ms", aggregate.avgMs))
            statTile(icon: "internaldrive", color: FL.teal, title: "Data moved", value: fmtBytes(totalBytes))
            statTile(icon: "exclamationmark.triangle", color: errorRate > 0.05 ? FL.danger : FL.success, title: "Error rate", value: String(format: "%.1f%%", errorRate * 100))
        }
    }

    private func statTile(icon: String, color: Color, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                IconTile(icon: icon, color: color, size: 32)
                Spacer()
            }
            Text(value).font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(FL.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12, radius: 14)
    }

    private var throughputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Flows per hour", trailing: "last 24 h")
            if hourly.isEmpty {
                Text("Not enough data yet").font(.system(size: 12.5)).foregroundStyle(FL.textTertiary)
            } else {
                Chart(Array(hourly.enumerated()), id: \.offset) { idx, item in
                    BarMark(
                        x: .value("Hour", idx),
                        y: .value("Flows", item.count)
                    )
                    .foregroundStyle(FL.brandGradient)
                    .cornerRadius(4)
                }
                .chartXAxis {
                    AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(FL.stroke)
                        if let idx = value.as(Int.self), idx < hourly.count {
                            AxisValueLabel {
                                Text(hourLabel(hourly[idx].hour)).font(.system(size: 9))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(FL.stroke)
                        AxisValueLabel().font(.system(size: 9))
                    }
                }
                .frame(height: 150)
            }
        }
        .card(padding: 14)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Status distribution", trailing: "all time")
            if statusDistribution.isEmpty {
                Text("No responses yet").font(.system(size: 12.5)).foregroundStyle(FL.textTertiary)
            } else {
                Chart(statusDistribution, id: \.label) { item in
                    BarMark(x: .value("Status", item.label), y: .value("Count", item.count))
                        .foregroundStyle(statusBucketColor(item.label))
                        .cornerRadius(5)
                }
                .chartXAxis { AxisMarks { _ in AxisValueLabel().font(.system(size: 11)) } }
                .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine().foregroundStyle(FL.stroke); AxisValueLabel().font(.system(size: 9)) } }
                .frame(height: 130)
            }
        }
        .card(padding: 14)
    }

    private var hostsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Top hosts", trailing: "\(hosts.count)")
            if hosts.isEmpty {
                Text("No hosts captured").font(.system(size: 12.5)).foregroundStyle(FL.textTertiary)
            } else {
                let top = Array(hosts.prefix(6))
                let maxCount = top.map { $0.count }.max() ?? 1
                ForEach(top) { stat in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(stat.host).font(FL.mono(11.5, weight: .semibold)).foregroundStyle(FL.text).lineLimit(1)
                            Spacer()
                            Text("\(stat.count) flows · \(fmtBytes(stat.bytes))").font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(FL.textSecondary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3).fill(FL.surfaceHigh)
                                RoundedRectangle(cornerRadius: 3).fill(FL.brandGradient)
                                    .frame(width: max(4, geo.size.width * CGFloat(Double(stat.count) / Double(maxCount))))
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
        }
        .card(padding: 14)
    }

    private var pathsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Most requested paths", trailing: "top 8")
            if topPaths.isEmpty {
                Text("Not enough data yet").font(.system(size: 12.5)).foregroundStyle(FL.textTertiary)
            } else {
                ForEach(Array(topPaths.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 8) {
                        Text(item.path).font(FL.mono(11.5)).foregroundStyle(FL.text).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text("\(item.count)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(FL.accent)
                    }
                    .padding(.vertical, 4)
                    if item.path != topPaths.last?.path { Divider() }
                }
            }
        }
        .card(padding: 14)
    }

    private func statusBucketColor(_ label: String) -> Color {
        switch label {
        case "2xx": return FL.success
        case "3xx": return FL.info
        case "4xx": return FL.warning
        case "5xx", "Err": return FL.danger
        default: return FL.accent
        }
    }

    private func hourLabel(_ hourSlot: Int) -> String {
        let d = Date(timeIntervalSince1970: Double(hourSlot) * 3600)
        let f = DateFormatter()
        f.dateFormat = "HH"
        return f.string(from: d)
    }

    private func fmtBytes(_ n: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .binary)
    }
}
