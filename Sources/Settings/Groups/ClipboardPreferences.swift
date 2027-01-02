import Foundation
import Observation

@MainActor
@Observable
final class ClipboardPreferences {
    private typealias Key = AppSettings.Key
    private let defaults: UserDefaults

    var pollInterval: Double {
        didSet { defaults.set(pollInterval, forKey: Key.pollInterval) }
    }
    var maxItems: Int {
        didSet { defaults.set(maxItems, forKey: Key.maxItems) }
    }
    var retentionDays: Int {
        didSet { defaults.set(retentionDays, forKey: Key.retentionDays) }
    }
    var ignoreConcealed: Bool {
        didSet { defaults.set(ignoreConcealed, forKey: Key.ignoreConcealed) }
    }
    var ignorePasswordManagers: Bool {
        didSet { defaults.set(ignorePasswordManagers, forKey: Key.ignorePasswordManagers) }
    }
    var captureImages: Bool {
        didSet { defaults.set(captureImages, forKey: Key.captureImages) }
    }
    var maxImageBytes: Int {
        didSet { defaults.set(maxImageBytes, forKey: Key.maxImageBytes) }
    }
    var autoPaste: Bool {
        didSet { defaults.set(autoPaste, forKey: Key.autoPaste) }
    }
    var ignoredBundleIDs: Set<String> {
        didSet { defaults.set(Array(ignoredBundleIDs).sorted(), forKey: Key.ignoredBundleIDs) }
    }

    /// Bundle IDs that should never be recorded.
    var effectiveIgnores: Set<String> {
        var ignored = ignoredBundleIDs
        if ignorePasswordManagers {
            ignored.formUnion(AppSettings.knownPasswordManagers)
        }
        return ignored
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        pollInterval = AppSettings.storedPollInterval(in: defaults)
        maxItems = AppSettings.storedMaxItems(in: defaults)
        retentionDays = AppSettings.storedRetentionDays(in: defaults)
        ignoreConcealed = defaults.bool(forKey: Key.ignoreConcealed)
        ignorePasswordManagers = defaults.bool(forKey: Key.ignorePasswordManagers)
        captureImages = defaults.bool(forKey: Key.captureImages)
        maxImageBytes = AppSettings.storedMaxImageBytes(in: defaults)
        autoPaste = defaults.bool(forKey: Key.autoPaste)
        ignoredBundleIDs = Set(defaults.array(forKey: Key.ignoredBundleIDs) as? [String] ?? AppSettings.knownPasswordManagers)
    }

    func reload() {
        let stored = ClipboardPreferences(defaults: defaults)
        pollInterval = stored.pollInterval
        maxItems = stored.maxItems
        retentionDays = stored.retentionDays
        ignoreConcealed = stored.ignoreConcealed
        ignorePasswordManagers = stored.ignorePasswordManagers
        captureImages = stored.captureImages
        maxImageBytes = stored.maxImageBytes
        autoPaste = stored.autoPaste
        ignoredBundleIDs = stored.ignoredBundleIDs
    }
}
