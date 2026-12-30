import SwiftUI
import UniformTypeIdentifiers

struct TrafficView: View {
    @EnvironmentObject var store: AppStore
    @State private var filter = TrafficFilter()
    @State private var showFilters = false
    @State private var selection: FlowSelection? = nil
    @State private var showClearConfirm = false
    @State private var showImporter = false
    @State private var toast: String? = nil
    @State private var exportingURL: URL? = nil

    var filtered: [Flow] {
        store.flows.filter { filter.matches($0) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                FL.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    ProxyControlCard(toast: $toast)
                        .padding(.horizontal, 14)
                        .padding(.top, 6)
                    filterBar
                        .padding(.top, 10)
                    if filtered.isEmpty {
                        Spacer()
                        emptyState
                        Spacer()
                        Spacer()
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(spacing: 8) {
                                    ForEach(filtered) { flow in
                                        Button {
                                            selection = FlowSelection(id: flow.id)
                                        } label: {
                                            FlowRow(flow: flow)
                                        }
                                        .buttonStyle(PressableButtonStyle())
                                        .contextMenu { contextMenu(for: flow) }
                                        .id(flow.id)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                            }
                            .refreshable {
                                store.reloadFlows()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Traffic")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showFilters = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "line.3.horizontal.decrease")
                            if activeFilterCount > 0 {
                                Text("\(activeFilterCount)").font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Capsule().fill(FL.accent)).foregroundStyle(.white)
                            }
                        }
                    }
                    .accessibilityLabel("Filters")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            if let url = store.exportHAR() {
                                exportingURL = url
                            }
                        } label: { Label("Export flows as HAR", systemImage: "square.and.arrow.up") }
                        Button { showImporter = true } label: { Label("Import HAR", systemImage: "square.and.arrow.down") }
                        Divider()
                        Button(role: .destructive) { showClearConfirm = true } label: { Label("Clear captured traffic", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .searchable(text: $filter.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "URL, header, body, status…")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .sheet(item: $selection) { sel in
                FlowDetailView(flowID: sel.id)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showFilters) {
                FilterSheet(filter: $filter, availableHosts: uniqueHosts)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: Binding(get: { exportingURL.map { ExportItem(url: $0) } }, set: { exportingURL = $0?.url })) { item in
                ShareSheet(items: [item.url])
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result {
                    let access = url.startAccessingSecurityScopedResource()
                    let count = store.importHAR(url: url)
                    if access { url.stopAccessingSecurityScopedResource() }
                    toast = count > 0 ? "Imported \(count) flows" : "No HAR entries found"
                }
            }
            .confirmationDialog("Clear captured traffic?", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("Clear all (keep pinned)", role: .destructive) { store.clearFlows(); toast = "Traffic cleared" }
                Button("Clear everything", role: .destructive) { store.clearEverything(); toast = "Everything cleared" }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This deletes captured flows stored locally on this device.")
            }
        }
        .toast($toast)
    }

    private var activeFilterCount: Int {
        var n = 0
        if !filter.query.isEmpty { n += 1 }
        if filter.method != nil { n += 1 }
        if filter.statusClass != nil { n += 1 }
        if filter.pinnedOnly { n += 1 }
        if filter.host != nil { n += 1 }
        if filter.source != nil { n += 1 }
        return n
    }

    private var uniqueHosts: [String] {
        Array(Set(store.flows.map { $0.host })).sorted()
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                TagChip(title: "Pinned", selected: filter.pinnedOnly) {
                    filter.pinnedOnly.toggle()
                }
                TagChip(title: "Errors", selected: filter.statusClass == 0) {
                    filter.statusClass = filter.statusClass == 0 ? nil : 0
                }
                TagChip(title: "2xx", selected: filter.statusClass == 200) {
                    filter.statusClass = filter.statusClass == 200 ? nil : 200
                }
                TagChip(title: "3xx", selected: filter.statusClass == 300) {
                    filter.statusClass = filter.statusClass == 300 ? nil : 300
                }
                TagChip(title: "4xx", selected: filter.statusClass == 400) {
                    filter.statusClass = filter.statusClass == 400 ? nil : 400
                }
                TagChip(title: "5xx", selected: filter.statusClass == 500) {
                    filter.statusClass = filter.statusClass == 500 ? nil : 500
                }
                if let host = filter.host {
                    TagChip(title: host, selected: true) { filter.host = nil }
                }
                if filter.isActive {
                    Button {
                        withAnimation { filter = TrafficFilter() }
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(FL.textTertiary)
                    }
                    .padding(.leading, 2)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if store.proxyRunning {
            EmptyStateView(
                icon: "waveform.path.ecg",
                title: filter.isActive ? "No matching flows" : "Listening for traffic",
                message: filter.isActive
                    ? "Try clearing filters or search for something else."
                    : "Set your Wi-Fi proxy to \(store.primaryIP):\(store.settings.port), install and trust the FlowLens root certificate, then browse or open apps."
            )
            .padding(.horizontal, 24)
        } else {
            EmptyStateView(
                icon: "antenna.radiowaves.left.and.right",
                title: "Start capturing",
                message: "Turn on the local proxy, then route this device (or any device on your Wi-Fi) through it.",
                actionTitle: "Start Proxy",
                action: { store.startProxy() }
            )
            .padding(.horizontal, 24)
        }
    }

    @ViewBuilder
    private func contextMenu(for flow: Flow) -> some View {
        Button {
            store.togglePin(flow)
        } label: { Label(flow.isPinned ? "Unpin" : "Pin", systemImage: flow.isPinned ? "pin.slash" : "pin") }

        Button {
            UIPasteboard.general.string = flow.urlString
            toast = "URL copied"
        } label: { Label("Copy URL", systemImage: "doc.on.doc") }

        Button {
            let curl = Pretty.curlCommand(method: flow.method, url: flow.urlString, headers: flow.requestHeaders, body: flow.requestBody, isText: flow.requestIsText)
            UIPasteboard.general.string = curl
            toast = "cURL copied"
        } label: { Label("Copy as cURL", systemImage: "terminal") }

        Button {
            UIPasteboard.general.string = flow.urlString
            RepeaterStore.shared.add(from: flow)
            toast = "Sent to Repeater"
        } label: { Label("Send to Repeater", systemImage: "arrow.clockwise") }

        Button {
            let pattern = flow.host
            if !store.blockRules.contains(where: { $0.pattern == pattern }) {
                store.blockRules.append(BlockRule(name: flow.host, pattern: flow.host))
                toast = "Blocked \(flow.host)"
            } else {
                toast = "\(flow.host) is already blocked"
            }
        } label: { Label("Block host", systemImage: "nosign") }

        Button {
            store.breakpointRules.append(BreakpointRule(name: flow.host, urlPattern: flow.host))
            toast = "Breakpoint added for \(flow.host)"
        } label: { Label("Breakpoint on host", systemImage: "pause.circle") }

        Divider()

        Button(role: .destructive) {
            store.deleteFlow(id: flow.id)
        } label: { Label("Delete flow", systemImage: "trash") }
    }
}

struct FlowSelection: Identifiable {
    let id: String
}

struct ExportItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

// MARK: - Proxy control card

struct ProxyControlCard: View {
    @EnvironmentObject var store: AppStore
    @Binding var toast: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(store.proxyRunning ? FL.success.opacity(0.16) : FL.textTertiary.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: store.proxyRunning ? "bolt.horizontal.circle.fill" : "bolt.horizontal.circle")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(store.proxyRunning ? FL.success : FL.textSecondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.proxyRunning ? "Proxy running" : "Proxy stopped")
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                        .foregroundStyle(FL.text)
                    if store.proxyRunning {
                        Text("\(store.primaryIP):\(store.settings.port) · \(store.settings.decryptHTTPS ? "HTTPS decryption on" : "Tunnel mode")")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(FL.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    } else if let err = store.proxyError {
                        Text(err).font(.system(size: 12)).foregroundStyle(FL.danger).lineLimit(2)
                    } else {
                        Text("Tap start to listen on port \(store.settings.port)")
                            .font(.system(size: 12)).foregroundStyle(FL.textSecondary)
                    }
                }
                Spacer(minLength: 4)
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        store.toggleProxy()
                    }
                    toast = store.proxyRunning ? "Proxy started" : "Proxy stopped"
                } label: {
                    Text(store.proxyRunning ? "Stop" : "Start")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 78, height: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(store.proxyRunning ? FL.danger : FL.accent)
                        )
                }
                .buttonStyle(PressableButtonStyle())
            }
            if store.proxyRunning {
                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = "\(store.primaryIP):\(store.settings.port)"
                        toast = "Proxy address copied"
                    } label: {
                        Label("Copy address", systemImage: "doc.on.doc").font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.bordered).tint(FL.accent).controlSize(.small)
                    NavigationLink {
                        CertificateView()
                    } label: {
                        Label("Install CA", systemImage: "checkmark.shield").font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.bordered).tint(FL.violet).controlSize(.small)
                    Spacer()
                }
            }
        }
        .card(padding: 14, radius: 18)
    }
}

