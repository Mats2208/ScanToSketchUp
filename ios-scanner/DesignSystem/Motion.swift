import SwiftUI

/// v2 motion system: springs, press states, haptics and staged appearances.
/// Everything here is iOS 17-safe. The rule of thumb: motion answers a user
/// action or a state change — nothing loops forever except the scan CTA pulse.

// MARK: - Press feedback

/// Standard press state for buttons: a quick spring scale-down with a subtle
/// opacity dip. Use on every custom Button in the app.
struct SpringButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6),
                       value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == SpringButtonStyle {
    static var spring: SpringButtonStyle { SpringButtonStyle() }
}

/// Same press behavior for tappable cards (used with `.onTapGesture` containers
/// where a ButtonStyle can't reach). Drive `pressed` from a gesture.
struct PressableCard: ViewModifier {
    var pressed: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: pressed)
    }
}

extension View {
    func pressableCard(_ pressed: Bool) -> some View {
        modifier(PressableCard(pressed: pressed))
    }
}

// MARK: - Animated metrics

/// Numeric text that rolls digits when the value changes (SwiftUI's
/// `.numericText` content transition) — for coverage %, areas, counts.
struct MetricText: View {
    let text: String
    var font: Font = AppFont.metric
    var color: Color = AppColor.textPrimary

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .contentTransition(.numericText())
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: text)
    }
}

// MARK: - Staged appearance

/// Fade+rise entrance for list items, staggered by index. Apply to each row of a
/// LazyVStack; triggers once when the view first appears.
struct StaggeredAppear: ViewModifier {
    let index: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .onAppear {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)
                    .delay(Double(min(index, 8)) * 0.05)) {
                    shown = true
                }
            }
    }
}

extension View {
    func staggeredAppear(index: Int) -> some View {
        modifier(StaggeredAppear(index: index))
    }
}

// MARK: - Pulse (scan CTA)

/// Gentle scale pulse for the one CTA that's allowed to loop: "Finalizar" when
/// coverage has reached its target, inviting the user to wrap up.
struct PulseEffect: ViewModifier {
    var active: Bool

    func body(content: Content) -> some View {
        content.phaseAnimator([false, true], trigger: active) { view, phase in
            view.scaleEffect(active && phase ? 1.03 : 1.0)
        } animation: { _ in
            active ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true)
                   : .default
        }
    }
}

extension View {
    /// Pulses while `active` is true; static otherwise.
    func pulsing(_ active: Bool) -> some View {
        modifier(PulseEffect(active: active))
    }
}

// MARK: - Haptics

/// Semantic haptic triggers (iOS 17 `sensoryFeedback`). Attach at the view that
/// owns the state change:
///   .hapticImpact(trigger: isScanning)     — start/stop scan, mode switches
///   .hapticSuccess(trigger: finishedCount) — scan finished, upload done
extension View {
    func hapticImpact(trigger: some Equatable) -> some View {
        sensoryFeedback(.impact(weight: .medium), trigger: trigger)
    }

    func hapticSuccess(trigger: some Equatable) -> some View {
        sensoryFeedback(.success, trigger: trigger)
    }

    func hapticSelection(trigger: some Equatable) -> some View {
        sensoryFeedback(.selection, trigger: trigger)
    }
}
