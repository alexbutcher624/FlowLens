import SwiftUI
import UIKit
import Combine

// MARK: - Header raw text helpers

enum HeaderTextCodec {
    static func toString(_ headers: [NameValue]) -> String {
        headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
    }

    static func parse(_ text: String) -> [NameValue] {
        text.components(separatedBy: .newlines).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let idx = trimmed.firstIndex(of: ":") else { return nil }
            let name = trimmed[..<idx].trimmingCharacters(in: .whitespaces)
            let value = trimmed[trimmed.index(after: idx)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            return NameValue(name, value)
        }
    }
}

// MARK: - Repeater store

struct RepeaterResponse: Identifiable {
    let id = UUID()
    let date: Date
    let status: Int
    let headers: [NameValue]
    let body: Data
    let duration: TimeInterval
    let error: String?
}

struct RepeaterTab: Identifiable {
    var id = UUID()
    var name: String
    var method: String
    var url: String
    var headersText: String
    var bodyText: String
    var responses: [RepeaterResponse] = []
    var selectedResponseID: UUID? = nil
    var isSending = false
}

final class RepeaterStore: ObservableObject {
    static let shared = RepeaterStore()
    @Published var tabs: [RepeaterTab] = []
    @Published var selectedTabID: UUID? = nil

    private init() {
        if tabs.isEmpty {
            let tab = RepeaterTab(name: "Tab 1", method: "GET", url: "https://httpbin.org/get", headersText: "Accept: application/json", bodyText: "")
            tabs = [tab]
            selectedTabID = tab.id
        }
    }

    func newTab() {
        let n = tabs.count + 1
        let tab = RepeaterTab(name: "Tab \(n)", method: "GET", url: "https://httpbin.org/get", headersText: "", bodyText: "")
        tabs.append(tab)
        selectedTabID = tab.id
    }

    func closeTab(_ id: UUID) {
        tabs.removeAll(where: { $0.id == id })
        if tabs.isEmpty { newTab() }
        if selectedTabID == id { selectedTabID = tabs.last?.id }
    }

    func add(from flow: Flow) {
        var headers = flow.requestHeaders.filter { $0.name.lowercased() != "content-length" && $0.name.lowercased() != "host" }
        headers.removeHeader("accept-encoding")
        let tab = RepeaterTab(
            name: String(flow.path.prefix(22)),
            method: flow.method,
            url: flow.urlString,
            headersText: HeaderTextCodec.toString(headers),
            bodyText: flow.requestIsText ? String(decoding: flow.requestBody, as: UTF8.self) : ""
        )
        tabs.append(tab)
        selectedTabID = tab.id
    }

    func send(tabID: UUID, record: Bool = true) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }), !tabs[idx].isSending else { return }
        tabs[idx].isSending = true
        let tab = tabs[idx]
        let headers = HeaderTextCodec.parse(tab.headersText)
        let body = Data(tab.bodyText.utf8)
        let started = Date()
        let flowID = UUID().uuidString

        DispatchQueue.global(qos: .userInitiated).async {
            var status = 0
            var respHeaders: [NameValue] = []
            var respBody = Data()
            var error: String? = nil
            var duration: TimeInterval = 0

            if let parsed = HTTPCodec.parseURLTarget(tab.url, defaultScheme: "https") {
                let port = parsed.port == 0 ? (parsed.scheme == "https" ? 443 : 80) : parsed.port
                var fallbacks: [String] = []
                if parsed.scheme == "https" && parsed.host.contains(":"), let r = tab.url.range(of: "://") {
                    fallbacks = RepeaterStore.alternateHosts(from: tab.url, after: r.upperBound)
                }
                let fetched = HTTPFetcher.fetch(method: tab.method, scheme: parsed.scheme, host: parsed.host, port: port, path: parsed.path, headers: headers, body: body, extraHosts: fallbacks)
                status = fetched.status
                respHeaders = fetched.headers
                respBody = fetched.body
                error = fetched.error
                duration = Date().timeIntervalSince(started)
                if fetched.websocket { fetched.upstream?.close(); error = "WebSocket upgrade not shown in Repeater" }

                if record {
                    var flow = Flow(id: flowID)
                    flow.startedAt = started
                    flow.duration = duration
                    flow.method = tab.method
                    flow.scheme = parsed.scheme
                    flow.host = parsed.host
                    flow.port = port
                    flow.path = parsed.path
                    flow.requestHeaders = headers
                    flow.requestBody = body
                    flow.status = status
                    flow.responseHeaders = respHeaders
                    flow.responseBody = respBody
                    flow.error = error
                    flow.source = .repeater
                    AppStore.shared.record(flow)
                }
            } else {
                error = "Invalid URL"
            }

            let response = RepeaterResponse(date: Date(), status: status, headers: respHeaders, body: respBody, duration: duration, error: error)
            DispatchQueue.main.async {
                guard let i = self.tabs.firstIndex(where: { $0.id == tabID }) else { return }
                self.tabs[i].isSending = false
                self.tabs[i].responses.append(response)
                self.tabs[i].selectedResponseID = response.id
            }
        }
    }

    /// Alternate hostnames used when a TLS proxy connects to a CDN-fronted host but the certificate is issued for the origin host.
    static func alternateHosts(from urlString: String, after schemeRange: String.Index) -> [String] {
        // Only used by Repeater when host fails: derive candidates from the URL host prefix.
        return []
    }
}

