import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct RulesView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ZStack {
            FL.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 12) {
                    NavigationLink { RewriteRulesView() } label: { ruleCard(icon: "arrow.triangle.branch", color: FL.accent, title: "Rewrite Rules", subtitle: "Modify headers, bodies, redirects and status codes on the fly", count: store.rewriteRules.filter { $0.enabled }.count) }
                    NavigationLink { MapLocalView() } label: { ruleCard(icon: "doc.badge.ellipsis", color: FL.violet, title: "Map Local", subtitle: "Serve mock responses from inline content or local files", count: store.mapLocalRules.filter { $0.enabled }.count) }
                    NavigationLink { BlockListView() } label: { ruleCard(icon: "nosign", color: FL.danger, title: "Block List", subtitle: "Reject matching requests before they ever leave the device", count: store.blockRules.filter { $0.enabled }.count) }
                    NavigationLink { BreakpointsView() } label: { ruleCard(icon: "pause.circle", color: FL.warning, title: "Breakpoints", subtitle: "Pause and edit requests or responses mid-flight", count: store.breakpointRules.filter { $0.enabled }.count) }
                    NavigationLink { ScriptsView() } label: { ruleCard(icon: "curlybraces", color: FL.teal, title: "Scripts", subtitle: "JavaScript hooks to transform requests and responses", count: store.scriptRules.filter { $0.enabled }.count) }
                    NavigationLink { SSLProxyingView() } label: { ruleCard(icon: "lock.shield", color: FL.info, title: "SSL Proxying", subtitle: "Choose which HTTPS domains FlowLens decrypts", count: store.sslConfig.decryptAll ? -1 : store.sslConfig.include.count) }
                    NavigationLink { NetworkConditionsView() } label: { ruleCard(icon: "speedometer", color: FL.cyan, title: "Network Conditions", subtitle: "Latency, throttling and cache control simulation", count: store.settings.latencyMs > 0 || store.settings.throttleKBps > 0 ? 1 : 0) }
                }
                .buttonStyle(.plain)
                .padding(14)
            }
        }
        .navigationTitle("Rule Center")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func ruleCard(icon: String, color: Color, title: String, subtitle: String, count: Int) -> some View {
        HStack(spacing: 12) {
            IconTile(icon: icon, color: color, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(FL.textSecondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Text(count < 0 ? "All" : "\(count)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(count == 0 ? FL.textTertiary : color)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(color.opacity(count == 0 ? 0.08 : 0.15)))
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(FL.textTertiary)
        }
        .card(padding: 13, radius: 16)
    }
}

// MARK: - Rewrite rules

struct RewriteRulesView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        List {
            if store.rewriteRules.isEmpty {
                Text("No rewrite rules yet. Tap + to add one.").foregroundStyle(FL.textSecondary)
            }
            ForEach($store.rewriteRules) { $rule in
                NavigationLink { RewriteRuleEditor(rule: $rule) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: rule.action.symbol).foregroundStyle(FL.accent).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(FL.text)
                            Text("\(rule.phase.title) · \(rule.action.title) · \(rule.urlPattern.isEmpty ? "*" : rule.urlPattern)")
                                .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(FL.textSecondary).lineLimit(1)
                        }
                        Spacer()
                        Toggle("", isOn: $rule.enabled).labelsHidden().tint(FL.accent)
                    }
                }
            }
            .onDelete { store.rewriteRules.remove(atOffsets: $0) }
        }
        .navigationTitle("Rewrite Rules")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                store.rewriteRules.append(RewriteRule())
            } label: { Image(systemName: "plus") }
        }
    }
}

struct RewriteRuleEditor: View {
    @Binding var rule: RewriteRule

