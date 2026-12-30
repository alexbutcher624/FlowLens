import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ComposeView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var request = ComposedRequest()
    @State private var showSaved = false
    @State private var showEnv = false
    @State private var showCurl = false
    @State private var sending = false
    @State private var response: ComposeResponse? = nil
    @State private var toast: String? = nil
    @State private var showCollections = false

    private let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    var body: some View {
        NavigationStack {
            ZStack {
                FL.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        requestLine
                        tabsRow
                        tabContent
                        sendRow
                        if let response {
                            responseCard(response)
                        }
                    }
                    .padding(14)
                }
            }
            .navigationTitle("Compose")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button { showSaved = true } label: { Label("Saved requests", systemImage: "tray.full") }
                        Button { showCollections = true } label: { Label("Collections", systemImage: "folder") }
                        Button { showEnv = true } label: { Label("Environments", systemImage: "chevron.left.forwardslash.chevron.right") }
                        Divider()
                        Button { showCurl = true } label: { Label("Import from cURL", systemImage: "terminal") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        request.updatedAt = Date()
                        store.saveRequest(request)
                        toast = "Request saved"
                    } label: { Image(systemName: "square.and.arrow.down") }
                }
            }
            .sheet(isPresented: $showSaved) { SavedRequestsSheet(request: $request).environmentObject(store) }
            .sheet(isPresented: $showEnv) { EnvironmentsSheet().environmentObject(store) }
            .sheet(isPresented: $showCurl) {
                CurlImportSheet { parsed in
                    request = parsed
                    toast = "Imported cURL request"
                }
            }
            .sheet(isPresented: $showCollections) { CollectionsSheet().environmentObject(store) }
        }
        .toast($toast)
    }

    // MARK: Request line

    private var requestLine: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(methods, id: \.self) { m in Button(m) { request.method = m } }
                } label: {
                    MethodBadge(method: request.method).scaleEffect(1.2).padding(.vertical, 6)
                }
                TextField("https://api.example.com/endpoint", text: $request.url)
                    .font(FL.mono(12.5))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
            }
            HStack(spacing: 8) {
                Menu {
                    ForEach(store.environments) { env in
                        Button(env.name) { store.activeEnvID = env.id }
                    }
                    Button("Manage…") { showEnv = true }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "cube").font(.system(size: 11))
                        Text(store.activeEnvironment?.name ?? "No env").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(FL.accent)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(Capsule().fill(FL.accent.opacity(0.12)))
                }
                TextField("Request name", text: $request.name)
                    .font(.system(size: 12.5))
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(FL.textSecondary)
            }
        }
        .card(padding: 12)
    }

    // MARK: Tabs

    enum ComposeTab: String, CaseIterable, Identifiable {
        case params = "Params", headers = "Headers", body = "Body", auth = "Auth", pre = "Pre-script"
        var id: String { rawValue }
    }

    @State private var tab: ComposeTab = .params

    private var tabsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ComposeTab.allCases) { t in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { tab = t }
                    } label: {
                        Text(t.rawValue)
                            .font(.system(size: 13, weight: tab == t ? .semibold : .medium))
                            .foregroundStyle(tab == t ? .white : FL.textSecondary)
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .background(Capsule().fill(tab == t ? FL.accent : FL.surface))
                            .overlay(Capsule().strokeBorder(tab == t ? Color.clear : FL.stroke, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .params: paramsTab
        case .headers: headersTab
        case .body: bodyTab
        case .auth: authTab
        case .pre: preScriptTab
        }
    }

    private var queryPairs: Binding<[NameValue]> {
        Binding(
            get: {
                guard let q = request.url.split(separator: "?", maxSplits: 1).dropFirst().first else { return [] }
                return q.split(separator: "&").map { pair in
                    let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                    return NameValue(kv.first?.removingPercentEncoding ?? kv.first ?? "", kv.count > 1 ? (kv[1].removingPercentEncoding ?? kv[1]) : "")
                }
            },
            set: { pairs in
                let base = request.url.split(separator: "?", maxSplits: 1).first.map(String.init) ?? request.url
                let encoded = pairs.filter { !$0.name.isEmpty }.map { "\(encode($0.name))=\(encode($0.value))" }.joined(separator: "&")
                request.url = encoded.isEmpty ? base : base + "?" + encoded
            }
        )
    }

    private func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? s
    }

    private var paramsTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Query parameters", trailing: "\(queryPairs.wrappedValue.count)")
            if queryPairs.wrappedValue.isEmpty {
                Text("Add parameters here or type them straight into the URL.")
                    .font(.system(size: 12.5)).foregroundStyle(FL.textTertiary)
            }
            ForEach(Array(queryPairs.wrappedValue.enumerated()), id: \.offset) { idx, pair in
                HStack(spacing: 6) {
                    TextField("Key", text: Binding(
                        get: { queryPairs.wrappedValue.indices.contains(idx) ? queryPairs.wrappedValue[idx].name : "" },
                        set: { var arr = queryPairs.wrappedValue; if arr.indices.contains(idx) { arr[idx].name = $0 }; queryPairs.wrappedValue = arr }
                    )).font(FL.mono(12, weight: .semibold))
                    TextField("Value", text: Binding(
                        get: { queryPairs.wrappedValue.indices.contains(idx) ? queryPairs.wrappedValue[idx].value : "" },
                        set: { var arr = queryPairs.wrappedValue; if arr.indices.contains(idx) { arr[idx].value = $0 }; queryPairs.wrappedValue = arr }
                    )).font(FL.mono(12))
                    Button {
                        var arr = queryPairs.wrappedValue
                        if arr.indices.contains(idx) { arr.remove(at: idx) }
                        queryPairs.wrappedValue = arr
                    } label: { Image(systemName: "minus.circle.fill").foregroundStyle(FL.danger.opacity(0.8)) }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 9).fill(FL.bgElevated))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(FL.stroke, lineWidth: 1))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button {
                var arr = queryPairs.wrappedValue
                arr.append(NameValue("", ""))
                queryPairs.wrappedValue = arr
            } label: { Label("Add parameter", systemImage: "plus.circle.fill").font(.system(size: 13, weight: .semibold)) }
            .foregroundStyle(FL.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }

    private var headersTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Request headers", trailing: "\(request.headers.count)")
            ForEach(Array(request.headers.enumerated()), id: \.offset) { idx, h in
                HStack(spacing: 6) {
                    TextField("Name", text: Binding(
                        get: { request.headers.indices.contains(idx) ? request.headers[idx].name : "" },
                        set: { request.headers[idx].name = $0 }
                    )).font(FL.mono(12, weight: .semibold)).frame(width: 120)
                    TextField("Value", text: Binding(
                        get: { request.headers.indices.contains(idx) ? request.headers[idx].value : "" },
                        set: { request.headers[idx].value = $0 }
                    )).font(FL.mono(12))
                    Button { request.headers.remove(at: idx) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(FL.danger.opacity(0.8)) }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 9).fill(FL.bgElevated))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(FL.stroke, lineWidth: 1))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Menu {
                ForEach(["Accept: application/json", "Content-Type: application/json", "User-Agent: FlowLens/1.0", "X-Requested-With: XMLHttpRequest", "Accept-Language: en-US,en;q=0.9"], id: \.self) { preset in
                    Button(preset) {
                        let parts = preset.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                        request.headers.append(NameValue(parts.first ?? "", parts.count > 1 ? parts[1] : ""))
                    }
                }
            } label: { Label("Add header", systemImage: "plus.circle.fill").font(.system(size: 13, weight: .semibold)) }
            .foregroundStyle(FL.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }

    private var bodyTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Body", selection: $request.bodyMode) {
                ForEach(RequestBodyMode.allCases) { m in Text(m.title).tag(m) }
            }
            .pickerStyle(.segmented)

            switch request.bodyMode {
            case .none:
                Text("This request has no body.").font(.system(size: 12.5)).foregroundStyle(FL.textTertiary).padding(.vertical, 8)
            case .json, .raw:
                TextEditor(text: $request.body)
                    .font(FL.mono(12))
                    .frame(minHeight: 150)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                if request.bodyMode == .json {
                    Button { request.body = Pretty.json(request.body) } label: { Label("Beautify JSON", systemImage: "sparkles").font(.system(size: 12.5, weight: .semibold)) }.foregroundStyle(FL.accent)
                }
            case .form:
                ForEach(Array(request.formFields.enumerated()), id: \.offset) { idx, field in
                    HStack(spacing: 6) {
                        TextField("Key", text: Binding(
                            get: { request.formFields.indices.contains(idx) ? request.formFields[idx].name : "" },
                            set: { request.formFields[idx].name = $0 }
                        )).font(FL.mono(12, weight: .semibold))
                        TextField("Value", text: Binding(
                            get: { request.formFields.indices.contains(idx) ? request.formFields[idx].value : "" },
                            set: { request.formFields[idx].value = $0 }
                        )).font(FL.mono(12))
                        Button { request.formFields.remove(at: idx) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(FL.danger.opacity(0.8)) }
                    }
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(FL.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(FL.stroke, lineWidth: 1))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Button {
                    request.formFields.append(NameValue("", ""))
                } label: { Label("Add field", systemImage: "plus.circle.fill").font(.system(size: 13, weight: .semibold)) }
                .foregroundStyle(FL.accent)
            case .graphql:
                SectionHeader(title: "Query")
                TextEditor(text: $request.graphqlQuery)
                    .font(FL.mono(12)).frame(minHeight: 100)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .scrollContentBackground(.hidden).padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                SectionHeader(title: "Variables")
                TextEditor(text: $request.graphqlVariables)
                    .font(FL.mono(12)).frame(minHeight: 70)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .scrollContentBackground(.hidden).padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }

    private var authTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Auth", selection: $request.authMode) {
                ForEach(AuthMode.allCases) { m in Text(m.title).tag(m) }
            }
            .pickerStyle(.segmented)
            switch request.authMode {
            case .none:
                Text("No authorization header will be added.").font(.system(size: 12.5)).foregroundStyle(FL.textTertiary).padding(.vertical, 6)
            case .basic:
                TextField("Username", text: $request.authUsername).font(FL.mono(12))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().padding(9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(FL.bgElevated))
                SecureField("Password", text: $request.authSecret).font(FL.mono(12)).padding(9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(FL.bgElevated))
            case .bearer:
                TextField("Token", text: $request.authSecret).font(FL.mono(12))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().padding(9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(FL.bgElevated))
                Text("Sent as Authorization: Bearer <token>").font(.system(size: 11.5)).foregroundStyle(FL.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }

    @State private var preScript = "// Runs before send — return request to continue\nfunction onRequest(request) {\n  request.headers['X-Request-ID'] = 'FlowLens';\n  return request;\n}\n"

    private var preScriptTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Pre-request script", trailing: "optional")
            TextEditor(text: $preScript)
                .font(FL.mono(12)).frame(minHeight: 170)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .scrollContentBackground(.hidden).padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
            Text("Similar API to Script rules: onRequest(request) may change method, url, headers and body.")
                .font(.system(size: 11.5)).foregroundStyle(FL.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }

    // MARK: Send row

    private var sendRow: some View {
        HStack(spacing: 10) {
            Button {
                send()
            } label: {
                HStack(spacing: 6) {
                    if sending { ProgressView().tint(.white) } else { Image(systemName: "paperplane.fill") }
                    Text(sending ? "Sending…" : "Send").font(.system(size: 15, weight: .semibold))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(sending)

            Button {
                let url = store.interpolateVariables(request.url)
                let curl = Pretty.curlCommand(method: request.method, url: url, headers: request.headers, body: effectiveBody(), isText: true)
                UIPasteboard.general.string = curl
                toast = "cURL copied"
            } label: { Image(systemName: "terminal") }
            .buttonStyle(SecondaryButtonStyle())
            .frame(width: 54)

            Button {
                UIPasteboard.general.string = store.interpolateVariables(request.url)
                toast = "URL copied"
            } label: { Image(systemName: "doc.on.doc") }
            .buttonStyle(SecondaryButtonStyle())
            .frame(width: 54)
        }
    }

    // MARK: Sending

    private func effectiveBody() -> Data {
        switch request.bodyMode {
        case .none: return Data()
        case .json, .raw: return Data(store.interpolateVariables(request.body).utf8)
        case .form:
            let encoded = request.formFields.filter { !$0.name.isEmpty }.map { "\(encode(store.interpolateVariables($0.name)))=\(encode(store.interpolateVariables($0.value)))" }.joined(separator: "&")
            return Data(encoded.utf8)
        case .graphql:
            let q = request.graphqlQuery.replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            return Data("{\"query\":\"\(q)\",\"variables\":\(request.graphqlVariables)}".utf8)
        }
    }

    private func send() {
        var req = request
        req.url = store.interpolateVariables(req.url)
        req.headers = req.headers.map { NameValue($0.name, store.interpolateVariables($0.value)) }
        if let env = store.activeEnvironment, env.variables.contains(where: { $0.name.lowercased() == "accesstoken" || $0.name.lowercased() == "token" }) {
            _ = env
        }
        var body = effectiveBody()
        var headers = req.headers

        // Pre-request script
        if !preScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.settings.scriptEnabled {
            let dict: [String: Any] = ["method": req.method, "url": req.url, "headers": Dictionary(uniqueKeysWithValues: headers.map { ($0.name, $0.value) }), "body": String(decoding: body, as: UTF8.self)]
            if let result = try? JSEngine.run(script: preScript, function: "onRequest", arguments: [dict]) as? [String: Any] {
                if let m = result["method"] as? String { req.method = m.uppercased() }
                if let h = result["headers"] as? [String: String] { headers = h.map { NameValue($0.key, $0.value) } }
                if let b = result["body"] as? String { body = Data(b.utf8) }
                if let u = result["url"] as? String { req.url = u }
            } else if let err = JSEngine.validate(script: preScript) {
                toast = "Pre-script: \(err)"
                return
            }
        }

        // Auth
        switch request.authMode {
        case .none: break
        case .basic:
            let creds = "\(request.authUsername):\(request.authSecret)"
            let token = Data(creds.utf8).base64EncodedString()
            headers.setValue("Basic \(token)", for: "Authorization")
        case .bearer:
            if !request.authSecret.isEmpty { headers.setValue("Bearer \(store.interpolateVariables(request.authSecret))", for: "Authorization") }
        }

        // Content-Type defaults
        if !headers.containsHeader("content-type") {
            switch request.bodyMode {
            case .json: headers.append(NameValue("Content-Type", "application/json"))
            case .form: headers.append(NameValue("Content-Type", "application/x-www-form-urlencoded"))
            case .graphql: headers.append(NameValue("Content-Type", "application/json"))
            case .raw, .none: break
            }
        }
        if !headers.containsHeader("accept") { headers.append(NameValue("Accept", "*/*")) }

        sending = true
        let started = Date()
        let finalRequest = req
        let finalHeaders = headers
        let finalBody = body
        DispatchQueue.global(qos: .userInitiated).async {
            var resp = ComposeResponse(date: Date(), status: 0, headers: [], body: Data(), duration: 0, error: nil)
            if let parsed = HTTPCodec.parseURLTarget(finalRequest.url, defaultScheme: "https") {
                let port = parsed.port == 0 ? (parsed.scheme == "https" ? 443 : 80) : parsed.port
                let fetched = HTTPFetcher.fetch(method: finalRequest.method, scheme: parsed.scheme, host: parsed.host, port: port, path: parsed.path, headers: finalHeaders, body: finalBody)
                fetched.upstream?.close()
                resp = ComposeResponse(date: Date(), status: fetched.status, headers: fetched.headers, body: fetched.body, duration: Date().timeIntervalSince(started), error: fetched.error)
            } else {
                resp = ComposeResponse(date: Date(), status: 0, headers: [], body: Data(), duration: 0, error: "Invalid URL — try https://host/path")
            }
            var flow = Flow()
            flow.startedAt = started
            flow.duration = resp.duration
            flow.method = finalRequest.method
            if let parsed = HTTPCodec.parseURLTarget(finalRequest.url, defaultScheme: "https") {
                flow.scheme = parsed.scheme
                flow.host = parsed.host
                flow.port = parsed.port == 0 ? (parsed.scheme == "https" ? 443 : 80) : parsed.port
                flow.path = parsed.path
            }
            flow.requestHeaders = finalHeaders
            flow.requestBody = finalBody
            flow.status = resp.status
            flow.responseHeaders = resp.headers
            flow.responseBody = resp.body
            flow.error = resp.error
            flow.source = .composer
            AppStore.shared.record(flow)

            DispatchQueue.main.async {
                self.sending = false
                self.response = resp
            }
        }
    }

    private func responseCard(_ resp: ComposeResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Response")
            HStack(spacing: 8) {
                if let err = resp.error, resp.status == 0 || resp.status == 502 {
                    Pill(text: "Error", color: FL.danger, icon: "exclamationmark.triangle.fill")
                    Text(err).font(.system(size: 12.5)).foregroundStyle(FL.danger).lineLimit(2)
                } else {
                    StatusBadge(resp.status)
                    Text(HTTPStatus.reason(resp.status)).font(.system(size: 13, weight: .semibold)).foregroundStyle(FL.text)
                }
                Spacer()
                Text(String(format: "%.0f ms", resp.duration * 1000)).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(FL.textSecondary)
                Text(ByteCountFormatter.string(fromByteCount: Int64(resp.body.count), countStyle: .binary)).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(FL.textSecondary)
            }
            if !resp.headers.isEmpty {
                DisclosureGroup("Headers (\(resp.headers.count))") {
                    KVList(items: resp.headers)
                }
                .font(.system(size: 13, weight: .semibold))
                .tint(FL.accent)
            }
            BodyPanel(data: resp.body, mime: resp.headers.firstValue("content-type") ?? "", toast: $toast)
        }
        .card(padding: 12)
    }
}

struct ComposeResponse {
    let date: Date
    let status: Int
    let headers: [NameValue]
    let body: Data
    let duration: TimeInterval
    let error: String?
}

// MARK: - Saved requests

struct SavedRequestsSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Binding var request: ComposedRequest
    @State private var toast: String? = nil

    var body: some View {
        NavigationStack {
            List {
                if store.savedRequests.isEmpty {
                    Text("Nothing saved yet. Tap the save button on a request to keep it here.").foregroundStyle(FL.textSecondary)
                }
                ForEach(store.savedRequests) { saved in
                    Button {
                        request = saved
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            MethodBadge(method: saved.method)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(saved.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(FL.text)
                                Text(saved.url).font(FL.mono(11.5)).foregroundStyle(FL.textSecondary).lineLimit(1)
                            }
                            Spacer()
                        }
                    }
                }
                .onDelete { indexSet in
                    store.savedRequests.remove(atOffsets: indexSet)
                }
            }
            .navigationTitle("Saved Requests")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }
}

