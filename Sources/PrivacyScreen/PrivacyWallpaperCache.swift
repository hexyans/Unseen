import AppKit

/// Keep only the current selection's first frames. Full resolution images
/// belong to the active panels and are released when the session ends.
@MainActor
final class PrivacyWallpaperCache: NSObject {
    private actor Decoder {
        // Serialize even across cancellations: ImageIO cannot stop mid-decode.
        func decode(_ choice: PrivacyWallpaper) -> CGImage? {
            guard !Task.isCancelled else { return nil }
            return autoreleasepool {
                if let id = choice.customID {
                    return PrivacyWallpaperStore.local.image(id, maxPixelSize: 1024)
                }
                return choice.image(for: .zero, maxPixelSize: 1024)
            }
        }
    }

    private let decoder = Decoder()
    private var images: [PrivacyWallpaper: CGImage] = [:]
    private var pending: Task<Void, Never>?
    private weak var settings: AppSettings?
    private(set) var byteCount = 0
    static let budget = 12 * 1024 * 1024

    func start(settings: AppSettings) {
        self.settings = settings
        settings.onPrivacyWallpaperChange = { [weak self] in self?.refresh() }
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        refresh()
    }

    @objc private func refresh() {
        guard let settings else { return }
        prepare(settings.privacyWallpaper, sizes: NSScreen.screens.map { $0.frame.size })
    }

    func image(for resolved: PrivacyWallpaper) -> CGImage? { images[resolved] }

    @discardableResult
    func prepare(_ selection: PrivacyWallpaper, sizes: [CGSize]) -> Task<Void, Never> {
        pending?.cancel()
        let choices = Set(sizes.map { selection.resolved(for: $0) })
        images = images.filter { choices.contains($0.key) }
        byteCount = images.values.reduce(0) { $0 + $1.bytesPerRow * $1.height }
        let task = Task(priority: .utility) { [weak self, decoder] in
            for choice in choices {
                guard let self, !Task.isCancelled else { return }
                guard images[choice] == nil, let image = await decoder.decode(choice),
                      !Task.isCancelled else { continue }
                let cost = image.bytesPerRow * image.height
                guard cost <= Self.budget - byteCount else { continue }
                images[choice] = image
                byteCount += cost
            }
        }
        pending = task
        return task
    }
}
