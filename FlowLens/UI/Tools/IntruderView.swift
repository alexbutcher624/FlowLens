import SwiftUI
import UIKit

struct IntruderResult: Identifiable {
    let id = UUID()
    let index: Int
    let position: Int
    let payload: String
    let status: Int
    let length: Int
    let duration: TimeInterval
    let error: String?
    let headers: [NameValue]
    let body: Data
}

struct IntruderView: View {
    @EnvironmentObject var store: AppStore
    @State private var template = """
    GET https://httpbin.org/anything?user=§admin§ HTTP/1.1
    Accept: application/json

    """
    @State private var payloadsText = "admin\npassword\n123456\nroot\ntest"
    @State private var delayMs: Double = 60
    @State private var results: [IntruderResult] = []
    @State private var running = false
    @State private var cancelled = false
    @State private var selected: IntruderResult? = nil
    @State private var toast: String? = nil

    private var positions: Int {
        let parts = template.components(separatedBy: "§")
        return max(0, (parts.count - 1) / 2)
    }

    private var payloadList: [String] {
        payloadsText.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        ZStack {
            FL.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Request template", trailing: positions > 0 ? "\(positions) position\(positions == 1 ? "" : "s")" : "No markers")
                        Text("First line: METHOD URL HTTP/1.1 · following lines: headers · blank line · body. Wrap payload positions with § like §admin§.")
                            .font(.system(size: 12)).foregroundStyle(FL.textSecondary)
                        TextEditor(text: $template)
                            .font(FL.mono(12))
                            .frame(minHeight: 140)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                    }
                    .card(padding: 12)

                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Payloads", trailing: "\(payloadList.count) · one per line")
                        TextEditor(text: $payloadsText)
                            .font(FL.mono(12))
                            .frame(minHeight: 110)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                    }
                    .card(padding: 12)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Throttle").font(.system(size: 13, weight: .semibold)).foregroundStyle(FL.textSecondary)
                            Slider(value: $delayMs, in: 0...500, step: 10)
                            Text("\(Int(delayMs)) ms").font(.system(size: 12, design: .monospaced)).foregroundStyle(FL.textSecondary).frame(width: 62, alignment: .trailing)
                        }
                        HStack(spacing: 10) {
                            Button {
                                if running { cancelled = true; IntruderControl.shared.cancelled = true } else { start() }
                            } label: {
                                Label(running ? "Stop" : "Start attack", systemImage: running ? "stop.fill" : "flame.fill")
                            }
                            .buttonStyle(PrimaryButtonStyle(color: running ? FL.danger : FL.accent))

                            Button {
                                results.removeAll()
                            } label: { Label("Clear", systemImage: "trash") }
                            .buttonStyle(SecondaryButtonStyle())
                            .frame(width: 110)
                            .disabled(running)
                        }
                        if positions == 0 {
                            Label("Add § around a payload position in the template first.", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12.5)).foregroundStyle(FL.warning)
                        }
                    }
                    .card(padding: 12)

                    if !results.isEmpty {
                        SectionHeader(title: "Results", trailing: "\(results.count)")
                        VStack(spacing: 6) {
                            ForEach(results.sorted(by: { $0.length > $1.length })) { r in
                                Button { selected = r } label: {
                                    HStack(spacing: 10) {
                                        Text("#\(r.index)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(FL.textTertiary).frame(width: 34, alignment: .leading)
                                        Text(r.payload).font(FL.mono(12, weight: .semibold)).foregroundStyle(FL.text).lineLimit(1)
                                        Spacer(minLength: 4)
                                        if r.error != nil && r.status == 0 { Pill(text: "err", color: FL.danger) }
                                        else { StatusBadge(r.status) }
                                        Text("\(r.length) B").font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(FL.textSecondary).frame(width: 58, alignment: .trailing)
                                        Text(String(format: "%.0fms", r.duration * 1000)).font(.system(size: 11, design: .monospaced)).foregroundStyle(FL.textTertiary).frame(width: 48, alignment: .trailing)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 9)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.surface))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
        .navigationTitle("Intruder")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selected) { r in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack { StatusBadge(r.status); Text(r.payload).font(FL.mono(12, weight: .semibold)); Spacer() }
                        if let err = r.error { Text(err).font(.system(size: 12.5)).foregroundStyle(FL.danger) }
                        BodyPanel(data: r.body, mime: r.headers.firstValue("content-type") ?? "", toast: $toast)
                    }.padding(14)
                }
                .background(FL.bg)
                .navigationTitle("Result #\(r.index)")
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
        }
        .toast($toast)
    }

    private func formatted(_ raw: String) -> [String] {
        let parts = raw.components(separatedBy: "§")
        guard parts.count >= 3 else { return [raw] }
        var out: [String] = []
        var i = 0
        while i + 2 < parts.count {
            out.append(parts[i] + "§" + parts[i + 1] + "§") // placeholder marker retained
            i += 2
        }
        return out
    }

    /// Produces the request text with the selected marker position replaced by the payload.
    private func inject(payload: String, position target: Int, into template: String) -> String {
        let chars = Array(template)
        var result = ""
        var i = 0
        var posIndex = 0
        while i < chars.count {
            if chars[i] == "§" {
                var j = i + 1
                while j < chars.count && chars[j] != "§" { j += 1 }
                let inner = String(chars[(i + 1)..<j])
                if posIndex == target { result += payload } else { result += inner }
                posIndex += 1
                i = j + 1
            } else {
                result.append(chars[i]); i += 1
            }
        }
        return result
    }

    private func start() {
        let positionsCount = positions
        guard positionsCount > 0, !payloadList.isEmpty else { return }
        running = true
        cancelled = false
        IntruderControl.shared.cancelled = false
        results.removeAll()
        let jobs = payloadList
        let tpl = template
        let delay = Int(delayMs)
        let limit = 150

        DispatchQueue.global(qos: .userInitiated).async {
            var counter = 0
            outer: for p in 0..<positionsCount {
                for payload in jobs {
                    if self.cancelled || counter >= limit { break outer }
                    // Check cancellation on main safely through a shared atomic-ish flag via userDefaults-free singleton
                    if IntruderControl.shared.cancelled { break outer }
                    counter += 1
                    let text = self.inject(payload: payload, position: p, into: tpl)
                    let request = IntruderView.parseRaw(text)
                    let started = Date()
                    var status = 0
                    var headers: [NameValue] = []
                    var body = Data()
                    var err: String? = nil
                    var duration: TimeInterval = 0
                    if let request {
                        let fetched = HTTPFetcher.fetch(method: request.method, scheme: request.scheme, host: request.host, port: request.port, path: request.path, headers: request.headers, body: request.body)
                        status = fetched.status
                        headers = fetched.headers
                        body = fetched.body
                        err = fetched.error
                        duration = Date().timeIntervalSince(started)
                        fetched.upstream?.close()

                        if counter <= 120 {
                            var flow = Flow()
                            flow.startedAt = started
                            flow.duration = duration
                            flow.method = request.method
                            flow.scheme = request.scheme
                            flow.host = request.host
                            flow.port = request.port
                            flow.path = request.path
                            flow.requestHeaders = request.headers
                            flow.requestBody = request.body
                            flow.status = status
                            flow.responseHeaders = headers
                            flow.responseBody = body
                            flow.error = err
                            flow.source = .intruder
                            AppStore.shared.record(flow)
                        }
                    } else {
                        err = "Invalid request template"
                    }
                    let result = IntruderResult(index: counter, position: p, payload: payload, status: status, length: body.count, duration: duration, error: err, headers: headers, body: body)
                    DispatchQueue.main.async {
                        self.results.append(result)
                    }
                    if delay > 0 { Thread.sleep(forTimeInterval: Double(delay) / 1000.0) }
                }
            }
            DispatchQueue.main.async {
                self.running = false
            }
        }
    }

    static func parseRaw(_ text: String) -> (method: String, scheme: String, host: String, port: Int, path: String, headers: [NameValue], body: Data)? {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let sepRange = normalized.range(of: "\n\n")
        let headPart = sepRange.map { String(normalized[..<$0.lowerBound]) } ?? normalized
        let bodyPart = sepRange.map { String(normalized[$0.upperBound...]) } ?? ""
        let lines = headPart.components(separatedBy: "\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else { return nil }
        let method = parts[0].uppercased()
        var urlString = parts[1]
        if !urlString.hasPrefix("http") { urlString = "https://" + urlString }
        guard let parsed = HTTPCodec.parseURLTarget(urlString, defaultScheme: "https") else { return nil }
        let port = parsed.port == 0 ? (parsed.scheme == "https" ? 443 : 80) : parsed.port
        var headers: [NameValue] = []
        for line in lines.dropFirst() {
            if let idx = line.firstIndex(of: ":") {
                let n = line[..<idx].trimmingCharacters(in: .whitespaces)
                let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { headers.append(NameValue(n, v)) }
            }
        }
        return (method, parsed.scheme, parsed.host, port, parsed.path, headers, Data(bodyPart.utf8))
    }
}

final class IntruderControl {
    static let shared = IntruderControl()
    var cancelled = false
}