// MARK: - Environments

struct EnvironmentsSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach($store.environments) { $env in
                    Section {
                        TextField("Name", text: $env.name).font(.system(size: 14, weight: .semibold))
                        ForEach(Array(env.variables.enumerated()), id: \.offset) { idx, v in
                            HStack(spacing: 6) {
                                TextField("Variable", text: Binding(
                                    get: { env.variables.indices.contains(idx) ? env.variables[idx].name : "" },
                                    set: { env.variables[idx].name = $0 }
                                )).font(FL.mono(12, weight: .semibold))
                                TextField("Value", text: Binding(
                                    get: { env.variables.indices.contains(idx) ? env.variables[idx].value : "" },
                                    set: { env.variables[idx].value = $0 }
                                )).font(FL.mono(12))
                                Button { env.variables.remove(at: idx) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(FL.danger) }
                            }
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        Button {
                            env.variables.append(NameValue("", ""))
                        } label: { Label("Add variable", systemImage: "plus.circle.fill") }
                    } header: {
                        HStack {
                            Text(env.name)
                            Spacer()
                            if store.activeEnvironment?.id == env.id {
                                Text("Active").font(.system(size: 11, weight: .bold)).foregroundStyle(FL.accent)
                            } else {
                                Button("Activate") { store.activeEnvID = env.id }
                                    .font(.system(size: 12, weight: .semibold))
                            }
                        }
                    }
                }
                Section {
                    HStack {
                        TextField("New environment", text: $newName)
                        Button {
                            let n = newName.trimmingCharacters(in: .whitespaces)
                            guard !n.isEmpty else { return }
                            let env = APIEnvironment(name: n, variables: [NameValue("baseURL", "https://")])
                            store.environments.append(env)
                            store.activeEnvID = env.id
                            newName = ""
                        } label: { Image(systemName: "plus.circle.fill").foregroundStyle(FL.accent) }
                    }
                }
            }
            .navigationTitle("Environments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }
}

