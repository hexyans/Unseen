import Observation

@MainActor
@Observable
final class HistorySelection {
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

    func replaceItems(_ rows: [ClipItem]) {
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
        search.count(for: filter)
    }

    private func rebuildFiltered() {
        search = HistorySearch(items: items, query: searchText)
        applyFilter()
    }

    private func applyFilter() {
        filteredItems = search.items(for: filter)
        // Keep the selection on a valid row.
        selectedIndex = filteredItems.isEmpty ? 0 : min(selectedIndex, filteredItems.count - 1)
    }

    func moveSelection(by delta: Int) {
        guard !filteredItems.isEmpty else { return }
        let next = selectedIndex + delta
        selectedIndex = min(max(next, 0), filteredItems.count - 1)
    }

    /// Move the selection to a specific row (main window list clicks).
    func select(_ item: ClipItem) {
        guard let index = filteredItems.firstIndex(where: { $0.id == item.id }) else { return }
        selectedIndex = index
    }
}
