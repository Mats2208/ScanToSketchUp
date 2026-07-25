import SwiftUI

/// Brand components for the redesigned shell: hero titles, gradient avatar, icon tiles,
/// and a gradient hero card. Built on the tokens in `Theme.swift`.

/// Large display title with an optional subtitle — sits at the top of each tab.
struct ScreenTitle: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(AppFont.display).foregroundStyle(AppColor.textPrimary)
            if let subtitle {
                Text(subtitle).font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Circular avatar filled with the brand gradient. Shows the user's initials, or a
/// person glyph when signed out.
struct Avatar: View {
    var email: String?
    var size: CGFloat = 44

    private var initials: String {
        guard let email, let first = email.first else { return "" }
        return String(first).uppercased()
    }

    var body: some View {
        ZStack {
            Circle().fill(AppColor.brandGradient)
            if initials.isEmpty {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Text(initials)
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Rounded-square icon tile used in list rows (replaces the ad-hoc ZStacks).
/// v2: pass a `gradient` to paint the tile fully (white glyph on gradient) —
/// used by the colorful project cards; the soft-tint look stays the default.
struct IconTile: View {
    let systemImage: String
    var tint: Color = AppColor.accent
    var size: CGFloat = 48
    var gradient: LinearGradient? = nil

    var body: some View {
        ZStack {
            Squircle(Radius.tile).fill(fill)
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : tint)
                .symbolRenderingMode(.hierarchical)
        }
        .frame(width: size, height: size)
    }

    /// "Prominent" = a filled colored tile with a white glyph (used when a gradient
    /// was requested). In gradient themes it's the gradient; in flat themes a solid
    /// tint. Otherwise a soft tinted tile with a colored glyph.
    private var prominent: Bool { gradient != nil }
    private var fill: AnyShapeStyle {
        guard prominent else { return AnyShapeStyle(tint.opacity(0.16)) }
        return AppStyle.useGradients ? AnyShapeStyle(gradient!) : AnyShapeStyle(tint)
    }
}

/// A hero card painted with the brand gradient — for prominent prompts (e.g. "sign in
/// to the cloud"). White content on gradient.
struct GradientCard<Content: View>: View {
    var padding: CGFloat = Space.lg
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColor.brandGradient, in: RoundedRectangle(cornerRadius: Radius.lg))
            .floating()
    }
}

/// A tappable row styled as a card, for `List` rows with clear backgrounds.
struct RowCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: Space.md) { content }
            .padding(Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColor.surface, in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card)
                .strokeBorder(AppColor.separator, lineWidth: 1))
    }
}
