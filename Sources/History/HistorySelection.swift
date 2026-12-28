import Foundation
import Observation

@MainActor
@Observable
final class HistorySelection {
    static let pageSize = 500
    private let reportError: (String) -> Void
    @ObservationIgnored private var database: Database?
    @ObservationIgnored private var older = HistoryIndex()
    private var olderMatches = HistoryIndex()
    private var loadedOlder = 0
    @ObservationIgnored private var pendingSelection: (id: Int64, index: Int)?
    private(set) var searchTask: Task<Void, Never>?
    var isSearching: Bool { searchTask != nil }
    var hasMore: Bool { loadedOlder < olderMatches[filter].count }

    /// The first page stays ready for the quick panel and immediate search.
    private(set) var items: [ClipItem] = []
    private var search = HistorySearch()
    var searchText: String = "" {
        didSet {
            guard searchText != oldValue else { return }
            pendingSelection = nil
            rebuildFiltered()
        }
    }
    var filter: ClipFilter = .all {
        didSet {
            guard filter != oldValue else { return }
            pendingSelection = nil
            applyFilter()
        }
    }
    private(set) var filteredItems: [ClipItem] = []
    private(set) var selectedIndex: Int = 0

    /// Keep the positions and items from one snapshot while SwiftUI requests
    /// rows on demand, even if a search or a new page has since changed the list.
    var indexedRows: some RandomAccessCollection<(offset: Int, element: ClipItem)> {
        let items = filteredItems
        return items.indices.lazy.map { (offset: $0, element: items[$0]) }
    }

    var selectedItem: ClipItem? {
        filteredItems.indices.contains(selectedIndex) ? filteredItems[selectedIndex] : nil
    }

    init(reportError: @escaping (String) -> Void = { _ in }) {
        self.reportError = reportError
    }

    func replaceItems(_ rows: [ClipItem], older: HistoryIndex = HistoryIndex(), database: Database? = nil) {
        // A refresh must not jump back to page one when browsing older clips.
        if selectedIndex >= search.count(for: filter), let selectedItem {
            pendingSelection = (selectedItem.id, selectedIndex)
        }
        self.database = database
        self.older = older
        items = rows
        rebuildFiltered()
    }

    func reset() {
        pendingSelection = nil
        searchText = ""
        filter = .all
        selectedIndex = 0
    }

    /// How many rows each sidebar segment would show (respecting the search).
    func count(for filter: ClipFilter) -> Int {
        search.count(for: filter) + olderMatches[filter].count
    }

    private func rebuildFiltered() {
        searchTask?.cancel()
        searchTask = nil
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        search = HistorySearch(items: items, query: query)
        guard !query.isEmpty, !older[.all].isEmpty, let database else {
            olderMatches = older
            applyFilter()
            return
        }

        // Never leave rows from a previous query selectable while scanning.
        olderMatches = HistoryIndex()
        applyFilter(restoreSelection: false)
        searchTask = Task.detached(priority: .userInitiated) { [weak self, older] in
            let result = Result { try older.searching(query, in: database) }
            await self?.finishSearch(result)
        }
    }

    private func finishSearch(_ result: Result<HistoryIndex, Error>) {
        // Recheck on the main actor: reset, a new query or a reload may have
        // invalidated a completed scan while its callback was queued.
        guard !Task.isCancelled else { return }
        searchTask = nil
        switch result {
        case .success(let matches):
            olderMatches = matches
            applyFilter()
        case .failure(let error):
            pendingSelection = nil
            reportError(error.localizedDescription)
        }
    }

    private func applyFilter(restoreSelection: Bool = true) {
        loadedOlder = 0
        filteredItems = search.items(for: filter)
        if !restoreSelection, pendingSelection != nil {
            // The previous row has not been verified yet. In particular, Return
            // must never activate an unrelated row from the partial results.
            selectedIndex = -1
            return
        }
        if filteredItems.count < Self.pageSize { loadMore() }
        var target = max(0, selectedIndex)
        if let previous = pendingSelection {
            pendingSelection = nil
            target = filteredItems.firstIndex { $0.id == previous.id }
                ?? olderMatches[filter].firstIndex(of: previous.id).map { search.count(for: filter) + $0 }
                ?? previous.index
            while target >= filteredItems.count && hasMore {
                let before = loadedOlder
                loadMore()
                if before == loadedOlder { break } // read failed
            }
        }
        selectedIndex = filteredItems.isEmpty ? 0 : min(target, filteredItems.count - 1)
    }

    func loadMore() {
        guard let database, hasMore else { return }
        let ids = olderMatches[filter].dropFirst(loadedOlder).prefix(Self.pageSize)
        do {
            filteredItems += try database.historyPage(ids)
            loadedOlder += ids.count
        } catch {
            reportError(error.localizedDescription)
        }
    }

    func moveSelection(by delta: Int) {
        guard !filteredItems.isEmpty else { return }
        pendingSelection = nil
        let next = selectedIndex + delta
        if next >= filteredItems.count { loadMore() }
        selectedIndex = min(max(next, 0), filteredItems.count - 1)
    }

    /// A context menu can outlive the result set it was opened on.
    @discardableResult
    func select(_ item: ClipItem) -> Bool {
        guard let index = filteredItems.firstIndex(where: { $0.id == item.id }) else { return false }
        pendingSelection = nil
        selectedIndex = index
        return true
    }
}
