import SwiftUI

/// App chrome helpers. The bottom bar stays the native iOS 26 Liquid Glass tab bar
/// (kept on purpose — it looks good and behaves correctly). What we DO replace is the
/// native navigation bar title, with a large in-content `AppHeader` per screen.

// MARK: - Custom header

/// A large in-content screen header — replaces the native navigation bar title.
/// Optional subtitle above the title and an optional trailing control.
struct AppHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, subtitle: String? = nil,
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title; self.subtitle = subtitle; self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                if let subtitle {
                    Text(subtitle).font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
                }
                Text(title).font(AppFont.display).foregroundStyle(AppColor.textPrimary)
                    .tracking(-0.8).lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            trailing()
        }
    }
}

// MARK: - Chrome modifiers

extension View {
    /// Root-screen chrome: hides only the native navigation bar (we use a custom
    /// in-content `AppHeader` instead). The native Liquid Glass tab bar stays.
    func appRootChrome() -> some View {
        self.toolbar(.hidden, for: .navigationBar)
    }
}