    var body: some View {
        Form {
            Section("Rule") {
                Toggle("Enabled", isOn: $rule.enabled)
                TextField("Name", text: $rule.name)
                TextField("URL pattern (substring or * wildcard)", text: $rule.urlPattern)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("Treat pattern as regex", isOn: $rule.patternIsRegex)
            }
            Section("Action") {
                Picker("Phase", selection: $rule.phase) {
                    ForEach(RulePhase.allCases) { p in Text(p.title).tag(p) }
                }
                Picker("Action", selection: $rule.action) {
                    ForEach(RewriteAction.allCases) { a in Text(a.title).tag(a) }
                }
            }
            Section(actionHelp) {
                switch rule.action {
                case .setHeader:
                    TextField("Header name", text: $rule.headerName).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Header value (supports {{url}}, {{method}})", text: $rule.headerValue).textInputAutocapitalization(.never).autocorrectionDisabled()
                case .removeHeader:
                    TextField("Header name", text: $rule.headerName).textInputAutocapitalization(.never).autocorrectionDisabled()
                case .replaceBody:
                    TextField("Find", text: $rule.search).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Replace with", text: $rule.replacement).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Toggle("Find is a regex", isOn: $rule.searchIsRegex)
                case .redirect:
                    TextField("Redirect to (Location)", text: $rule.replacement).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Stepper("Status: \(rule.statusCode)", value: $rule.statusCode, in: 300...308)
                case .setStatus:
                    Stepper("Status code: \(rule.statusCode)", value: $rule.statusCode, in: 100...599, step: 1)
                    TextField("Status code", value: $rule.statusCode, format: .number)
                }
            }
        }
        .navigationTitle(rule.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var actionHelp: String {
        switch rule.action {
        case .setHeader: return "Adds or overwrites a header on matching messages."
        case .removeHeader: return "Strips the named header from matching messages."
        case .replaceBody: return "Search and replace inside the text body."
        case .redirect: return "Responds immediately with a redirect to the given URL."
        case .setStatus: return "Overrides the response status code."
        }
    }
}

// MARK: - Map Local

struct MapLocalView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        List {
            if store.mapLocalRules.isEmpty {
                Text("No mocks yet. Tap + to serve a local response in place of a remote one.").foregroundStyle(FL.textSecondary)
            }
            ForEach($store.mapLocalRules) { $rule in
                NavigationLink { MapLocalEditor(rule: $rule) } label: {
                    HStack(spacing: 10) {
                        IconTile(icon: "doc.badge.ellipsis", color: FL.violet, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(FL.text)
                            Text("\(rule.statusCode) · \(rule.contentType) · \(rule.urlPattern)")
                                .font(.system(size: 11.5)).foregroundStyle(FL.textSecondary).lineLimit(1)
                        }
                        Spacer()
                        Toggle("", isOn: $rule.enabled).labelsHidden().tint(FL.accent)
                    }
                }
            }
            .onDelete { store.mapLocalRules.remove(atOffsets: $0) }
        }
        .navigationTitle("Map Local")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { store.mapLocalRules.append(MapLocalRule()) } label: { Image(systemName: "plus") }
        }
    }
}

struct MapLocalEditor: View {
    @Binding var rule: MapLocalRule
    @State private var importing = false
    @State private var bodyText: String = ""
    @State private var toast: String? = nil

    var body: some View {
        Form {
            Section("Match") {
                Toggle("Enabled", isOn: $rule.enabled)
                TextField("Name", text: $rule.name)
                TextField("URL pattern (substring / wildcard / regex)", text: $rule.urlPattern)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("Regex", isOn: $rule.patternIsRegex)
            }
            Section("Response") {
                Stepper("Status: \(rule.statusCode)", value: $rule.statusCode, in: 100...599, step: 1)
                TextField("Content-Type", text: $rule.contentType)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Extra headers (Name: Value per line)", text: Binding(
                    get: { HeaderTextCodec.toString(rule.headers) },
                    set: { rule.headers = HeaderTextCodec.parse($0) }
                ), axis: .vertical)
                .font(.system(.footnote, design: .monospaced))
            }
            Section {
                TextEditor(text: $bodyText)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 150)
                Button {
                    importing = true
                } label: { Label("Import body from file", systemImage: "folder") }
                Button {
                    if let b = bodyText.data(using: .utf8) { rule.body = b; toast = "Saved \(b.count) bytes" }
                } label: { Label("Save body", systemImage: "checkmark.circle") }
            } header: {
                Text("Body")
            } footer: {
                Text("\(rule.body.count) bytes stored")
            }
        }
        .navigationTitle(rule.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { bodyText = String(decoding: rule.body, as: UTF8.self) }
        .onChange(of: bodyText) { newValue in
            rule.body = Data(newValue.utf8)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item, .plainText, .json, .image, .text]) { result in
            if case .success(let url) = result {
                let access = url.startAccessingSecurityScopedResource()
                if let data = try? Data(contentsOf: url) {
                    rule.body = data
                    bodyText = String(decoding: data, as: UTF8.self)
                    toast = "Loaded \(data.count) bytes"
                }
                if access { url.stopAccessingSecurityScopedResource() }
            }
        }
        .toast($toast)
    }
}

