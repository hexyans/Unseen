import AppKit

/// A solid surface from the very first frame. Loading or replacing an image
/// never makes the panel transparent, including for images with alpha.
@MainActor
final class PrivacyPanel: NSPanel {
    static let shieldLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
    private let picture = NSImageView()
    private(set) var load: Task<Void, Never>?
    private var wallpaper: PrivacyWallpaper?
    private var pixelLimit = 0

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        level = Self.shieldLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle]
        animationBehavior = .none
        backgroundColor = .black
        hasShadow = false
        isOpaque = true
        hidesOnDeactivate = false
        ignoresMouseEvents = false
        isMovable = false
        isExcludedFromWindowsMenu = true
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.imageAlignment = .alignCenter
        contentView = picture
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    // Last line of defence for local events, including gestures which Quartz
    // does not expose as public event-tap types. No responder-chain commands.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .appKitDefined, .applicationDefined, .systemDefined: super.sendEvent(event)
        default: break
        }
    }

    func refresh(_ selected: PrivacyWallpaper, scale: CGFloat, cache: PrivacyWallpaperCache) {
        let size = frame.size
        let choice = selected.resolved(for: size)
        let limit = PrivacyWallpaperCache.Display(size: size, scale: scale).limit
        guard wallpaper != choice || pixelLimit != limit else { return }
        load?.cancel()
        wallpaper = choice
        pixelLimit = limit
        load = nil
        if let image = cache.image(for: choice, limit: limit) {
            picture.image = NSImage(cgImage: image, size: .zero)
            return
        }
        picture.image = nil
        load = Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) {
                choice.image(for: size, maxPixelSize: limit)
            }.value
            guard let self, !Task.isCancelled, let image else { return }
            picture.image = NSImage(cgImage: image, size: .zero)
        }
    }

    func retire() {
        load?.cancel()
        orderOut(nil)
    }
}
