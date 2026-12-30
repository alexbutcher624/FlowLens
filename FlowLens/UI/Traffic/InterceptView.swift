import SwiftUI
import UIKit

struct InterceptView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        if let pending = store.pendingBreakpoint {
            BreakpointEditor(pending: pending)
                .id(pending.id)
                .environmentObject(store)
        }
    }
}

struct BreakpointEditor: View {
    let pending: PendingBreakpoint
    @EnvironmentObject var store: AppStore

    @State private var method: String = "GET"
    @State private var url: String = ""
    @State private var status: String = ""
    @State private var headers: [NameValue] = []
    @State private var bodyText: String = ""
    @State private var newHeaderName: String = ""
    @State private var newHeaderValue: String = ""

    private let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 0) {
                // Header
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(FL.danger.opacity(0.18)).frame(width: 38, height: 38)
                        Image(systemName: "pause.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(FL.danger)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pending.phase == .request ? "Intercepted request" : "Intercepted response")
                            .font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(FL.text)
                        Text(pending.phase == .request ? "Edit before it is sent upstream" : "Edit before it is delivered to the client")
                            .font(.system(size: 12)).foregroundStyle(FL.textSecondary)
                    }
                    Spacer()
                    Text(pending.flowID.prefix(6)).font(FL.mono(11)).foregroundStyle(FL.textTertiary)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 12)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if pending.phase == .request {
                            HStack(spacing: 8) {
                                Menu {
                                    ForEach(methods, id: \.self) { m in
                                        Button(m) { method = m }
                                    }
                                } label: {
                                    MethodBadge(method: method).scaleEffect(1.25).padding(.leading, 4).padding(.vertical, 8)
                                }
                                TextField("URL", text: $url)
                                    .font(FL.mono(12.5))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                            }
                        } else {
                            HStack(spacing: 8) {
                                Text("Status").font(.system(size: 13, weight: .semibold)).foregroundStyle(FL.textSecondary)
                                TextField("200", text: $status)
                                    .keyboardType(.numberPad)
                                    .font(FL.mono(13, weight: .semibold))
                                    .frame(width: 80)
                                    .padding(8)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                                Text(HTTPStatus.reason(Int(status) ?? 0)).font(.system(size: 13)).foregroundStyle(FL.textSecondary)
                                Spacer()
                            }
                            Text(url).font(FL.mono(11.5)).foregroundStyle(FL.textSecondary).lineLimit(2)
                        }

                        SectionHeader(title: pending.phase == .request ? "Request headers" : "Response headers", trailing: "\(headers.count)")
                        VStack(spacing: 8) {
                            ForEach(Array(headers.enumerated()), id: \.offset) { idx, item in
                                HStack(spacing: 6) {
                                    TextField("Name", text: Binding(
                                        get: { headers.indices.contains(idx) ? headers[idx].name : "" },
                                        set: { headers[idx].name = $0 }
                                    ))
                                    .font(FL.mono(11.5, weight: .semibold))
                                    .frame(width: 118)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    TextField("Value", text: Binding(
                                        get: { headers.indices.contains(idx) ? headers[idx].value : "" },
                                        set: { headers[idx].value = $0 }
                                    ))
                                    .font(FL.mono(11.5))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    Button {
                                        headers.remove(at: idx)
                                    } label: { Image(systemName: "minus.circle.fill").foregroundStyle(FL.danger.opacity(0.8)) }
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 9).fill(FL.bgElevated))
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(FL.stroke, lineWidth: 1))
                            }
                            HStack(spacing: 6) {
                                TextField("Add header", text: $newHeaderName)
                                    .font(FL.mono(11.5))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                TextField("Value", text: $newHeaderValue)
                                    .font(FL.mono(11.5))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                Button {
                                    let n = newHeaderName.trimmingCharacters(in: .whitespaces)
                                    guard !n.isEmpty else { return }
                                    headers.append(NameValue(n, newHeaderValue))
                                    newHeaderName = ""
                                    newHeaderValue = ""
                                } label: { Image(systemName: "plus.circle.fill").foregroundStyle(FL.accent) }
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 9).fill(FL.bgElevated))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(FL.stroke, lineWidth: 1))
                        }

                        SectionHeader(title: "Body", trailing: "\(bodyText.utf8.count) bytes")
                        TextEditor(text: $bodyText)
                            .font(FL.mono(12))
                            .frame(minHeight: 160)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }

                // Actions
                HStack(spacing: 10) {
                    Button {
                        store.resolveBreakpoint(nil)
                    } label: {
                        Text("Drop").frame(maxWidth: .infinity)
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FL.danger)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: 13).fill(FL.danger.opacity(0.14)))

                    Button {
                        var edit = EditedMessage()
                        edit.headers = headers.filter { !$0.name.isEmpty }
                        edit.body = Data(bodyText.utf8)
                        if pending.phase == .request {
                            edit.method = method
                            edit.url = url
                        } else {
                            edit.status = Int(status) ?? pending.status
                        }
                        store.resolveBreakpoint(edit)
                    } label: {
                        Label("Continue", systemImage: "arrow.right.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle(color: FL.accent))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(FL.surface.opacity(0.96))
            }
            .background(FL.surface)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(FL.strokeStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 30, y: 10)
            .padding(.horizontal, 10)
            .padding(.vertical, 30)
        }
        .onAppear {
            method = pending.method
            url = pending.url
            status = "\(pending.status)"
            headers = pending.headers
            bodyText = String(decoding: pending.body, as: UTF8.self)
        }
    }
}