// MARK: - Block list

struct BlockListView: View {
    @EnvironmentObject var store: AppStore
    @State private var newPattern = ""
    @State private var newRegex = false

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("host or pattern (e.g. ads.example.com)", text: $newPattern)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button {
                        let p = newPattern.trimmingCharacters(in: .whitespaces)
                        guard !p.isEmpty else { return }
                        store.blockRules.append(BlockRule(name: p, pattern: p, patternIsRegex: newRegex))
                        newPattern = ""
                    } label: { Image(systemName: "plus.circle.fill").foregroundStyle(FL.accent) }
                }
                Toggle("Use regex", isOn: $newRegex)
            } header: { Text("Quick add") }

            ForEach($store.blockRules) { $rule in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(rule.pattern).font(.system(.footnote, design: .monospaced, weight: .semibold)).foregroundStyle(FL.text)
                        Spacer()
                        Toggle("", isOn: $rule.enabled).labelsHidden().tint(FL.accent)
                    }
                    HStack(spacing: 10) {
                        TextField("Name", text: $rule.name).font(.system(size: 12.5))
                        Stepper("Status \(rule.statusCode)", value: $rule.statusCode, in: 200...599, step: 1).font(.system(size: 12.5))
                        Toggle("Regex", isOn: $rule.patternIsRegex).labelsHidden()
                    }
                }
                .padding(.vertical, 2)
            }
            .onDelete { store.blockRules.remove(atOffsets: $0) }
        }
        .navigationTitle("Block List")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Breakpoints

struct BreakpointsView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        List {
            Section {
                ForEach($store.breakpointRules) { $rule in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(rule.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(FL.text)
                            Spacer()
                            Toggle("", isOn: $rule.enabled).labelsHidden().tint(FL.accent)
                        }
                        TextField("URL pattern (substring / wildcard / regex)", text: $rule.urlPattern)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        HStack {
                            Picker("Phase", selection: $rule.phase) {
                                ForEach(RulePhase.allCases) { p in Text(p.title).tag(p) }
                            }.pickerStyle(.segmented)
                            Toggle("Regex", isOn: $rule.patternIsRegex).labelsHidden()
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onDelete { store.breakpointRules.remove(atOffsets: $0) }
            } footer: {
                Text("Requests matching an enabled breakpoint pause until you edit and continue — or drop — them in the Intercept sheet.")
            }
        }
        .navigationTitle("Breakpoints")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                store.breakpointRules.append(BreakpointRule(urlPattern: ""))
            } label: { Image(systemName: "plus") }
        }
    }
}

// MARK: - Scripts

struct ScriptsView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        List {
            if store.scriptRules.isEmpty {
                Text("No scripts yet. Add a JavaScript hook to transform traffic.").foregroundStyle(FL.textSecondary)
            }
            ForEach($store.scriptRules) { $rule in
                NavigationLink { ScriptEditorView(rule: $rule) } label: {
                    HStack(spacing: 10) {
                        IconTile(icon: "curlybraces", color: FL.teal, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(FL.text)
                            Text(rule.urlPattern.isEmpty ? "All URLs · \(rule.phase.title)" : "\(rule.urlPattern) · \(rule.phase.title)")
                                .font(.system(size: 11.5)).foregroundStyle(FL.textSecondary).lineLimit(1)
                        }
                        Spacer()
                        Toggle("", isOn: $rule.enabled).labelsHidden().tint(FL.accent)
                    }
                }
            }
            .onDelete { store.scriptRules.remove(atOffsets: $0) }
        }
        .navigationTitle("Scripts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                store.scriptRules.append(ScriptRule())
            } label: { Image(systemName: "plus") }
        }
    }
}

struct ScriptEditorView: View {
    @Binding var rule: ScriptRule
    @State private var validation: String? = nil
    @State private var toast: String? = nil

