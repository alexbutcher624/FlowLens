import SwiftUI
import UIKit

struct DecoderView: View {
    @State private var input: String = "SGVsbG8sIEZsb3dMZW5zIQ=="
    @State private var recipe: [Transform] = [.base64Decode]
    @State private var toast: String? = nil

    private var output: String {
        recipe.reduce(input) { current, step in
            step.apply(current)
        }
    }

    var body: some View {
        ZStack {
            FL.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            SectionHeader(title: "Input")
                            Spacer()
                            Button {
                                if let s = UIPasteboard.general.string { input = s }
                            } label: { Label("Paste", systemImage: "doc.on.clipboard").font(.system(size: 12, weight: .semibold)) }
                            Button { input = "" } label: { Image(systemName: "xmark.circle").foregroundStyle(FL.textTertiary) }
                        }
                        TextEditor(text: $input)
                            .font(FL.mono(12.5))
                            .frame(minHeight: 110)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(FL.bgElevated))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FL.stroke, lineWidth: 1))
                    }
                    .card(padding: 12)

                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Recipe", trailing: "\(recipe.count) step\(recipe.count == 1 ? "" : "s")")
                        if recipe.isEmpty {
                            Text("Tap a transform below to chain it onto the input.").font(.system(size: 12.5)).foregroundStyle(FL.textTertiary)
                        } else {
                            HStack(spacing: 6) {
                                ForEach(Array(recipe.enumerated()), id: \.offset) { idx, step in
                                    Button {
                                        recipe.remove(at: idx)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(step.rawValue).font(.system(size: 11.5, weight: .semibold))
                                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                        }
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9).padding(.vertical, 6)
                                        .background(Capsule().fill(step.isDecode ? FL.violet : FL.accent))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Transform.allCases) { t in
                                    Button {
                                        recipe.append(t)
                                    } label: {
                                        Text(t.rawValue)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(FL.text)
                                            .padding(.horizontal, 10).padding(.vertical, 7)
                                            .background(Capsule().fill(FL.surfaceHigh))
                                            .overlay(Capsule().strokeBorder(FL.stroke, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        HStack {
                            Button { recipe = [] } label: { Label("Clear recipe", systemImage: "arrow.counterclockwise") }
                                .buttonStyle(SecondaryButtonStyle()).frame(width: 150)
                            Button {
                                input = output
                                recipe = []
                                toast = "Output moved to input"
                            } label: { Label("Use output as input", systemImage: "arrow.up.doc") }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                    .card(padding: 12)

                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Output", trailing: "\(output.utf8.count) bytes")
                        CodeView(text: output.isEmpty ? " " : output, kind: Pretty.kind(mime: "", body: Data(output.utf8)), fontSize: 12.5)
                            .frame(minHeight: 150)
                        HStack(spacing: 10) {
                            Button {
                                UIPasteboard.general.string = output
                                toast = "Output copied"
                            } label: { Label("Copy", systemImage: "doc.on.doc") }
                            .buttonStyle(PrimaryButtonStyle())
                            ShareLink(item: output) { Label("Share", systemImage: "square.and.arrow.up") }
                                .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                    .card(padding: 12)
                }
                .padding(14)
            }
        }
        .navigationTitle("Decoder")
        .navigationBarTitleDisplayMode(.inline)
        .toast($toast)
    }
}
