import Foundation

/// Storage maintenance runs independently of menu visibility or interaction.
@MainActor
final class RecordingRecoveryCleanup {
    private let registry: URL?
    private var timer: Timer?
    private var scanning = false
    private var needsScan = false

    init(in registry: URL? = nil) {
        self.registry = registry
    }

    func refresh() {
        needsScan = true
        guard !scanning else { return }
        scanning = true
        timer?.invalidate()
        timer = nil
        Task { [weak self] in
            guard let self else { return }
            var next: Date?
            // An event may arrive while a previous clip is being inspected.
            while needsScan {
                needsScan = false
                next = await RecordingRecovery.cleanExpired(in: registry)
            }
            scanning = false
            guard let next else { return }
            let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }
}
