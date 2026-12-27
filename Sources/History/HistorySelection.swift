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
    private(set) var searchTask: Task<Void, Never>?
    var isSearching: Bool { searchTask != nil }
    var hasMore: Bool { loadedOlder < olderMatches[filter].count }

    /// The first page stays ready for the quick panel and immediate search.
    private(set) var items: [ClipItem] = []
    private var search = HistorySearch()
    var searchText: String = "" {
        didSet { if searchText != oldValue { rebuildFiltered() } }
    }
    var filter: ClipFilter = .all {
        didSet { if filter != oldValue { applyFilter() } }
    }
    private(set) var filteredItems: [ClipItem] = []
    private(set) var selectedIndex: Int = 0

    var selectedItem: ClipItem? {
        filteredItems.indices.contains(selectedIndex) ? filteredItems[selectedIndex] : nil
    }

    init(reportError: @escaping (String) -> Void = { _ in }) {
        self.reportError = reportError
    }

    func replaceItems(_ rows: [ClipItem], older: HistoryIndex = HistoryIndex(), database: Database? = nil) {
        self.database = database
        self.older = older
        items = rows
        rebuildFiltered()
    }

    func reset() {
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
        applyFilter()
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
            reportError(error.localizedDescription)
        }
    }

    private func applyFilter() {
        loadedOlder = 0
        filteredItems = search.items(for: filter)
        if filteredItems.count < Self.pageSize { loadMore() }
        // Keep the selection on a valid row.
        selectedIndex = filteredItems.isEmpty ? 0 : min(selectedIndex, filteredItems.count - 1)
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
        let next = selectedIndex + delta
        if next >= filteredItems.count { loadMore() }
        selectedIndex = min(max(next, 0), filteredItems.count - 1)
    }

    /// Move the selection to a specific row (main window list clicks).
    func select(_ item: ClipItem) {
        guard let index = filteredItems.firstIndex(where: { $0.id == item.id }) else { return }
        selectedIndex = index
    }
}
