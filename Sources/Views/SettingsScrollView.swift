import AppKit
import SwiftUI

/// Keep the sidebar and settings pages full-width while retaining the native scroll indicator.
struct SettingsScrollView<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            content.background {
                OverlayScroller().allowsHitTesting(false)
            }
        }
    }
}

/// A background inside the scroll content can configure just its enclosing scroll view.
private struct OverlayScroller: NSViewRepresentable {
    func makeNSView(context: Context) -> Marker {
        let marker = Marker()
        NotificationCenter.default.addObserver(
            marker, selector: #selector(Marker.preferredStyleChanged),
            name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil
        )
        return marker
    }

    func updateNSView(_ view: Marker, context: Context) {}

    final class Marker: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyStyle()
        }

        @objc func preferredStyleChanged(_ notification: Notification) {
            // AppKit retiles existing scroll views when the pointing device changes.
            DispatchQueue.main.async { [weak self] in self?.applyStyle() }
        }

        private func applyStyle() {
            guard let scroll = enclosingScrollView, scroll.scrollerStyle != .overlay else { return }
            scroll.scrollerStyle = .overlay
        }
    }
}
