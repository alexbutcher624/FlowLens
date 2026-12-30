import SwiftUI
import UIKit

enum DiffOp {
    case same(String)
    case added(String)
    case removed(String)
}

struct ComparerView: View {
    @EnvironmentObject var store: AppStore
    @State private var left: String = ""
    @State private var right: String = ""
    @State private var leftLabel: String = "A"
    @State private var rightLabel: String = "B"
    @State private var showPickerForLeft = false
    @State private var showPickerForRight = false
    @State private var showDiff = false
    @State private var toast: String? = nil

    private var diff: [DiffOp] {
        DiffEngine.lineDiff(left, right)
    }

    var body: some View {
        ZStack {
            FL.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        inputCard(title: "Original", label: leftLabel, text: $left, pick: { showPickerForLeft = true })
                        inputCard(title: "Modified", label: rightLabel, text: $right, pick: { showPickerForRight = true })
                    }
                    HStack(spacing: 10) {
                        Button {
                            withAnimation { showDiff = true }
                        } label: { Label("Compare", systemImage: "arrow.left.arrow.right") }
                        .buttonStyle(PrimaryButtonStyle())
                        Button {
                            left = ""; right = ""; showDiff = false
                        } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(SecondaryButtonStyle()).frame(width: 100)
                    }

                    if showDiff {
                        let ops = diff
                        let added = ops.filter { if case .added = $0 { return true }; return false }.count
                        let removed = ops.filter { if case .removed = $0 { return true }; return false }.count
                        HStack(spacing: 8) {
                            Pill(text: "+\(added) added", color: FL.success)
                            Pill(text: "−\(removed) removed", color: FL.danger)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(ops.enumerated()), id: \.offset) { idx, op in
                                diffRow(op, idx: idx)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FL.stroke, lineWidth: 1))
                    }
                }
                .padding(14)
            }
        }
        .navigationTitle("Comparer")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPickerForLeft) {
            FlowPickerSheet(title: "Pick original flow") { flow in
                left = ComparerView.serialized(flow, response: true)
                leftLabel = "\(flow.method) \(flow.shortHost)\(flow.path)"
                showDiff = false
            }
        }
        .sheet(isPresented: $showPickerForRight) {
            FlowPickerSheet(title: "Pick modified flow") { flow in
                right = ComparerView.serialized(flow, response: true)
                rightLabel = "\(flow.method) \(flow.shortHost)\(flow.path)"
                showDiff = false
            }
        }
        .toast($toast)
    }

    private func inputCard(title: String, label: String, text: Binding<String>, pick: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.uppercased()).font(.system(size: 10.5, weight: .bold)).tracking(0.6).foregroundStyle(FL.textTertiary)
                Spacer()
                Button(action: pick) { Image(systemName: "list.bullet.rectangle").font(.system(size: 12)) }.foregroundStyle(FL.accent)
            }
            Text(label).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(FL.textSecondary).lineLimit(1)
            TextEditor(text: text)
                .font(FL.mono(11))
                .frame(minHeight: 170)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(FL.bgElevated))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(FL.stroke, lineWidth: 1))
        }
        .card(padding: 10)
    }

    @ViewBuilder
    private func diffRow(_ op: DiffOp, idx: Int) -> some View {
        switch op {
        case .same(let line):
            HStack(spacing: 8) {
                Text(" ").frame(width: 16)
                Text(line).font(FL.mono(11.5)).foregroundStyle(FL.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3).padding(.horizontal, 8)
            .background(FL.surface)
        case .added(let line):
            HStack(spacing: 8) {
                Text("+").font(FL.mono(11.5, weight: .bold)).foregroundStyle(FL.success).frame(width: 16)
                Text(line).font(FL.mono(11.5)).foregroundStyle(FL.text)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3).padding(.horizontal, 8)
            .background(FL.success.opacity(0.12))
        case .removed(let line):
            HStack(spacing: 8) {
                Text("−").font(FL.mono(11.5, weight: .bold)).foregroundStyle(FL.danger).frame(width: 16)
                Text(line).font(FL.mono(11.5)).foregroundStyle(FL.text)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3).padding(.horizontal, 8)
            .background(FL.danger.opacity(0.12))
        }
    }

    static func serialized(_ flow: Flow, response: Bool) -> String {
        if response {
            var t = "HTTP/1.1 \(flow.status ?? 0) \(flow.statusText)\n"
            for h in flow.responseHeaders { t += "\(h.name): \(h.value)\n" }
            t += "\n"
            if flow.responseIsText { t += String(decoding: flow.responseBody, as: UTF8.self) }
            return t
        } else {
            var t = "\(flow.method) \(flow.path) HTTP/1.1\n"
            for h in flow.requestHeaders { t += "\(h.name): \(h.value)\n" }
            t += "\n"
            if flow.requestIsText { t += String(decoding: flow.requestBody, as: UTF8.self) }
            return t
        }
    }
}

enum DiffEngine {
    static func lineDiff(_ a: String, _ b: String) -> [DiffOp] {
        let left = a.components(separatedBy: "\n")
        let right = b.components(separatedBy: "\n")
        // Cap for performance
        let l = Array(left.prefix(500))
        let r = Array(right.prefix(500))
        let n = l.count, m = r.count
        var dp = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    if l[i] == r[j] { dp[i][j] = dp[i + 1][j + 1] + 1 }
                    else { dp[i][j] = max(dp[i + 1][j], dp[i][j + 1]) }
                }
            }
        }
        var ops: [DiffOp] = []
        var i = 0, j = 0
        while i < n && j < m {
            if l[i] == r[j] {
                ops.append(.same(l[i])); i += 1; j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                ops.append(.removed(l[i])); i += 1
            } else {
                ops.append(.added(r[j])); j += 1
            }
        }
        while i < n { ops.append(.removed(l[i])); i += 1 }
        while j < m { ops.append(.added(r[j])); j += 1 }
        return ops
    }
}

struct FlowPickerSheet: View {
    let title: String
    var onPick: (Flow) -> Void
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [Flow] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? store.flows : store.flows.filter { $0.urlString.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List(filtered.prefix(120)) { flow in
                Button {
                    onPick(flow)
                    dismiss()
                } label: {
                    HStack(spacing: 8) {
                        MethodBadge(method: flow.method)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(flow.path).font(.system(size: 13, weight: .semibold)).foregroundStyle(FL.text).lineLimit(1)
                            Text(flow.shortHost).font(.system(size: 11.5)).foregroundStyle(FL.textSecondary).lineLimit(1)
                        }
                        Spacer()
                        StatusBadge(flow.status)
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "Search flows")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }
        }
    }
}
