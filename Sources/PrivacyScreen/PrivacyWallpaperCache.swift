import AppKit

/// One final-quality image per wallpaper, shared by all matching panels.
@MainActor
final class PrivacyWallpaperCache: NSObject {
    private actor Decoder {
        // Serialize even across cancellations: ImageIO cannot stop mid-decode.
        func decode(_ choice: PrivacyWallpaper, limit: Int) -> CGImage? {
            guard !Task.isCancelled else { return nil }
            return autoreleasepool {
                if let id = choice.customID {
                    return PrivacyWallpaperStore.local.image(id, maxPixelSize: limit)
                }
                return choice.image(for: .zero, maxPixelSize: limit)
            }
        }
    }

    struct Display {
        let size: CGSize
        let scale: CGFloat

        var limit: Int { min(6144, Int(ceil(max(size.width, size.height) * scale))) }
    }

    private struct Entry {
        let image: CGImage
        // An original smaller than the requested limit is already final quality.
        let limit: Int
        var cost: Int { image.bytesPerRow * image.height }
    }

    private let decoder = Decoder()
    private var images: [PrivacyWallpaper: Entry] = [:]
    private var pending: Task<Void, Never>?
    private weak var settings: PrivacyPreferences?
    private(set) var byteCount = 0
    private let budget: Int

    init(budget: Int = 96 * 1024 * 1024) {
        self.budget = budget
    }

    private lazy var pressure = DispatchSource.makeMemoryPressureSource(
        eventMask: [.warning, .critical, .normal], queue: .main)
    private var paused = false

    func start(settings: AppSettings) {
        self.settings = settings.privacy
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.paused = !self.pressure.data.intersection([.warning, .critical]).isEmpty
                self.refresh()
            }
        }
        pressure.activate()
        settings.privacy.onWallpaperChange = { [weak self] in self?.refresh() }
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        refresh()
    }

    @objc private func refresh() {
        guard let settings else { return }
        let displays = NSScreen.screens.map { Display(size: $0.frame.size, scale: $0.backingScaleFactor) }
        prepare(settings.wallpaper, displays: paused ? [] : displays)
    }

    func image(for resolved: PrivacyWallpaper, limit: Int) -> CGImage? {
        guard let entry = images[resolved], entry.limit >= limit else { return nil }
        return entry.image
    }

    @discardableResult
    func prepare(_ selection: PrivacyWallpaper, displays: [Display]) -> Task<Void, Never> {
        pending?.cancel()
        var limits: [PrivacyWallpaper: Int] = [:]
        var choices: [PrivacyWallpaper] = []
        for display in displays {
            let choice = selection.resolved(for: display.size)
            if limits[choice] == nil { choices.append(choice) }
            limits[choice] = max(limits[choice] ?? 0, display.limit)
        }
        images = images.filter { limits[$0.key] == $0.value.limit }
        byteCount = images.values.reduce(0) { $0 + $1.cost }
        let task = Task(priority: .utility) { [weak self, decoder] in
            for choice in choices {
                guard let self, !Task.isCancelled else { return }
                guard images[choice] == nil, let limit = limits[choice],
                      let image = await decoder.decode(choice, limit: limit),
                      !Task.isCancelled else { continue }
                let entry = Entry(image: image, limit: limit)
                guard entry.cost <= budget - byteCount else { continue }
                images[choice] = entry
                byteCount += entry.cost
            }
        }
        pending = task
        return task
    }
}
