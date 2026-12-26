import SwiftUI
import UIKit

/// The switcher can include a presented sheet. Cover the scene's existing
/// window synchronously, without dismissing the editor or replacing the window.
struct AppPreviewPrivacy: ViewModifier {
    static let preference = "hideAppPreview"
    @AppStorage(Self.preference) private var enabled = true
    @State private var cover: UIView?
    @State private var focus = TypingFocus()

    private final class TypingFocus {
        weak var current: UITextView?
        weak var paused: UITextView?
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) {
                focus.current = $0.object as? UITextView
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification)) { hide($0) }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didEnterBackgroundNotification)) { hide($0) }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification)) { restore($0) }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)) { restore($0) }
    }

    private func hide(_ notification: Notification) {
        guard enabled, let scene = notification.object as? UIWindowScene,
              let window = scene.keyWindow else { return }
        let view = cover ?? makeCover()
        UIView.performWithoutAnimation {
            // Suggestions can appear over the switcher. Leave marked input and secure fields alone.
            if cover == nil, let editor = focus.current, editor.window === window,
               editor.isFirstResponder, !editor.isSecureTextEntry, editor.markedTextRange == nil,
               editor.resignFirstResponder() {
                focus.paused = editor
            }
            view.frame = window.bounds
            window.addSubview(view)
        }
        cover = view
    }

    private func restore(_ notification: Notification) {
        guard let cover, let scene = notification.object as? UIWindowScene,
              cover.window?.windowScene === scene else { return }
        if notification.name == UIScene.didActivateNotification, let editor = focus.paused,
           editor.window === cover.window, editor.isEditable {
            editor.becomeFirstResponder()
        }
        focus.paused = nil
        cover.removeFromSuperview()
        self.cover = nil
    }

    private func makeCover() -> UIView {
        let view = UIView()
        view.backgroundColor = .systemGroupedBackground
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = true
        view.accessibilityLabel = "拾声"
        view.accessibilityIdentifier = "privateAppPreview"
        let symbol = UIImageView(image: UIImage(systemName: "waveform",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 42, weight: .medium)))
        symbol.tintColor = .systemBlue
        let title = UILabel()
        title.text = "拾声"
        title.font = .preferredFont(forTextStyle: .headline)
        let stack = UIStackView(arrangedSubviews: [symbol, title])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        return view
    }
}
