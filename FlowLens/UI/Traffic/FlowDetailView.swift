import SwiftUI
import UIKit

enum DetailTab: String, CaseIterable, Identifiable {
    case overview, headers, body, cookies, timing, raw, websocket
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return "Overview"
        case .headers: return "Headers"
        case .body: return "Body"
        case .cookies: return "Cookies"
        case .timing: return "Timing"
        case .raw: return "Raw"
        case .websocket: return "Frames"
        }
    }
    var icon: String {
        switch self {
        case .overview: return "info.circle"
        case .headers: return "list.bullet.indent"
        case .body: return "doc.text"
        case .cookies: return "circle.hexagongrid"
        case .timing: return "clock"
        case .raw: return "chevron.left.forwardslash.chevron.right"
        case .websocket: return "bolt.horizontal"
        }
    }
}

struct FlowDetailView: View {
    let flowID: String
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var fetched: Flow?
    @State private var tab: DetailTab = .overview
    @State private var showResponse = false
    @State private var notesDraft: String = ""
    @State private var toast: String? = nil
    @State private var shareURL: URL? = nil

    private var flow: Flow? {
        store.flows.first(where: { $0.id == flowID }) ?? fetched
    }

    var body: some View {
        NavigationStack {
            ZStack {
                FL.bg.ignoresSafeArea()
                if let flow = flow {
                    ScrollView {
                        VStack(spacing: 14) {
                            summaryHeader(flow)
                            tabStrip(flow)
                            content(flow)
                                .padding(.horizontal, 14)
                                .padding(.bottom, 28)
                        }
                        .padding(.top, 8)
                    }
                } else {
                    EmptyStateView(icon: "tray", title: "Flow unavailable", message: "This flow may have been deleted.")
                }
            }
            .navigationTitle("Request")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let flow = flow {
                            Button { store.togglePin(flow); toast = flow.isPinned ? "Unpinned" : "Pinned" } label: {
                                Label(flow.isPinned ? "Unpin" : "Pin", systemImage: flow.isPinned ? "pin.slash" : "pin")
                            }
                            Button { RepeaterStore.shared.add(from: flow); toast = "Added to Repeater" } label: {
                                Label("Send to Repeater", systemImage: "arrow.clockwise")
                            }
                            Button { copyCurl(flow) } label: { Label("Copy as cURL", systemImage: "terminal") }
                            Button { shareBody(flow) } label: { Label("Share response body", systemImage: "square.and.arrow.up") }
                            Divider()
                            Button(role: .destructive) { store.deleteFlow(id: flow.id); dismiss() } label: { Label("Delete", systemImage: "trash") }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .onAppear {
                if let f = flow { notesDraft = f.notes } else if let f = Storage.shared.fetchFlow(id: flowID) {
                    fetched = f
                    notesDraft = f.notes
                }
            }
            .sheet(item: Binding(get: { shareURL.map { ExportItem(url: $0) } }, set: { shareURL = $0?.url })) { item in
                ShareSheet(items: [item.url])
            }
        }
        .toast($toast)
    }

    // MARK: Header

    private func summaryHeader(_ flow: Flow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                MethodBadge(method: flow.isWebSocket ? "WS" : flow.method)
                StatusBadge(flow.status)
                if flow.error != nil && (flow.status == nil || flow.status == 502) {
                    Pill(text: "Error", color: FL.danger, icon: "exclamationmark.triangle.fill")
                }
                if flow.blocked { Pill(text: "Blocked", color: FL.danger, icon: "nosign") }
                if flow.mappedLocal { Pill(text: "Mocked", color: FL.violet, icon: "doc.badge.ellipsis") }
                if flow.modified { Pill(text: "Modified", color: FL.warning, icon: "pencil") }
                if flow.breakpointHit { Pill(text: "Intercepted", color: FL.danger, icon: "pause.fill") }
                Spacer()
                if flow.isPinned { Image(systemName: "pin.fill").foregroundStyle(FL.warning) }
            }
            Text(flow.urlString)
                .font(FL.mono(13, weight: .medium))
                .foregroundStyle(FL.text)
                .textSelection(.enabled)
            HStack(spacing: 14) {
                Label(flow.statusText, systemImage: "info.circle")
                Label(String(format: "%.0f ms", flow.duration * 1000), systemImage: "timer")
                Label(flow.responseSizeLabel, systemImage: "internaldrive")
                Spacer()
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(FL.textSecondary)
        }
        .card(padding: 14, radius: 18)
        .padding(.horizontal, 14)
    }

