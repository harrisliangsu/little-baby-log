import SwiftUI
import UIKit
import BabyLogKit

extension AppearanceMode {
    /// An unspecified window override keeps inheriting the device appearance,
    /// including subsequent device changes without reopening the app.
    var windowStyle: UIUserInterfaceStyle {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return .unspecified
        }
    }
}

/// The one in-memory copy of appearance and style. Settings and the window read this object,
/// so a tap updates the checkmark on the page that is already open.
@MainActor
final class ChromeBox: ObservableObject {
    static let shared = ChromeBox()

    @Published private(set) var selection: ChromeSelection

    private init() {
        selection = ChromeSelection.load(from: .standard)
    }

    var mode: AppearanceMode { selection.mode }
    var style: InterfaceStyle { selection.style }

    func setMode(_ mode: AppearanceMode) {
        guard mode != selection.mode else { return }
        selection = selection.choosingMode(mode)
        selection.save(to: .standard)
    }

    func setStyle(_ style: InterfaceStyle) {
        guard style != selection.style else { return }
        selection = selection.choosingStyle(style)
        selection.save(to: .standard)
    }
}

struct AppearanceHost: ViewModifier {
    @ObservedObject private var chrome = ChromeBox.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var interfaceStyle: InterfaceStyle { chrome.style }

    func body(content: Content) -> some View {
        content
            .environment(\.appTheme, .standard)
            .environment(\.interfaceStyle, interfaceStyle)
            .background {
                if interfaceStyle == .liquidGlass, !reduceTransparency {
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.28), Color.purple.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .ignoresSafeArea()
                }
            }
            #if DEBUG
            .background(alignment: .topLeading) {
                Text(interfaceStyle.rawValue)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("style-applied")
                    .accessibilityLabel(interfaceStyle.rawValue)
                    .allowsHitTesting(false)
            }
            #endif
            .background {
                WindowAppearanceBridge(style: chrome.mode.windowStyle)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
    }
}

/// Keep chrome choices in presentation content, but inherit light/dark from the
/// same window as the underlying page instead of setting a second preference.
struct AdoptedAppearance: ViewModifier {
    @ObservedObject private var chrome = ChromeBox.shared

    func body(content: Content) -> some View {
        content.environment(\.interfaceStyle, chrome.style)
    }
}

extension View {
    func appearanceHost() -> some View {
        modifier(AppearanceHost())
    }

    func adoptedAppearance() -> some View {
        modifier(AdoptedAppearance())
    }
}

/// Scope the override to the app window that actually hosts this scene. UIKit
/// forwards the override to UIKit controls and current/future presentations.
private struct WindowAppearanceBridge: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> BridgeView {
        let view = BridgeView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.style = style
        return view
    }

    func updateUIView(_ view: BridgeView, context: Context) {
        view.style = style
        // Avoid recursively changing traits in the middle of a SwiftUI update.
        // Apply the latest style even if several taps were coalesced in one pass.
        DispatchQueue.main.async { [weak view] in view?.applyStyle() }
    }

    final class BridgeView: UIView {
        var style: UIUserInterfaceStyle = .unspecified

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyStyle()
        }

        func applyStyle() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }
}
