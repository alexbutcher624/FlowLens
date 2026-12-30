import SwiftUI
import UIKit

// MARK: - Palette

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255.0,
                  green: CGFloat((hex >> 8) & 0xff) / 255.0,
                  blue: CGFloat(hex & 0xff) / 255.0,
                  alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(uiColor: UIColor(hex: hex, alpha: alpha))
    }

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
    }
}

enum FL {
    // Core surfaces
    static let bg = Color.adaptive(light: 0xF4F6FC, dark: 0x080B14)
    static let bgElevated = Color.adaptive(light: 0xFFFFFF, dark: 0x101522)
    static let surface = Color.adaptive(light: 0xFFFFFF, dark: 0x141A2A)
    static let surfaceHigh = Color.adaptive(light: 0xF1F4FB, dark: 0x1C2438)
    static let stroke = Color.adaptive(light: 0xE2E7F2, dark: 0x26304A)
    static let strokeStrong = Color.adaptive(light: 0xCBD3E4, dark: 0x36425F)

    // Text
    static let text = Color.adaptive(light: 0x0E1424, dark: 0xEDF1FF)
    static let textSecondary = Color.adaptive(light: 0x5A6580, dark: 0x98A4C4)
    static let textTertiary = Color.adaptive(light: 0x909BB5, dark: 0x67739A)

    // Brand
    static let accent = Color.adaptive(light: 0x3D5AFE, dark: 0x6D8BFF)
    static let accentSoft = Color.adaptive(light: 0xE8EDFF, dark: 0x1B2650)
    static let violet = Color(hex: 0xA78BFA)
    static let cyan = Color(hex: 0x22D3EE)
    static let teal = Color(hex: 0x19E0C1)

    // Semantic
    static let success = Color.adaptive(light: 0x0E9F6E, dark: 0x34D399)
    static let warning = Color.adaptive(light: 0xD97706, dark: 0xFBBF24)
    static let danger = Color.adaptive(light: 0xDC2626, dark: 0xF87171)
    static let info = Color.adaptive(light: 0x2563EB, dark: 0x60A5FA)

    // Gradients
    static let brandGradient = LinearGradient(colors: [Color(hex: 0x5B7CFA), Color(hex: 0x8B5CF6), Color(hex: 0x22D3EE)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let heroGradient = LinearGradient(colors: [Color(hex: 0x141C44), Color(hex: 0x0B1226)], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    // Colors for HTTP methods
    static func methodColor(_ method: String) -> Color {
        switch method.uppercased() {
        case "GET": return Color(hex: 0x3B82F6)
        case "POST": return Color(hex: 0x10B981)
        case "PUT": return Color(hex: 0xF59E0B)
        case "PATCH": return Color(hex: 0xA855F7)
        case "DELETE": return Color(hex: 0xEF4444)
        case "HEAD": return Color(hex: 0x06B6D4)
        case "OPTIONS": return Color(hex: 0xEC4899)
        case "CONNECT": return Color(hex: 0x64748B)
        case "WS": return Color(hex: 0x14B8A6)
        default: return Color(hex: 0x6366F1)
        }
    }

    static func statusColor(_ status: Int?) -> Color {
        guard let s = status else { return danger }
        switch s {
        case 200..<300: return success
        case 300..<400: return info
        case 400..<500: return warning
        default: return danger
        }
    }

    static func statusColor(_ flow: Flow) -> Color {
        if flow.error != nil && flow.status == nil { return danger }
        if flow.blocked { return danger }
        if flow.mappedLocal { return violet }
        if flow.modified { return warning }
        return statusColor(flow.status)
    }

    // Syntax colors
    static let syntaxKey = Color.adaptive(light: 0x1D4ED8, dark: 0x7DA2FF)
    static let syntaxString = Color.adaptive(light: 0x047857, dark: 0x5EEAD4)
    static let syntaxNumber = Color.adaptive(light: 0xB45309, dark: 0xFBBF24)
    static let syntaxBool = Color.adaptive(light: 0x7C3AED, dark: 0xC4B5FD)
    static let syntaxTag = Color.adaptive(light: 0xBE185D, dark: 0xF472B6)
    static let syntaxComment = Color.adaptive(light: 0x64748B, dark: 0x64748B)
}

// MARK: - Shared view styling

struct CardBackground: ViewModifier {
    var padding: CGFloat = 16
    var radius: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(FL.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(FL.stroke, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 4)
    }
}

extension View {
    func card(padding: CGFloat = 16, radius: CGFloat = 16) -> some View {
        modifier(CardBackground(padding: padding, radius: radius))
    }

    func flScreenBackground() -> some View {
        background(FL.bg.ignoresSafeArea())
    }
}

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = FL.accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(color)
                    .opacity(configuration.isPressed ? 0.8 : 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(FL.text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(FL.surfaceHigh)
            )
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(FL.stroke, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

// MARK: - Small atoms

struct MethodBadge: View {
    let method: String
    var body: some View {
        let m = method.uppercased()
        Text(m)
            .font(.system(size: 10.5, weight: .bold, design: .rounded))
            .foregroundStyle(FL.methodColor(m))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(FL.methodColor(m).opacity(0.14))
            )
            .lineLimit(1)
            .fixedSize()
    }
}

struct StatusBadge: View {
    let status: Int?
    init(_ status: Int?) { self.status = status }
    var body: some View {
        let color = FL.statusColor(status)
        Text(status.map(String.init) ?? "—")
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.opacity(0.14)))
            .fixedSize()
    }
}

struct Pill: View {
    let text: String
    var color: Color = FL.accent
    var icon: String? = nil
    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
            Text(text).font(.system(size: 11.5, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.13)))
    }
}