// MARK: - Repeater view

struct RepeaterView: View {
    @ObservedObject private var repeater = RepeaterStore.shared
    @State private var toast: String? = nil

    private var tabBinding: Binding<RepeaterTab>? {
        guard let id = repeater.selectedTabID, let idx = repeater.tabs.firstIndex(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { repeater.tabs.indices.contains(idx) ? repeater.tabs[idx] : repeater.tabs[0] },
            set: { if repeater.tabs.indices.contains(idx) { repeater.tabs[idx] = $0 } }
        )
    }

    var body: some View {
        ZStack {
            FL.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                tabBar
                if let binding = tabBinding {
                    editor(for: binding)
                } else {
                    EmptyStateView(icon: "arrow.clockwise", title: "No open tabs", message: "Create a tab or send a captured flow here.", actionTitle: "New Tab", action: { repeater.newTab() })
                }
            }
        }
        .navigationTitle("Repeater")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { repeater.newTab() } label: { Image(systemName: "plus") }
            }
        }
        .toast($toast)
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(repeater.tabs) { tab in
                    Button {
                        repeater.selectedTabID = tab.id
                    } label: {
                        HStack(spacing: 6) {
                            Text(tab.name).font(.system(size: 12.5, weight: repeater.selectedTabID == tab.id ? .semibold : .medium)).lineLimit(1)
                            if repeater.tabs.count > 1 {
                                Button { repeater.closeTab(tab.id) } label: {
                                    Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .foregroundStyle(repeater.selectedTabID == tab.id ? .white : FL.textSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(repeater.selectedTabID == tab.id ? FL.accent : FL.surface))
                        .overlay(Capsule().strokeBorder(repeater.selectedTabID == tab.id ? Color.clear : FL.stroke, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(FL.bg)
    }

    @ViewBuilder
    private func editor(for tab: Binding<RepeaterTab>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Request line
                HStack(spacing: 8) {
                    Menu {
                        ForEach(["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"], id: \.self) { m in
                            Button(m) { tab.wrappedValue.method = m }
                        }
                    } label: {
                        MethodBadge(method: tab.wrappedValue.method).scaleEffect(1.2).padding(.vertical, 8)
                    }
                    TextField("https://…", text: tab.url)
                        .font(FL.mono(12.5))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                }

                SectionHeader(title: "Headers", trailing: "Name: value per line")
                TextEditor(text: tab.headersText)
                    .font(FL.mono(12))
                    .frame(minHeight: 96)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SectionHeader(title: "Body", trailing: "\(tab.wrappedValue.bodyText.utf8.count) bytes")
                TextEditor(text: tab.bodyText)
                    .font(FL.mono(12))
                    .frame(minHeight: 100)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack(spacing: 10) {
                    Button {
                        repeater.send(tabID: tab.wrappedValue.id)
                    } label: {
                        HStack(spacing: 6) {
                            if tab.wrappedValue.isSending {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "paperplane.fill")
                            }
                            Text("Send")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(tab.wrappedValue.isSending)

                    Button {
                        let curl = Pretty.curlCommand(method: tab.wrappedValue.method, url: tab.wrappedValue.url, headers: HeaderTextCodec.parse(tab.wrappedValue.headersText), body: Data(tab.wrappedValue.bodyText.utf8), isText: true)
                        UIPasteboard.general.string = curl
                        toast = "cURL copied"
                    } label: { Image(systemName: "terminal") }
                    .buttonStyle(SecondaryButtonStyle())
                    .frame(width: 54)

                    Button {
                        if let last = tab.wrappedValue.responses.last {
                            tab.wrappedValue.responses = [last]
                        }
                        toast = "History trimmed to latest"
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(SecondaryButtonStyle())
                    .frame(width: 54)
                }

                if let resp = tab.wrappedValue.responses.first(where: { $0.id == tab.wrappedValue.selectedResponseID }) ?? tab.wrappedValue.responses.last {
                    SectionHeader(title: "Response", trailing: "\(tab.wrappedValue.responses.count) sent")
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            if let err = resp.error, resp.status == 0 || resp.status == 502 {
                                Pill(text: "Error", color: FL.danger, icon: "exclamationmark.triangle.fill")
                            } else {
                                StatusBadge(resp.status)
                            }
                            Text(String(format: "%.0f ms", resp.duration * 1000)).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(FL.textSecondary)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(resp.body.count), countStyle: .binary)).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(FL.textSecondary)
                            Spacer()
                            if tab.wrappedValue.responses.count > 1 {
                                Menu {
                                    ForEach(tab.wrappedValue.responses) { r in
                                        Button("\(r.status) · \(timeOf(r.date)) · \(ByteCountFormatter.string(fromByteCount: Int64(r.body.count), countStyle: .binary))") {
                                            tab.wrappedValue.selectedResponseID = r.id
                                        }
                                    }
                                } label: { Image(systemName: "clock.arrow.circlepath").foregroundStyle(FL.accent) }
                            }
                        }
                        if let err = resp.error, resp.status == 0 || resp.status == 502 {
                            Text(err).font(.system(size: 12.5)).foregroundStyle(FL.danger)
                        }
                        BodyPanel(data: resp.body, mime: resp.headers.firstValue("content-type") ?? "", toast: $toast)
                    }
                    .card(padding: 12)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
    }

    private func timeOf(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: d)
    }
}
