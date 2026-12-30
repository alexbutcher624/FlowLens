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
    @State private var showRoute = false
    @State private var showCerts = false
    @State private var groupByHost = false

    var filtered: [Flow] {
        store.flows.filter { filter.matches($0) }
    }

    private var hostGroups: [HostGroup] {
        var order: [String] = []
        var map: [String: [Flow]] = [:]
        for f in filtered {
            if map[f.host] == nil {
                order.append(f.host)
                map[f.host] = []
            }
            map[f.host]?.append(f)
        }
        return order.map { HostGroup(host: $0, flows: map[$0] ?? []) }
    }

    struct HostGroup: Identifiable {
        var id: String { host }
        let host: String
        let flows: [Flow]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackdrop()
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 9) {
                                CaptureHeroCard(toast: $toast,
                                                onOpenCerts: { showCerts = true },
                                                onOpenRouting: { showRoute = true })
                                    .padding(.bottom, 2)

                                filterBar
                                    .padding(.horizontal, -14)

                                if filtered.isEmpty {
                                    emptyState
                                        .padding(.top, 26)
                                } else if groupByHost {
                                    ForEach(hostGroups) { group in
                                        hostHeader(group)
                                        ForEach(group.flows) { flow in
                                            flowButton(flow)
                                        }
                                    }
                                } else {
                                    ForEach(filtered) { flow in
                                        flowButton(flow)
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 8)
                            .padding(.bottom, 26)
                        }
                        .refreshable { store.reloadFlows() }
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
                            if let url = store.exportHAR() { exportingURL = url }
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
                FlowDetailView(flowID: sel.id).environmentObject(store)
            }
            .sheet(isPresented: $showFilters) {
                FilterSheet(filter: $filter, availableHosts: uniqueHosts)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showRoute) {
                RouteTrafficSheet().environmentObject(store)
                    .presentationDetents([.large])
            }
            .sheet(isPresented: $showCerts) {
                NavigationStack {
                    CertificateView().environmentObject(store)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { showCerts = false }.fontWeight(.semibold)
                            }
                        }
                }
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
            .onAppear { store.refreshTrust() }
        }
        .toast($toast)
    }

    // MARK: Rows

    private func flowButton(_ flow: Flow) -> some View {
        Button {
            selection = FlowSelection(id: flow.id)
        } label: {
            FlowCard(flow: flow)
        }
        .buttonStyle(PressableButtonStyle())
        .contextMenu { contextMenu(for: flow) }
        .id(flow.id)
    }

    private func hostHeader(_ group: HostGroup) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "globe")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(FL.accent)
            Text(group.host)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(FL.text)
                .lineLimit(1)
                .truncationMode(.middle)
            Text("\(group.flows.count)")
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(FL.accent)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(FL.accent.opacity(0.14)))
            Spacer()
            Button {
                filter.host = group.host
                FLHaptic.tap()
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 13)).foregroundStyle(FL.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 6)
        .padding(.horizontal, 4)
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
                Button {
                    FLHaptic.tap()
                    withAnimation(FLMotion.snappy) { groupByHost.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: groupByHost ? "square.stack.3d.up.fill" : "list.bullet")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(groupByHost ? "Hosts" : "List")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(groupByHost ? .white : FL.textSecondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(groupByHost ? FL.violet : FL.surfaceHigh))
                    .overlay(Capsule().strokeBorder(groupByHost ? Color.clear : FL.stroke, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 2)

                TagChip(title: "Pinned", selected: filter.pinnedOnly) { filter.pinnedOnly.toggle() }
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
                        withAnimation(FLMotion.snappy) { filter = TrafficFilter() }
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
            VStack(spacing: 16) {
                ZStack {
                    PulseRings(color: FL.accent, active: true)
                    Circle().fill(FL.accent.opacity(0.12)).frame(width: 92, height: 92)
                    Image(systemName: filter.isActive ? "line.3.horizontal.decrease.circle" : "dot.radiowaves.left.and.right")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(FL.accent)
                }
                .frame(width: 130, height: 130)
                Text(filter.isActive ? "No matching flows" : "Listening for traffic")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundStyle(FL.text)
                Text(filter.isActive
                     ? "Try clearing filters or searching for something else."
                     : "Open an app or browse the web. If nothing appears, route this device through FlowLens — start with the Wi-Fi proxy button below.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(FL.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, 18)
                HStack(spacing: 10) {
                    if filter.isActive {
                        Button("Clear filters") { withAnimation(FLMotion.snappy) { filter = TrafficFilter() } }
                            .buttonStyle(PrimaryButtonStyle())
                            .frame(maxWidth: 200)
                    } else {
                        Button {
                            FLHaptic.tap()
                            showRoute = true
                        } label: { Label("Route traffic", systemImage: "arrow.triangle.branch") }
                            .buttonStyle(PrimaryButtonStyle())
                            .frame(maxWidth: 190)
                        if !store.caTrusted {
                            Button {
                                FLHaptic.tap()
                                showCerts = true
                            } label: { Label("Install CA", systemImage: "checkmark.shield") }
                                .buttonStyle(SecondaryButtonStyle())
                                .frame(maxWidth: 150)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        } else {
            VStack(spacing: 16) {
                ZStack {
                    Circle().fill(FL.accent.opacity(0.12)).frame(width: 92, height: 92)
                    Image(systemName: "power")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(FL.accent)
                }
                Text("Ready when you are")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundStyle(FL.text)
                Text("Tap the power orb above to start capturing. Then install the root certificate and route traffic through FlowLens.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(FL.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, 18)
                Button {
                    FLHaptic.rigid()
                    withAnimation(FLMotion.bouncy) { store.startProxy() }
                    toast = "Capture started on port \(store.settings.port)"
                } label: { Label("Start capturing", systemImage: "bolt.fill") }
                    .buttonStyle(PrimaryButtonStyle())
                    .frame(maxWidth: 220)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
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
            RepeaterStore.shared.add(from: flow)
            toast = "Sent to Repeater"
        } label: { Label("Send to Repeater", systemImage: "arrow.clockwise") }

        Button {
            store.breakpointRules.append(BreakpointRule(name: flow.host, urlPattern: flow.host))
            toast = "Breakpoint added for \(flow.host)"
        } label: { Label("Breakpoint on host", systemImage: "pause.circle") }

        Button {
            let pattern = flow.host
            if !store.blockRules.contains(where: { $0.pattern == pattern }) {
                store.blockRules.append(BlockRule(name: flow.host, pattern: flow.host))
                toast = "Blocked \(flow.host)"
            } else {
                toast = "\(flow.host) is already blocked"
            }
        } label: { Label("Block host", systemImage: "nosign") }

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
