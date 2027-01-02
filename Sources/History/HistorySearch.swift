import Foundation

/// One snapshot per query or history refresh. Changing a sidebar segment doesn't
/// repeat the text search, and mixed clips can contribute to multiple counts.
struct HistorySearch {
    private let matches: [ClipItem]
    private let counts: [ClipFilter: Int]

    init(items: [ClipItem] = [], query: String = "") {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        matches = needle.isEmpty ? items : items.filter { Self.matches($0, needle: needle) }
        var counts: [ClipFilter: Int] = [:]
        for filter in ClipFilter.allCases where filter != .all {
            counts[filter] = matches.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
        }
        self.counts = counts
    }

    static func matches(_ item: ClipItem, needle: String) -> Bool {
        item.text?.lowercased().contains(needle) == true
            || item.sourceApp?.lowercased().contains(needle) == true
            || item.fileURLs.contains { $0.lowercased().contains(needle) }
            || item.kind.displayName.lowercased().contains(needle)
    }

    func count(for filter: ClipFilter) -> Int {
        filter == .all ? matches.count : counts[filter, default: 0]
    }

    func items(for filter: ClipFilter) -> [ClipItem] {
        filter == .all ? matches : matches.filter(filter.matches)
    }
}

/// Keep only ordered row IDs for history beyond the first page. A mixed entry
/// belongs to both segments, just as in ClipFilter.matches.
struct HistoryIndex: Sendable {
    private var ids: [ClipFilter: [Int64]] = [:]

    subscript(filter: ClipFilter) -> [Int64] { ids[filter, default: []] }

    mutating func append(id: Int64, kind: ClipKind, image: Bool, file: Bool) {
        ids[.all, default: []].append(id)
        if kind == .text || kind == .richText { ids[.text, default: []].append(id) }
        if image { ids[.image, default: []].append(id) }
        if file { ids[.file, default: []].append(id) }
    }

    /// Bound both the lifetime of full text and time on the shared DB queue.
    /// Use the same Swift matcher for every page, including Unicode and paths.
    func searching(_ query: String, in database: Database) throws -> HistoryIndex {
        let needle = query.lowercased()
        let isASCII = !needle.isEmpty
            && query.unicodeScalars.allSatisfy(\.isASCII)
            && needle.unicodeScalars.allSatisfy(\.isASCII)
        let asciiNeedle = isASCII ? needle : nil
        let matchingKinds = ClipKind.allCases.filter { $0.displayName.lowercased().contains(needle) }
        var result = HistoryIndex()
        var pending = self[.all][...]
        while !pending.isEmpty {
            try Task.checkCancellation()
            let page = pending.prefix(128)
            let items = try database.historySearchPage(page, asciiNeedle: asciiNeedle, matchingKinds: matchingKinds)
            for item in items {
                try Task.checkCancellation()
                guard HistorySearch.matches(item, needle: needle) else { continue }
                result.append(id: item.id, kind: item.kind, image: item.hasImage, file: !item.fileURLs.isEmpty)
            }
            pending = pending.dropFirst(page.count)
        }
        return result
    }
}