// MARK: - Filter sheet

struct FilterSheet: View {
    @Binding var filter: TrafficFilter
    let availableHosts: [String]
    @Environment(\.dismiss) private var dismiss

    private let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Search options") {
                    Toggle("Regular expression", isOn: $filter.isRegex)
                    Toggle("Search inside headers & body", isOn: $filter.searchBody)
                }
                Section("Method") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 78))], spacing: 8) {
                        ForEach(methods, id: \.self) { m in
                            TagChip(title: m, selected: filter.method == m) {
                                filter.method = filter.method == m ? nil : m
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Status") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 78))], spacing: 8) {
                        TagChip(title: "Errors", selected: filter.statusClass == 0) {
                            filter.statusClass = filter.statusClass == 0 ? nil : 0
                        }
                        ForEach([2, 3, 4, 5], id: \.self) { cls in
                            TagChip(title: "\(cls)xx", selected: filter.statusClass == cls * 100) {
                                filter.statusClass = filter.statusClass == cls * 100 ? nil : cls * 100
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Source") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 86))], spacing: 8) {
                        ForEach([FlowSource.device, .remote, .repeater, .composer, .intruder], id: \.self) { s in
                            TagChip(title: label(for: s), selected: filter.source == s) {
                                filter.source = filter.source == s ? nil : s
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Host") {
                    if availableHosts.isEmpty {
                        Text("No hosts captured yet").foregroundStyle(FL.textTertiary)
                    } else {
                        Picker("Host", selection: $filter.host) {
                            Text("Any host").tag(String?.none)
                            ForEach(availableHosts.prefix(80), id: \.self) { h in
                                Text(h).tag(Optional(h))
                            }
                        }
                    }
                }
                Section {
                    Toggle("Pinned only", isOn: $filter.pinnedOnly)
                    Button("Reset all filters") { filter = TrafficFilter() }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
    }

    private func label(for s: FlowSource) -> String {
        switch s {
        case .device: return "This device"
        case .remote: return "LAN device"
        case .repeater: return "Repeater"
        case .composer: return "Compose"
        case .intruder: return "Intruder"
        }
    }
}
