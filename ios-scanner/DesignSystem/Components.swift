import SwiftUI

// MARK: - Buttons

/// Filled accent call-to-action. v2: spring press state + colored glow; pass a
/// per-type `gradient` to theme the CTA after the project's scan type.
struct PrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var isLoading: Bool = false
    var gradient: LinearGradient? = nil
    var glowTint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                if isLoading {
                    ProgressView().tint(.white)
                } else if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title).font(AppFont.headline)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .foregroundStyle(.white)
            .background(fill, in: Squircle(Radius.control))
            .glow(glowTint ?? AppColor.accent, strength: 0.7)
            // Flat themes (Studio/Blueprint) get a real elevation shadow instead.
            .floating(AppStyle.useGradients ? 0 : 0.6)
        }
        .buttonStyle(.spring)
        .disabled(isLoading)
    }

    /// Gradient in gradient themes; a solid accent fill in flat/technical ones.
    private var fill: AnyShapeStyle {
        if AppStyle.useGradients {
            return AnyShapeStyle(gradient ?? AppColor.brandGradient)
        }
        return AnyShapeStyle(glowTint ?? AppColor.accent)
    }
}

/// Tinted secondary action.
struct SecondaryButton: View {
    let title: String
    var systemImage: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title).font(AppFont.headline)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .foregroundStyle(AppColor.accent)
            .background(AppColor.accentSoft, in: Squircle(Radius.control))
        }
        .buttonStyle(.spring)
    }
}

// MARK: - Containers

/// Rounded surface card with a hairline border.
struct Card<Content: View>: View {
    var padding: CGFloat = Space.lg
    var elevated: Bool = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColor.surface, in: Squircle(Radius.card))
            .overlay(Squircle(Radius.card)
                .strokeBorder(AppColor.separator, lineWidth: borderWidth))
            .floating(shadowStrength)
    }

    /// Border + shadow follow the theme's card style: outlined = hairline;
    /// elevated (Material) = shadow, no border; flat = neither.
    private var borderWidth: CGFloat {
        AppStyle.cardStyle == .outlined ? 1 : 0
    }
    private var shadowStrength: Double {
        switch AppStyle.cardStyle {
        case .elevated: return elevated ? 1.2 : 0.9
        // Blueprint Pro: hairline + a soft floating shadow for premium depth.
        case .outlined: return elevated ? 1.1 : 0.45
        case .flat: return 0
        }
    }
}

struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(AppFont.caption)
            .tracking(1.4)
            .foregroundStyle(AppColor.textSecondary)
            .padding(.horizontal, Space.xs)
    }
}

// MARK: - Status & metrics

struct StatusPill: View {
    let text: String
    var tone: AppColor.Tone = .neutral
    var systemImage: String? = nil
    /// Pulses the icon while a live process runs (scanning, uploading).
    var active: Bool = false

    var body: some View {
        HStack(spacing: Space.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2)
                    .symbolEffect(.pulse, options: .repeating, isActive: active)
            }
            Text(text).font(AppFont.caption).fontWeight(.semibold)
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .foregroundStyle(AppColor.color(tone))
        .background(AppColor.color(tone).opacity(0.14), in: Capsule())
    }
}

struct ConfidenceBadge: View {
    let confidence: Double
    private var tone: AppColor.Tone {
        confidence >= 0.85 ? .success : (confidence >= 0.6 ? .warning : .danger)
    }
    var body: some View {
        StatusPill(text: "\(Int((confidence * 100).rounded()))%", tone: tone,
                   systemImage: "gauge.medium")
    }
}

struct MetricRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).font(AppFont.body).foregroundStyle(AppColor.textSecondary)
            Spacer()
            Text(value).font(AppFont.metric).foregroundStyle(AppColor.textPrimary)
        }
    }
}

struct EmptyState: View {
    let systemImage: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: Space.md) {
            Image(systemName: systemImage)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(AppColor.accent)
            Text(title).font(AppFont.title).foregroundStyle(AppColor.textPrimary)
            Text(message).font(AppFont.callout)
                .foregroundStyle(AppColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xxl)
    }
}

// MARK: - Coverage ring (scanning feedback)

struct CoverageRing: View {
    let progress: Double   // 0...1
    var label: String? = nil
    /// v2: theme the ring after the scan type; falls back to the brand accent.
    var gradient: AngularGradient? = nil

    private var stroke: AnyShapeStyle {
        gradient.map(AnyShapeStyle.init) ?? AnyShapeStyle(AppColor.accent)
    }

    var body: some View {
        ZStack {
            Circle().stroke(AppColor.separator, lineWidth: 8)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(stroke, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.5, dampingFraction: 0.8), value: progress)
            VStack(spacing: 0) {
                MetricText(text: "\(Int((progress * 100).rounded()))%")
                if let label {
                    Text(label).font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
                }
            }
        }
    }
}

// MARK: - Previews

#Preview("Components — light") {
    ScrollView {
        VStack(spacing: Space.lg) {
            PrimaryButton(title: "Escanear", systemImage: "camera.viewfinder") {}
            SecondaryButton(title: "Compartir", systemImage: "square.and.arrow.up") {}
            Card { Text("Una card v2 con squircle").font(AppFont.body) }
            HStack {
                StatusPill(text: "Escaneando", tone: .accent,
                           systemImage: "dot.radiowaves.left.and.right", active: true)
                ConfidenceBadge(confidence: 0.92)
            }
            CoverageRing(progress: 0.65, label: "cobertura")
                .frame(width: 90, height: 90)
        }
        .padding()
    }
    .background(AppColor.canvas)
}

#Preview("Components — dark") {
    VStack(spacing: Space.lg) {
        PrimaryButton(title: "Escanear", systemImage: "camera.viewfinder") {}
        Card { Text("Card en dark").font(AppFont.body) }
        CoverageRing(progress: 0.4, label: "cobertura").frame(width: 90, height: 90)
    }
    .padding()
    .background(AppColor.canvas)
    .preferredColorScheme(.dark)
}
