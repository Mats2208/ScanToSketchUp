import SwiftUI

/// Hand-built form controls that replace the stock iOS ones (segmented picker,
/// toggle, slider). Same behavior, bespoke look — part of making the app read as
/// designed rather than default.

/// A pill segmented control: the selected segment is a gradient capsule that slides
/// between options (matchedGeometryEffect).
struct SoftSegmented<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    let title: (T) -> String
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { opt in
                let active = opt == selection
                Text(title(opt))
                    .font(AppFont.callout).fontWeight(active ? .bold : .medium)
                    .foregroundStyle(active ? Color.white : AppColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background {
                        if active {
                            Capsule().fill(AppColor.brandGradient)
                                .matchedGeometryEffect(id: "seg", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                    .onTapGesture {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { selection = opt }
                    }
            }
        }
        .padding(4)
        .background(AppColor.surfaceAlt, in: Capsule())
    }
}

/// A custom switch: a gradient track with a floating white knob that springs across.
struct SoftToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { isOn.toggle() }
        } label: {
            Capsule()
                .fill(isOn ? AnyShapeStyle(AppColor.brandGradient) : AnyShapeStyle(AppColor.surfaceAlt))
                .frame(width: 52, height: 32)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(Color.white).padding(3)
                        .frame(width: 32, height: 32).floating(0.4)
                }
        }
        .buttonStyle(.plain)
        .hapticSelection(trigger: isOn)
    }
}

/// A custom slider: a gradient fill up to the value with a floating knob, draggable.
struct SoftSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let span = range.upperBound - range.lowerBound
            let frac = span > 0 ? (value - range.lowerBound) / span : 0
            let knob: CGFloat = 26
            ZStack(alignment: .leading) {
                Capsule().fill(AppColor.surfaceAlt).frame(height: 10)
                Capsule().fill(AppColor.brandGradient)
                    .frame(width: max(knob, w * frac), height: 10)
                Circle().fill(Color.white).frame(width: knob, height: knob).floating(0.5)
                    .overlay(Circle().strokeBorder(AppColor.accent.opacity(0.25), lineWidth: 1))
                    .offset(x: max(0, min(w - knob, w * frac - knob / 2)))
            }
            .frame(height: knob)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let f = min(1, max(0, g.location.x / w))
                var v = range.lowerBound + f * span
                if step > 0 { v = (v / step).rounded() * step }
                value = min(range.upperBound, max(range.lowerBound, v))
            })
        }
        .frame(height: 26)
    }
}