struct TagChip: View {
    let title: String
    let selected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .white : FL.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Capsule().fill(selected ? FL.accent : FL.surfaceHigh)
                )
                .overlay(Capsule().strokeBorder(selected ? Color.clear : FL.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(FL.accentSoft)
                    .frame(width: 86, height: 86)
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(FL.accent)
            }
            Text(title)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(FL.text)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(FL.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .padding(.horizontal, 24)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle())
                    .frame(maxWidth: 220)
                    .padding(.top, 4)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 11.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(FL.textTertiary)
            Spacer()
            if let trailing {
                Text(trailing).font(.system(size: 12, weight: .medium)).foregroundStyle(FL.textTertiary)
            }
        }
    }
}

struct IconTile: View {
    let icon: String
    var color: Color = FL.accent
    var size: CGFloat = 38
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(color.opacity(0.15))
                .frame(width: size, height: size)
            Image(systemName: icon)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(color)
        }
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var monospaced: Bool = false
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(FL.textSecondary)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(monospaced ? FL.mono(13) : .system(size: 13.5))
                .foregroundStyle(FL.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct KVList: View {
    let items: [NameValue]
    var onTap: ((NameValue) -> Void)? = nil
    @State private var expanded: Set<String> = []

    var body: some View {
        if items.isEmpty {
            Text("No headers").font(.system(size: 13)).foregroundStyle(FL.textTertiary).padding(.vertical, 8)
        } else {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button {
                        if items.count > 18 { toggle(item.id) } else { onTap?(item) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                                .font(FL.mono(12.5, weight: .semibold))
                                .foregroundStyle(FL.syntaxKey)
                            Text(item.value)
                                .font(FL.mono(12))
                                .foregroundStyle(FL.text)
                                .lineLimit(items.count > 18 && !expanded.contains(item.id) ? 2 : nil)
                                .multilineTextAlignment(.leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    if item.id != items.last?.id {
                        Divider().background(FL.stroke)
                    }
                }
            }
        }
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }
}

struct FlowRow: View {
    let flow: Flow
    var body: some View {
        HStack(spacing: 10) {
            // left color bar
            RoundedRectangle(cornerRadius: 2)
                .fill(FL.statusColor(flow))
                .frame(width: 3.5)
                .frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    MethodBadge(method: flow.isWebSocket ? "WS" : flow.method)
                    Text(flow.path)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(FL.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    StatusBadge(flow.status)
                }
                HStack(spacing: 6) {
                    if flow.isPinned {
                        Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(FL.warning)
                    }
                    Text(flow.shortHost)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(FL.textSecondary)
                        .lineLimit(1)
                    if flow.isSecure {
                        Image(systemName: "lock.fill").font(.system(size: 8.5)).foregroundStyle(FL.success.opacity(0.85))
                    }
                    Spacer(minLength: 2)
                    if flow.breakpointHit {
                        Image(systemName: "pause.fill").font(.system(size: 8.5)).foregroundStyle(FL.danger)
                    }
                    if flow.blocked {
                        Image(systemName: "nosign").font(.system(size: 9.5)).foregroundStyle(FL.danger)
                    }
                    if flow.mappedLocal {
                        Image(systemName: "doc.badge.ellipsis").font(.system(size: 9.5)).foregroundStyle(FL.violet)
                    }
                    if flow.modified {
                        Image(systemName: "pencil").font(.system(size: 9)).foregroundStyle(FL.warning)
                    }
                    if !flow.wsFrames.isEmpty {
                        Image(systemName: "bolt.horizontal").font(.system(size: 9)).foregroundStyle(FL.teal)
                    }
                    Text(flow.responseSizeLabel)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(FL.textTertiary)
                    Text(timeLabel(flow.startedAt))
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(FL.textTertiary)
                        .frame(width: 48, alignment: .trailing)
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .frame(minHeight: 58)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(FL.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(FL.stroke.opacity(0.75), lineWidth: 1)
        )
    }

    private func timeLabel(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ToastView: View {
    let text: String
    var icon: String = "checkmark.circle.fill"
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(FL.teal)
            Text(text).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(Capsule().fill(Color(hex: 0x111827)).shadow(color: .black.opacity(0.3), radius: 10, y: 4))
    }
}

struct ToastModifier: ViewModifier {
    @Binding var message: String?
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let msg = message {
                ToastView(text: msg)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: msg) {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        withAnimation(.easeOut(duration: 0.25)) { message = nil }
                    }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View { modifier(ToastModifier(message: message)) }
}
