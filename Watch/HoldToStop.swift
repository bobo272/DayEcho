import SwiftUI

/// Only installed for a live recording. A system long press drives the ring,
/// so a cancelled gesture never leaves a delayed stop task behind.
struct HoldToStop: View {
    let size: CGFloat
    let red: Color
    let animated: Bool
    @Binding var pressing: Bool
    let stop: () -> Void
    private let seconds: TimeInterval = 1

    var body: some View {
        ZStack {
            Circle().strokeBorder(.white.opacity(0.56), lineWidth: 2)
            Circle()
                .trim(from: 0, to: pressing ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .padding(2).rotationEffect(.degrees(-90))
                .animation(pressing && animated ? .linear(duration: seconds) : nil, value: pressing)
            RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
                .fill(red.gradient)
                .frame(width: size * 0.46, height: size * 0.46)
                .overlay {
                    Image(systemName: "lock.fill").font(.system(size: size * 0.24, weight: .bold))
                        .foregroundStyle(.black)
                }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .onLongPressGesture(minimumDuration: seconds, maximumDistance: 14, perform: stop) { down in
            pressing = down
        }
        .onDisappear { pressing = false }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("停止录音")
        .accessibilityHint("激活即可停止，无需长按")
        .accessibilityAction { stop() }
    }
}
