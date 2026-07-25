import SwiftUI

/// First-run onboarding: explains the flow (scan → review → export) with bespoke
/// Blueprint illustrations (generated via Codex), an editorial layout, custom progress
/// dots and a prominent CTA. Gated by `@AppStorage("hasOnboarded")`.
struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var page = 0

    private struct Page: Identifiable {
        let id = UUID()
        let image: String
        let title: String
        let body: String
        let tint: Color
    }

    private let pages: [Page] = [
        .init(image: "onb1",
              title: "Escaneá una sección",
              body: "Con el LiDAR de tu iPhone capturás una pared, una esquina o un cuarto. No necesitás escanear toda la casa.",
              tint: Color(light: 0x0891B2, dark: 0x22D3EE)),
        .init(image: "onb2",
              title: "Apuntá y recorré",
              body: "Empezá por el piso, seguí la unión piso-pared y barré la superficie. La cobertura te guía en vivo.",
              tint: Color(light: 0x2563EB, dark: 0x3B82F6)),
        .init(image: "onb3",
              title: "Revisá las medidas",
              body: "Vas a ver las superficies detectadas con sus dimensiones. Podés sumar una medida de control con cinta o láser.",
              tint: Color(light: 0x0891B2, dark: 0x22D3EE)),
        .init(image: "onb4",
              title: "Exportá a SketchUp",
              body: "Generás un .scanpkg y lo subís a la nube o lo compartís. En SketchUp se reconstruye a escala real.",
              tint: Color(light: 0x2563EB, dark: 0x3B82F6)),
    ]

    private var isLast: Bool { page == pages.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.element.id) { index, p in
                    pageView(p, active: page == index).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            footer
        }
        .background {
            RadialGradient(colors: [pages[page].tint.opacity(0.16), .clear],
                           center: .top, startRadius: 40, endRadius: 460)
                .animation(.easeInOut(duration: 0.4), value: page)
                .background(AppColor.canvas)
                .ignoresSafeArea()
        }
        .hapticSelection(trigger: page)
    }

    // MARK: - Top bar (counter + skip)

    private var topBar: some View {
        HStack {
            Text(String(format: "%02d", page + 1)).font(AppFont.headline).foregroundStyle(AppColor.textPrimary)
            + Text("  /  \(String(format: "%02d", pages.count))").font(AppFont.headline)
                .foregroundStyle(AppColor.textSecondary)
            Spacer()
            if !isLast {
                Button("Saltar") { onFinish() }
                    .font(AppFont.callout).fontWeight(.semibold)
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.lg)
    }

    // MARK: - Page

    private func pageView(_ p: Page, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Spacer(minLength: 0)
            // Square (1:1) art in a square frame → fits the width exactly, no overflow.
            Image(p.image)
                .resizable()
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(Squircle(Radius.hero))
                .overlay(Squircle(Radius.hero).strokeBorder(p.tint.opacity(0.35), lineWidth: 1))
                .glow(p.tint, strength: 0.4)
                .scaleEffect(active ? 1 : 0.94)
                .animation(.spring(response: 0.5, dampingFraction: 0.8), value: active)
            VStack(alignment: .leading, spacing: Space.sm) {
                Text(p.title).font(AppFont.largeTitle).tracking(-0.4)
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(p.body).font(AppFont.body)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.xl)
    }

    // MARK: - Footer (progress + CTA)

    private var footer: some View {
        VStack(spacing: Space.lg) {
            HStack(spacing: 6) {
                ForEach(0..<pages.count, id: \.self) { i in
                    Capsule()
                        .fill(i == page ? AppColor.accent : AppColor.separator)
                        .frame(width: i == page ? 26 : 8, height: 8)
                        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: page)
                }
                Spacer()
            }
            PrimaryButton(title: isLast ? "Empezar" : "Continuar",
                          systemImage: isLast ? "checkmark" : "arrow.right") {
                if isLast { onFinish() } else { withAnimation { page += 1 } }
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.bottom, Space.xl)
    }
}