    private func tabStrip(_ flow: Flow) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs(for: flow)) { t in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { tab = t }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: t.icon).font(.system(size: 11.5, weight: .semibold))
                            Text(t.title).font(.system(size: 13, weight: tab == t ? .semibold : .medium))
                        }
                        .foregroundStyle(tab == t ? .white : FL.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Capsule().fill(tab == t ? FL.accent : FL.surface)
                        )
                        .overlay(Capsule().strokeBorder(tab == t ? Color.clear : FL.stroke, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private func tabs(for flow: Flow) -> [DetailTab] {
        flow.isWebSocket ? DetailTab.allCases : DetailTab.allCases.filter { $0 != .websocket }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ flow: Flow) -> some View {
        switch tab {
        case .overview: overviewTab(flow)
        case .headers: headersTab(flow)
        case .body: bodyTab(flow)
        case .cookies: cookiesTab(flow)
        case .timing: timingTab(flow)
        case .raw: rawTab(flow)
        case .websocket: websocketTab(flow)
        }
    }

    @ViewBuilder
    private func perspectivePicker(flow: Flow) -> some View {
        Picker("Perspective", selection: $showResponse) {
            Text("Request").tag(false)
            Text("Response").tag(true)
        }
        .pickerStyle(.segmented)
    }

    private func overviewTab(_ flow: Flow) -> some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Connection")
                InfoRow(label: "Scheme", value: flow.scheme.uppercased(), monospaced: true)
                InfoRow(label: "Host", value: flow.host + flow.portSuffix, monospaced: true)
                InfoRow(label: "Path", value: flow.displayPath, monospaced: true)
                InfoRow(label: "Source", value: sourceLabel(flow.source))
                InfoRow(label: "Started", value: dateLabel(flow.startedAt), monospaced: true)
                InfoRow(label: "Duration", value: String(format: "%.0f ms", flow.duration * 1000), monospaced: true)
                InfoRow(label: "Sent", value: ByteCountFormatter.string(fromByteCount: Int64(flow.requestBody.count), countStyle: .binary))
                InfoRow(label: "Received", value: ByteCountFormatter.string(fromByteCount: Int64(flow.responseBody.count), countStyle: .binary))
                if !flow.responseContentType.isEmpty {
                    InfoRow(label: "Content-Type", value: flow.responseContentType, monospaced: true)
                }
                if let err = flow.error {
                    InfoRow(label: "Error", value: err)
                }
                if flow.isWebSocket {
                    InfoRow(label: "Frames", value: "\(flow.wsFrames.count) WebSocket frames")
                }
            }
            .card()

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Notes")
                TextEditor(text: $notesDraft)
                    .font(.system(size: 13.5))
                    .frame(minHeight: 76)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                Button("Save note") {
                    store.updateNotes(flow.id, notes: notesDraft)
                    toast = "Note saved"
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .card()

            VStack(spacing: 10) {
                Button {
                    RepeaterStore.shared.add(from: flow)
                    toast = "Added to Repeater"
                } label: { Label("Send to Repeater", systemImage: "arrow.clockwise") }
                .buttonStyle(PrimaryButtonStyle())

                HStack(spacing: 10) {
                    Button {
                        copyCurl(flow)
                    } label: { Label("Copy cURL", systemImage: "terminal") }
                    .buttonStyle(SecondaryButtonStyle())

                    Button {
                        UIPasteboard.general.string = flow.error ?? String(format: "%.0f ms", flow.duration * 1000)
                        toast = "Copied"
                    } label: { Label("Copy status", systemImage: "doc.on.doc") }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    @ViewBuilder
    private func headersTab(_ flow: Flow) -> some View {
        VStack(spacing: 12) {
            perspectivePicker(flow: flow)
            VStack(alignment: .leading, spacing: 4) {
                SectionHeader(title: showResponse ? "Response headers" : "Request headers", trailing: "\(showResponse ? flow.responseHeaders.count : flow.requestHeaders.count) items")
                KVList(items: showResponse ? flow.responseHeaders : flow.requestHeaders) { item in
                    UIPasteboard.general.string = "\(item.name): \(item.value)"
                    toast = "Header copied"
                }
            }
            .card()
            if showResponse && flow.responseHeaders.isEmpty {
                Text("No response headers were captured.").font(.system(size: 13)).foregroundStyle(FL.textTertiary).padding(.top, 8)
            }
        }
    }

    @ViewBuilder
    private func bodyTab(_ flow: Flow) -> some View {
        VStack(spacing: 12) {
            perspectivePicker(flow: flow)
            let data = showResponse ? flow.responseBody : flow.requestBody
            let mime = showResponse ? flow.responseContentType : (flow.requestHeaders.firstValue("content-type") ?? "")
            BodyPanel(data: data, mime: mime, toast: $toast)
            if let err = flow.error, showResponse, data.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("No response", systemImage: "exclamationmark.triangle.fill").foregroundStyle(FL.danger).font(.system(size: 14, weight: .semibold))
                    Text(err).font(.system(size: 13)).foregroundStyle(FL.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
        }
    }

    @ViewBuilder
    private func cookiesTab(_ flow: Flow) -> some View {
        let requestCookies = parseCookies(flow.requestHeaders.firstValue("cookie") ?? "")
        let setCookies = flow.responseHeaders.filter { $0.name.lowercased() == "set-cookie" }.map { $0.value }
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Request cookies", trailing: "\(requestCookies.count)")
                if requestCookies.isEmpty {
                    Text("No cookies sent with this request").font(.system(size: 13)).foregroundStyle(FL.textTertiary)
                } else {
                    ForEach(Array(requestCookies.enumerated()), id: \.offset) { _, c in
                        HStack(alignment: .top) {
                            Text(c.name).font(FL.mono(12.5, weight: .semibold)).foregroundStyle(FL.syntaxKey)
                            Spacer()
                            Text(c.value).font(FL.mono(12)).foregroundStyle(FL.text).textSelection(.enabled).multilineTextAlignment(.trailing)
                        }
                        Divider()
                    }
                }
            }
            .card()

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Set-Cookie", trailing: "\(setCookies.count)")
                if setCookies.isEmpty {
                    Text("No Set-Cookie headers in the response").font(.system(size: 13)).foregroundStyle(FL.textTertiary)
                } else {
                    ForEach(Array(setCookies.enumerated()), id: \.offset) { _, raw in
                        let parts = raw.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                        let kv = (parts.first ?? "").split(separator: "=", maxSplits: 1).map(String.init)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(kv.first ?? "").font(FL.mono(12.5, weight: .semibold)).foregroundStyle(FL.syntaxKey)
                                Spacer()
                                Text(kv.count > 1 ? kv[1] : "").font(FL.mono(12)).foregroundStyle(FL.text).textSelection(.enabled)
                            }
                            if parts.count > 1 {
                                HStack(spacing: 6) {
                                    ForEach(parts.dropFirst(), id: \.self) { attr in
                                        Pill(text: attr, color: FL.textSecondary)
                                    }
                                }
                            }
                        }
                        Divider()
                    }
                }
            }
            .card()
        }
    }

    @ViewBuilder
    private func timingTab(_ flow: Flow) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading) {
                    Text(String(format: "%.0f", flow.duration * 1000))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(FL.text)
                    Text("milliseconds total").font(.system(size: 13)).foregroundStyle(FL.textSecondary)
                }
                Spacer()
                Image(systemName: "timer").font(.system(size: 34)).foregroundStyle(FL.accent.opacity(0.7))
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Request → Response").font(.system(size: 12, weight: .semibold)).foregroundStyle(FL.textSecondary)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 6).fill(FL.surfaceHigh).frame(height: 12)
                        RoundedRectangle(cornerRadius: 6).fill(FL.brandGradient).frame(width: geo.size.width * min(1, max(0.06, flow.duration / max(0.001, 2.0))), height: 12)
                    }
                }
                .frame(height: 12)
                HStack {
                    Text("0 ms").font(.system(size: 11, design: .monospaced)).foregroundStyle(FL.textTertiary)
                    Spacer()
                    Text("2 s").font(.system(size: 11, design: .monospaced)).foregroundStyle(FL.textTertiary)
                }
            }
            Divider()
            InfoRow(label: "Started", value: dateLabel(flow.startedAt), monospaced: true)
            InfoRow(label: "Finished", value: dateLabel(flow.startedAt.addingTimeInterval(flow.duration)), monospaced: true)
            InfoRow(label: "Response size", value: ByteCountFormatter.string(fromByteCount: Int64(flow.responseBody.count), countStyle: .binary))
            InfoRow(label: "Request size", value: ByteCountFormatter.string(fromByteCount: Int64(flow.requestBody.count), countStyle: .binary))
        }
        .card()
    }

    @ViewBuilder
    private func rawTab(_ flow: Flow) -> some View {
        VStack(spacing: 12) {
            perspectivePicker(flow: flow)
            let raw: String = showResponse ? serializeResponse(flow) : serializeRequest(flow)
            CodeView(text: raw, kind: .text, fontSize: 11.5)
                .frame(minHeight: 320)
            Button {
                UIPasteboard.general.string = raw
                toast = "Raw HTTP copied"
            } label: { Label("Copy raw message", systemImage: "doc.on.doc") }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    @ViewBuilder
    private func websocketTab(_ flow: Flow) -> some View {
        if flow.wsFrames.isEmpty {
            EmptyStateView(icon: "bolt.horizontal", title: "No frames yet", message: "WebSocket messages appear here as they are exchanged.")
        } else {
            VStack(spacing: 8) {
                ForEach(flow.wsFrames) { frame in
                    HStack {
                        if frame.direction == "down" { Spacer(minLength: 40) }
                        VStack(alignment: frame.direction == "down" ? .trailing : .leading, spacing: 4) {
                            Text(frame.payload)
                                .font(FL.mono(12))
                                .foregroundStyle(FL.text)
                                .textSelection(.enabled)
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(frame.direction == "up" ? FL.accent.opacity(0.18) : FL.surface)
                                )
                            Text("\(frame.direction == "up" ? "↑ sent" : "↓ received") · \(frame.size) B · \(timeString(frame.timestamp))")
                                .font(.system(size: 10.5)).foregroundStyle(FL.textTertiary)
                        }
                        if frame.direction == "up" { Spacer(minLength: 40) }
                    }
                }
            }
        }
    }

    // MARK: Helpers

    private func sourceLabel(_ s: FlowSource) -> String {
        switch s {
        case .device: return "This device"
        case .remote: return "LAN device"
        case .repeater: return "Repeater"
        case .composer: return "Compose"
        case .intruder: return "Intruder"
        }
    }

    private func timeString(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: d)
    }

    private func dateLabel(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f.string(from: d)
    }

    private func parseCookies(_ raw: String) -> [NameValue] {
        raw.split(separator: ";").compactMap { pair in
            let kv = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let n = kv.first, !n.isEmpty else { return nil }
            return NameValue(n, kv.count > 1 ? kv[1] : "")
        }
    }

    private func serializeRequest(_ flow: Flow) -> String {
        var text = "\(flow.method) \(flow.path) HTTP/1.1\r\n"
        for h in flow.requestHeaders { text += "\(h.name): \(h.value)\r\n" }
        text += "\r\n"
        if flow.requestIsText { text += String(decoding: flow.requestBody, as: UTF8.self) }
        else if !flow.requestBody.isEmpty { text += "[binary body: \(flow.requestBody.count) bytes]" }
        return text
    }

    private func serializeResponse(_ flow: Flow) -> String {
        if let err = flow.error, flow.responseBody.isEmpty { return "// No response\n// \(err)" }
        var text = "HTTP/1.1 \(flow.status ?? 0) \(flow.statusText)\r\n"
        for h in flow.responseHeaders { text += "\(h.name): \(h.value)\r\n" }
        text += "\r\n"
        if flow.responseIsText { text += String(decoding: flow.responseBody, as: UTF8.self) }
        else if !flow.responseBody.isEmpty { text += "[binary body: \(flow.responseBody.count) bytes]" }
        return text
    }

    private func copyCurl(_ flow: Flow) {
        let curl = Pretty.curlCommand(method: flow.method, url: flow.urlString, headers: flow.requestHeaders, body: flow.requestBody, isText: flow.requestIsText)
        UIPasteboard.general.string = curl
        toast = "cURL copied"
    }

    private func shareBody(_ flow: Flow) {
        let data = flow.responseIsText ? Data(String(decoding: flow.responseBody, as: UTF8.self).utf8) : flow.responseBody
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flowlens-\(flow.id.prefix(8)).\(flow.responseIsText ? "txt" : "bin")")
        try? data.write(to: url)
        shareURL = url
    }
}
