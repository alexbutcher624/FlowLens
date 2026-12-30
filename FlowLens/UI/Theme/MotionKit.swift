import SwiftUI
import UIKit

// MARK: - Motion & haptics

enum FLMotion {
    static let snappy = Animation.spring(response: 0.32, dampingFraction: 0.78)
    static let bouncy = Animation.spring(response: 0.5, dampingFraction: 0.68)
    static let gentle = Animation.easeInOut(duration: 0.35)
    static let pulse = Animation.easeInOut(duration: 1.5).repeatForever(autoreverses: true)
    static let drift = Animation.easeInOut(duration: 9).repeatForever(autoreverses: true)
}

enum FLHaptic {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func rigid() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

// MARK: - Ambient background

/// Soft drifting aurora blobs behind the whole app. Subtle in light mode, rich in dark.
struct AuroraBackdrop: View {
    @State private var drift: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                FL.bg
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: 0x5B7CFA, alpha: 0.30), Color(hex: 0x22D3EE, alpha: 0.04)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: geo.size.width * 1.15, height: geo.size.width * 1.15)
                    .offset(x: -geo.size.width * 0.38 + drift * 46, y: -geo.size.height * 0.55 - drift * 34)
                    .blur(radius: 90)
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: 0x8B5CF6, alpha: 0.26), Color(hex: 0xEC4899, alpha: 0.03)],
                                         startPoint: .topTrailing, endPoint: .bottomLeading))
                    .frame(width: geo.size.width * 0.95, height: geo.size.width * 0.95)
                    .offset(x: geo.size.width * 0.48 - drift * 36, y: geo.size.height * 0.3 + drift * 26)
                    .blur(radius: 100)
            }
            .onAppear {
                withAnimation(FLMotion.drift) { drift = 1 }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Shimmer

struct ShimmerModifier: ViewModifier {
    @State private var phase: CGFloat = -1
    func body(content: Content) -> some View {
        content
            .overlay(
                GeometryReader { geo in
                    LinearGradient(colors: [Color.white.opacity(0), Color.white.opacity(0.22), Color.white.opacity(0)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .frame(width: geo.size.width * 0.6)
                        .offset(x: phase * geo.size.width * 1.6)
                        .blendMode(.plusLighter)
                }
                .allowsHitTesting(false)
            )
            .clipped()
            .onAppear {
                withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

extension View {
    func shimmer() -> some View { modifier(ShimmerModifier()) }
}

// MARK: - Pulse rings around a live capture orb

struct PulseRings: View {
    var color: Color
    var active: Bool
    @State private var animate = false
    @State private var animate2 = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(active ? 0.55 : 0), lineWidth: 2)
                .scaleEffect(animate ? 1.65 : 0.92)
                .opacity(animate ? 0 : 0.9)
            Circle()
                .stroke(color.opacity(active ? 0.35 : 0), lineWidth: 1.5)
                .scaleEffect(animate2 ? 1.9 : 0.92)
                .opacity(animate2 ? 0 : 0.8)
        }
        .onAppear { sync() }
        .onChange(of: active) { _ in sync() }
    }

    private func sync() {
        animate = false
        animate2 = false
        guard active else { return }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 2.0).repeatForever(autoreverses: false)) { animate = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                withAnimation(.easeOut(duration: 2.0).repeatForever(autoreverses: false)) { animate2 = true }
            }
        }
    }
}

// MARK: - Flow card (redesigned traffic row)

struct FlowCard: View {
    let flow: Flow

    var body: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(LinearGradient(colors: [FL.statusColor(flow), FL.statusColor(flow).opacity(0.2)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 3.5)
                .padding(.vertical, 11)
                .padding(.leading, 3)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    MethodBadge(method: flow.isWebSocket ? "WS" : flow.method)
                    Text(flow.displayPath)
                        .font(.system(size: 14, weight: .semibold))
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
                    Image(systemName: flow.isSecure ? "lock.fill" : "globe")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(flow.isSecure ? FL.success.opacity(0.9) : FL.textTertiary)
                    Text(flow.shortHost)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(FL.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if flow.breakpointHit { Image(systemName: "pause.fill").font(.system(size: 8.5)).foregroundStyle(FL.danger) }
                    if flow.blocked { Image(systemName: "nosign").font(.system(size: 9.5)).foregroundStyle(FL.danger) }
                    if flow.mappedLocal { Image(systemName: "doc.badge.ellipsis").font(.system(size: 9.5)).foregroundStyle(FL.violet) }
                    if flow.modified { Image(systemName: "pencil").font(.system(size: 9)).foregroundStyle(FL.warning) }
                    if !flow.wsFrames.isEmpty { Image(systemName: "bolt.horizontal").font(.system(size: 9)).foregroundStyle(FL.teal) }
                    Text(flow.responseSizeLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(FL.textTertiary)
                    if flow.duration > 0 {
                        Text(flow.duration >= 1 ? String(format: "%.1fs", flow.duration) : "\(Int(flow.duration * 1000))ms")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(FL.textTertiary)
                            .frame(minWidth: 34, alignment: .trailing)
                    }
                }
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 10)
        }
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(FL.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(FL.stroke.opacity(0.7), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.07), radius: 7, x: 0, y: 3)
    }
}

// MARK: - Small pieces for the home hero

struct HeroStat: View {
    let value: String
    let label: String
    var tint: Color = .white

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label.uppercased())
                .font(.system(size: 9, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Color.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity)
    }
}

struct LiveDot: View {
    var color: Color = FL.teal
    var active: Bool = true
    @State private var on = false
    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .scaleEffect(active && on ? 1.25 : 1)
            .opacity(active ? 1 : 0.4)
            .onAppear {
                guard active else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

/// One row of an animated setup checklist.
struct SetupStepRow: View {
    let index: Int
    let title: String
    let detail: String
    let done: Bool
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(done ? FL.success.opacity(0.18) : FL.accent.opacity(0.14))
                    .frame(width: 28, height: 28)
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(FL.success)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Text("\(index)")
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundStyle(FL.accent)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(FL.text)
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(FL.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle, let action, !done {
                    Button(action: action) {
                        HStack(spacing: 4) {
                            Text(actionTitle).font(.system(size: 12.5, weight: .semibold))
                            Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(FL.accent)
                        .padding(.vertical, 4)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .animation(FLMotion.snappy, value: done)
    }
}