    var body: some View {
        Form {
            Section("Rule") {
                Toggle("Enabled", isOn: $rule.enabled)
                TextField("Name", text: $rule.name)
                TextField("URL pattern (blank = all URLs)", text: $rule.urlPattern)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("Regex", isOn: $rule.patternIsRegex)
                Picker("Runs on", selection: $rule.phase) {
                    ForEach(RulePhase.allCases) { p in Text(p.title).tag(p) }
                }
            }
            Section("Script") {
                TextEditor(text: $rule.script)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 260)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Menu {
                    ForEach(Array(Snippets.all.enumerated()), id: \.offset) { _, snippet in
                        Button(snippet.name) { rule.script = snippet.code }
                    }
                } label: { Label("Insert snippet", systemImage: "text.badge.plus") }
                Button {
                    if let err = JSEngine.validate(script: rule.script) { validation = err; toast = "Syntax error" }
                    else { validation = nil; toast = "Script looks valid" }
                } label: { Label("Validate script", systemImage: "checkmark.seal") }
                if let v = validation {
                    Text(v).font(.system(.footnote, design: .monospaced)).foregroundStyle(FL.danger)
                }
            }
            Section {
                Text("onRequest(request): mutate method, url, headers (object), body (string) and return request — return null to drop the request.")
                Text("onResponse(request, response): mutate status, headers, body and return response.")
                Text("Helpers: atob(), btoa(), JSON, String methods. Timeout 2 seconds.")
            } header: { Text("API") }
        }
        .navigationTitle(rule.name)
        .navigationBarTitleDisplayMode(.inline)
        .toast($toast)
    }
}

// MARK: - SSL proxying

struct SSLProxyingView: View {
    @EnvironmentObject var store: AppStore
    @State private var includeText = ""
    @State private var excludeText = ""

    var body: some View {
        Form {
            Section {
                Toggle("Decrypt all HTTPS hosts", isOn: $store.sslConfig.decryptAll)
                if !store.sslConfig.decryptAll {
                    Text("Only hosts listed in include are decrypted. Everything else is tunneled untouched.")
                        .font(.footnote).foregroundStyle(FL.textSecondary)
                }
            } header: { Text("Mode") }
            Section {
                TextEditor(text: $includeText)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 90)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text("Include hosts") } footer: {
                Text("One per line. Wildcards like *.example.com supported. Leave empty when decrypt-all is on.")
            }
            Section {
                TextEditor(text: $excludeText)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 90)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text("Exclude hosts") } footer: {
                Text("Hosts that should never be decrypted (banking, certificate-pinned apps, etc.).")
            }
        }
        .navigationTitle("SSL Proxying")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            includeText = store.sslConfig.include.joined(separator: "\n")
            excludeText = store.sslConfig.exclude.joined(separator: "\n")
        }
        .onChange(of: includeText) { v in
            store.sslConfig.include = v.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        .onChange(of: excludeText) { v in
            store.sslConfig.exclude = v.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }
}

// MARK: - Network conditions

struct NetworkConditionsView: View {
    @EnvironmentObject var store: AppStore
    @State private var latency: Double = 0
    @State private var throttle: Double = 0

    var body: some View {
        Form {
            Section("Simulated latency") {
                Slider(value: $latency, in: 0...3000, step: 50)
                Text("\(Int(latency)) ms added before each upstream request")
                    .font(.footnote).foregroundStyle(FL.textSecondary)
            }
            Section("Bandwidth throttling") {
                Slider(value: $throttle, in: 0...1024, step: 16)
                Text(throttle == 0 ? "Unlimited" : "\(Int(throttle)) KB/s (responses over 8 s are capped at 8 s)")
                    .font(.footnote).foregroundStyle(FL.textSecondary)
            }
            Section("Presets") {
                HStack(spacing: 8) {
                    Button("Off") { latency = 0; throttle = 0; store.settings.latencyMs = 0; store.settings.throttleKBps = 0 }
                    Button("4G") { latency = 120; throttle = 0; apply() }
                    Button("3G") { latency = 500; throttle = 96; apply() }
                    Button("2G") { latency = 1500; throttle = 24; apply() }
                }
                .buttonStyle(.bordered).controlSize(.small)
            }
            Section("Caching") {
                Toggle("Disable caching (No Caching)", isOn: $store.settings.noCaching)
                Text("Strips validators from requests and cache headers from responses so you always see fresh traffic.")
                    .font(.footnote).foregroundStyle(FL.textSecondary)
            }
        }
        .navigationTitle("Network Conditions")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            latency = Double(store.settings.latencyMs)
            throttle = Double(store.settings.throttleKBps)
        }
        .onChange(of: latency) { _ in apply() }
        .onChange(of: throttle) { _ in apply() }
    }

    private func apply() {
        store.settings.latencyMs = Int(latency)
        store.settings.throttleKBps = Int(throttle)
    }
}
