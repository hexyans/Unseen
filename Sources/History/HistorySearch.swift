import Foundation

/// One snapshot per query or history refresh. Changing a sidebar segment doesn't
/// repeat the text search, and mixed clips can contribute to multiple counts.
struct HistorySearch {
    private let matches: [ClipItem]
    private let counts: [ClipFilter: Int]

    init(items: [ClipItem] = [], query: String = "") {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        matches = needle.isEmpty ? items : items.filter { item in
            item.text?.lowercased().contains(needle) == true
                || item.sourceApp?.lowercased().contains(needle) == true
                || item.fileURLs.contains { $0.lowercased().contains(needle) }
                || item.kind.displayName.lowercased().contains(needle)
        }
        var counts: [ClipFilter: Int] = [:]
        for filter in ClipFilter.allCases where filter != .all {
            counts[filter] = matches.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
        }
        self.counts = counts
    }

    func count(for filter: ClipFilter) -> Int {
        filter == .all ? matches.count : counts[filter, default: 0]
    }

    func items(for filter: ClipFilter) -> [ClipItem] {
        filter == .all ? matches : matches.filter(filter.matches)
    }
}
