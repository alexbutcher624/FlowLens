import SwiftUI
import UIKit

struct SiteMapView: View {
    @EnvironmentObject var store: AppStore
    @State private var query = ""
    @State private var expandedHosts: Set<String> = []
    @State private var selectedHost: String? = nil

    private var hostGroups: [(host: String, flows: [Flow])] {
        var groups: [String: [Flow]] = [:]
        for f in store.flows {
            groups[f.host, default: []].append(f)
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        return groups
            .map { (host: $0.key, flows: $0.value) }
            .filter { q.isEmpty || $0.host.localizedCaseInsensitiveContains(q) || $0.flows.contains(where: { $0.path.localizedCaseInsensitiveContains(q) }) }
            .sorted { $0.host < $1.host }
    }

    var body: some View {
        ZStack {
            FL.bg.ignoresSafeArea()
            if store.flows.isEmpty {
                EmptyStateView(icon: "map", title: "No site map yet", message: "Capture some traffic and FlowLens will build a tree of every host and path you visit.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(hostGroups.indices, id: \.self) { idx in
                            hostCard(hostGroups[idx].host, flows: hostGroups[idx].flows)
                        }
                    }
                    .padding(14)
                }
            }
        }
        .navigationTitle("Site Map")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Host or path")
        .sheet(item: Binding(get: { selectedHost.map { HostSelection(host: $0) } }, set: { selectedHost = $0?.host })) { sel in
            HostFlowsSheet(host: sel.host).environmentObject(store)
        }
    }

    @ViewBuilder
    private func hostCard(_ host: String, flows: [Flow]) -> some View {
        let isExpanded = expandedHosts.contains(host)
        let paths = Array(Set(flows.map { $0.path })).sorted()
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if isExpanded { expandedHosts.remove(host) } else { expandedHosts.insert(host) }
            } label: {
                HStack(spacing: 10) {
                    IconTile(icon: "globe", color: FL.accent, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(host).font(FL.mono(12.5, weight: .semibold)).foregroundStyle(FL.text).lineLimit(1)
                        Text("\(flows.count) flows · \(paths.count) paths").font(.system(size: 11.5)).foregroundStyle(FL.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(FL.textTertiary).rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(12)
            }
            .buttonStyle(.plain)
            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(paths.prefix(40), id: \.self) { p in
                        HStack(spacing: 8) {
                            Image(systemName: p.contains("?") ? "questionmark.circle" : "doc").font(.system(size: 10)).foregroundStyle(FL.textTertiary)
                            Text(p).font(FL.mono(11.5)).foregroundStyle(FL.text).lineLimit(1).truncationMode(.middle)
                            Spacer()
                        }
                        .padding(.vertical, 5)
                    }
                    if paths.count > 40 {
                        Text("+ \(paths.count - 40) more paths").font(.system(size: 11.5)).foregroundStyle(FL.textTertiary).padding(.vertical, 4)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(FL.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(FL.stroke, lineWidth: 1))
        .contextMenu {
            Button {
                UIPasteboard.general.string = host
            } label: { Label("Copy host", systemImage: "doc.on.doc") }
            Button {
                selectedHost = host
            } label: { Label("View flows", systemImage: "list.bullet") }
        }
        .onTapGesture(count: 2) { selectedHost = host }
    }
}

struct HostSelection: Identifiable {
    let host: String
    var id: String { host }
}

struct HostFlowsSheet: View {
    let host: String
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: FlowSelection? = nil

    private var flows: [Flow] { store.flows.filter { $0.host == host } }

    var body: some View {
        NavigationStack {
            List(flows) { flow in
                Button { selection = FlowSelection(id: flow.id) } label: { FlowRow(flow: flow) }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .background(FL.bg)
            .navigationTitle(host)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .sheet(item: $selection) { sel in
                FlowDetailView(flowID: sel.id).environmentObject(store)
            }
        }
    }
}
