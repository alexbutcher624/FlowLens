import SwiftUI

struct ToolsView: View {
    @EnvironmentObject var store: AppStore

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ZStack {
                FL.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        banner
                        SectionHeader(title: "Debugging tools")
                        LazyVGrid(columns: columns, spacing: 12) {
                            NavigationLink { RepeaterView() } label: { toolCard(icon: "arrow.clockwise.circle.fill", title: "Repeater", subtitle: "Edit & resend requests", color: FL.accent) }.buttonStyle(.plain)
                            NavigationLink { IntruderView() } label: { toolCard(icon: "flame.fill", title: "Intruder", subtitle: "Fuzz payloads at scale", color: FL.danger) }.buttonStyle(.plain)
                            NavigationLink { DecoderView() } label: { toolCard(icon: "chevron.left.forwardslash.chevron.right", title: "Decoder", subtitle: "Base64 · URL · Hex · JWT", color: FL.violet) }.buttonStyle(.plain)
                            NavigationLink { ComparerView() } label: { toolCard(icon: "arrow.left.arrow.right.square.fill", title: "Comparer", subtitle: "Diff two messages", color: FL.teal) }.buttonStyle(.plain)
                            NavigationLink { SiteMapView() } label: { toolCard(icon: "map.fill", title: "Site Map", subtitle: "Hosts and paths", color: FL.info) }.buttonStyle(.plain)
                            NavigationLink { RulesView() } label: { toolCard(icon: "slider.horizontal.3", title: "Rule Center", subtitle: "Rewrite · Block · Mock", color: FL.warning) }.buttonStyle(.plain)
                        }
                        SectionHeader(title: "Active rules")
                        activeSummary
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Tools")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var banner: some View {
        HStack(spacing: 12) {
            Image(systemName: "wand.and.stars").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 2) {
                Text("Burp-class toolkit").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Text("Everything runs on-device — nothing leaves your phone.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
            }
            Spacer()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(FL.brandGradient)
        )
    }

    private func toolCard(icon: String, title: String, subtitle: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            IconTile(icon: icon, color: color, size: 42)
            Text(title).font(.system(size: 15.5, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
            Text(subtitle).font(.system(size: 12)).foregroundStyle(FL.textSecondary).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14, radius: 16)
    }

    private var activeSummary: some View {
        VStack(spacing: 0) {
            summaryRow(icon: "arrow.triangle.branch", title: "Rewrite rules", count: store.rewriteRules.filter { $0.enabled }.count)
            Divider()
            summaryRow(icon: "doc.badge.ellipsis", title: "Map Local mocks", count: store.mapLocalRules.filter { $0.enabled }.count)
            Divider()
            summaryRow(icon: "nosign", title: "Blocked patterns", count: store.blockRules.filter { $0.enabled }.count)
            Divider()
            summaryRow(icon: "pause.circle", title: "Breakpoints", count: store.breakpointRules.filter { $0.enabled }.count)
            Divider()
            summaryRow(icon: "curlybraces", title: "Scripts", count: store.scriptRules.filter { $0.enabled }.count)
            Divider()
            summaryRow(icon: "lock.shield", title: "SSL proxying", count: store.sslConfig.decryptAll ? -1 : store.sslConfig.include.count)
        }
        .card(padding: 4, radius: 16)
    }

    private func summaryRow(icon: String, title: String, count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(FL.accent).frame(width: 22)
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(FL.text)
            Spacer()
            Text(count < 0 ? "All" : "\(count)").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(count == 0 ? FL.textTertiary : FL.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
    }
}