// MARK: - Collections

struct CollectionsSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach($store.collections) { $col in
                    Section {
                        let items = store.savedRequests.filter { $0.collectionId == col.id }
                        if items.isEmpty {
                            Text("No requests in this collection").font(.system(size: 12.5)).foregroundStyle(FL.textTertiary)
                        } else {
                            ForEach(items) { item in
                                HStack(spacing: 8) {
                                    MethodBadge(method: item.method)
                                    Text(item.name).font(.system(size: 13.5)).foregroundStyle(FL.text).lineLimit(1)
                                }
                            }
                        }
                        TextField("Rename collection", text: $col.name)
                    } header: {
                        Text(col.symbol == "folder" ? "Folder" : "Collection").font(.system(size: 11, weight: .bold))
                    }
                }
                Section {
                    HStack {
                        TextField("New collection", text: $newName)
                        Button {
                            let n = newName.trimmingCharacters(in: .whitespaces)
                            guard !n.isEmpty else { return }
                            store.collections.append(APICollection(name: n))
                            newName = ""
                        } label: { Image(systemName: "plus.circle.fill").foregroundStyle(FL.accent) }
                    }
                }
            }
            .navigationTitle("Collections")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }
}

// MARK: - cURL import

struct CurlImportSheet: View {
    var onImport: (ComposedRequest) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = "curl -X POST https://httpbin.org/post -H 'Content-Type: application/json' -d '{\"hello\":\"world\"}'"

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Paste a cURL command. FlowLens understands -X, -H, -d/--data*, -F, -u and -A flags.")
                    .font(.system(size: 12.5)).foregroundStyle(FL.textSecondary)
                TextEditor(text: $text)
                    .font(FL.mono(12))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .scrollContentBackground(.hidden).padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                Spacer()
            }
            .padding(16)
            .background(FL.bg)
            .navigationTitle("Import from cURL")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Import") {
                        if let parsed = Pretty.parseCurl(text) {
                            onImport(parsed)
                            dismiss()
                        }
                    }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
