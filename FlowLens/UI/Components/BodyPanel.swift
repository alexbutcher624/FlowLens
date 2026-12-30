import SwiftUI
import UIKit
import QuickLook
import CoreFoundation

// MARK: - Body panel (pretty / raw / JSON tree / hex)

struct BodyPanel: View {
    let data: Data
    let mime: String
    @Binding var toast: String?

    enum Mode: String, CaseIterable, Identifiable {
        case pretty = "Pretty", raw = "Raw", tree = "Tree", hex = "Hex"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .pretty
    @State private var previewURL: URL? = nil

    private var kind: BodyKind { Pretty.kind(mime: mime, body: data) }
    private var textBody: String { String(decoding: data, as: UTF8.self) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if !mime.isEmpty { Pill(text: shortMime, color: FL.violet) }
                Text(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .binary))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(FL.textSecondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = textBody
                    toast = "Body copied"
                } label: { Image(systemName: "doc.on.doc").font(.system(size: 13, weight: .semibold)) }
                .foregroundStyle(FL.accent)
            }

            if data.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc").font(.system(size: 26)).foregroundStyle(FL.textTertiary)
                    Text("Empty body").font(.system(size: 13.5, weight: .medium)).foregroundStyle(FL.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .background(RoundedRectangle(cornerRadius: 12).fill(FL.bgElevated))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FL.stroke, lineWidth: 1))
            } else {
                Picker("View as", selection: $mode) {
                    ForEach(Mode.allCases) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented)

                switch mode {
                case .pretty: prettyView
                case .raw: CodeView(text: textBody, kind: .text, fontSize: 11.5).frame(minHeight: 220)
                case .tree: treeView
                case .hex: CodeView(text: Pretty.hexDump(data), kind: .text, fontSize: 11.5).frame(minHeight: 220)
                }
            }
        }
        .card(padding: 12, radius: 16)
        .onChange(of: data) { _ in
            if kind == .json && mode == .raw { mode = .pretty }
        }
        .quickLookPreview($previewURL)
    }

    private var shortMime: String {
        let base = mime.split(separator: ";").first.map(String.init) ?? mime
        return base.replacingOccurrences(of: "application/", with: "").replacingOccurrences(of: "text/", with: "")
    }

    @ViewBuilder
    private var prettyView: some View {
        switch kind {
        case .image:
            if let img = UIImage(data: data) {
                VStack(spacing: 8) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text("\(Int(img.size.width)) × \(Int(img.size.height)) px")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(FL.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(FL.bgElevated))
            } else {
                CodeView(text: Pretty.hexDump(data), kind: .text, fontSize: 11.5).frame(minHeight: 220)
            }
        case .binary:
            CodeView(text: Pretty.hexDump(data), kind: .text, fontSize: 11.5).frame(minHeight: 220)
        case .json:
            CodeView(text: Pretty.json(textBody), kind: .json).frame(minHeight: 220)
        case .xml, .html:
            CodeView(text: Pretty.xml(textBody), kind: kind).frame(minHeight: 220)
        case .form:
            CodeView(text: Pretty.formData(textBody), kind: .text).frame(minHeight: 160)
        case .graphql, .text:
            CodeView(text: textBody, kind: kind == .graphql ? .graphql : .text).frame(minHeight: 220)
        }
    }

    @ViewBuilder
    private var treeView: some View {
        if kind == .json, let root = JSONValue.parse(data) {
            JSONTreeView(root: root)
                .frame(minHeight: 240)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "tree").font(.system(size: 24)).foregroundStyle(FL.textTertiary)
                Text("Tree view is available for JSON bodies").font(.system(size: 13)).foregroundStyle(FL.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 26)
            .background(RoundedRectangle(cornerRadius: 12).fill(FL.bgElevated))
        }
    }
}

// MARK: - JSON tree

indirect enum JSONValue {
    case object([(key: String, value: JSONValue)])
    case array([JSONValue])
    case string(String)
    case number(String)
    case bool(Bool)
    case null

    static func parse(_ data: Data) -> JSONValue? {
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return build(obj)
    }

    static func build(_ obj: Any) -> JSONValue {
        if let dict = obj as? [String: Any] {
            return .object(dict.keys.sorted().map { ($0, build(dict[$0] as Any)) })
        }
        if let arr = obj as? [Any] { return .array(arr.map { build($0) }) }
        if let str = obj as? String { return .string(str) }
        if let num = obj as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() { return .bool(num.boolValue) }
            return .number(num.stringValue)
        }
        if obj is NSNull { return .null }
        return .string("\(obj)")
    }
}

struct JSONTreeView: View {
    let root: JSONValue
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                JSONNodeView(label: nil, value: root, depth: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(FL.bgElevated))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FL.stroke, lineWidth: 1))
    }
}

struct JSONNodeView: View {
    let label: String?
    let value: JSONValue
    let depth: Int
    @State private var expanded: Bool

    init(label: String?, value: JSONValue, depth: Int) {
        self.label = label
        self.value = value
        self.depth = depth
        _expanded = State(initialValue: depth < 2)
    }

    var body: some View {
        switch value {
        case .object(let pairs):
            VStack(alignment: .leading, spacing: 2) {
                branchHeader(count: pairs.count, open: "{", close: "}")
                if expanded {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                        JSONNodeView(label: pair.key, value: pair.value, depth: depth + 1)
                            .padding(.leading, 14)
                    }
                }
            }
        case .array(let items):
            VStack(alignment: .leading, spacing: 2) {
                branchHeader(count: items.count, open: "[", close: "]")
                if expanded {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        JSONNodeView(label: "\(idx)", value: item, depth: depth + 1)
                            .padding(.leading, 14)
                    }
                }
            }
        case .string(let s):
            leaf(valueText: "\"\(s)\"", color: FL.syntaxString)
        case .number(let n):
            leaf(valueText: n, color: FL.syntaxNumber)
        case .bool(let b):
            leaf(valueText: b ? "true" : "false", color: FL.syntaxBool)
        case .null:
            leaf(valueText: "null", color: FL.textTertiary)
        }
    }

    private func branchHeader(count: Int, open: String, close: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { expanded.toggle() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(FL.textTertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                if let l = label {
                    Text(l).font(FL.mono(12, weight: .semibold)).foregroundStyle(FL.syntaxKey)
                    Text(":").font(FL.mono(12)).foregroundStyle(FL.textTertiary)
                }
                Text("\(open)\(count)\(close)").font(FL.mono(11.5)).foregroundStyle(FL.textTertiary)
                Spacer()
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func leaf(valueText: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 5) {
            if let l = label {
                Text(l).font(FL.mono(12, weight: .semibold)).foregroundStyle(FL.syntaxKey)
                Text(":").font(FL.mono(12)).foregroundStyle(FL.textTertiary)
            }
            Text(valueText).font(FL.mono(12)).foregroundStyle(color).textSelection(.enabled)
            Spacer()
        }
        .padding(.vertical, 2)
    }
}
