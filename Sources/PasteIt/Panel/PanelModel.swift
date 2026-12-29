import AppKit
import PasteItCore
import Combine

/// View model for the floating panel: filters, the loaded entries, the selection and
/// every action the panel can perform.
@MainActor
final class PanelModel: ObservableObject {
    private weak var controller: AppController?
    let store: ClipStore
    let settings: AppSettings

    nonisolated static let pageSize = 200

    // MARK: - Filters

    @Published var list: PanelList = .history {
        didSet {
            guard list != oldValue, !suppressReload else { return }
            if !searchText.isEmpty { searchText = "" } else { reload() }
        }
    }
    @Published var searchText = "" {
        didSet { if searchText != oldValue, !suppressReload { reload() } }
    }
    @Published var kindFilter: ClipKind? {
        didSet { if kindFilter != oldValue, !suppressReload { reload() } }
    }
    @Published var sourceFilter: String? {
        didSet { if sourceFilter != oldValue, !suppressReload { reload() } }
    }
    @Published var dateFilter: DateFilter = .any {
        didSet { if dateFilter != oldValue, !suppressReload { reload() } }
    }

    // MARK: - Loaded content

    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var pinboards: [Pinboard] = []
    @Published private(set) var sources: [ClipSource] = []
    @Published private(set) var stackCount = 0
    @Published private(set) var hasMore = false
    @Published private(set) var isLoading = false
    /// Edge length of the square cards, chosen by the panel to fit the screen.
    @Published var cardSize: CGFloat = 236
    private var generation = 0
    private var suppressReload = false
    private var toastTimer: Timer?
    private var shareAnchor: NSWindow?
    /// Whether the panel is on screen for the user. False again as soon as it starts to
    /// hide, even though it stays the key window until the animation is over.
    private(set) var isPresented = false

    // MARK: - Selection

    @Published var currentID: Int64?
    @Published var selectedIDs: Set<Int64> = []

    // MARK: - Transient UI state

    @Published var toast: String?
    @Published var editor: EditorRequest?
    /// The text currently in the editor, so shortcuts outside the view can save it.
    @Published var editorDraft = ""
    @Published var namePrompt: NamePrompt?
    @Published var confirmation: ConfirmationRequest?
    /// Bumped to ask the view to move keyboard focus into the search field.
    @Published var searchFocusToken = 0

    struct EditorRequest: Identifiable {
        let id = UUID()
        /// nil creates a new entry.
        var itemID: Int64?
        var pinboardID: Int64?
    }

    struct NamePrompt: Identifiable {
        let id = UUID()
        /// nil creates a new pinboard.
        var boardID: Int64?
        var name: String
    }

    struct ConfirmationRequest: Identifiable {
        let id = UUID()
        var message: String
        var confirmTitle: String
        var isDestructive: Bool
        var action: () -> Void
    }

    init(controller: AppController) {
        self.controller = controller
        store = controller.store
        settings = controller.settings
    }

    // MARK: - Derived state

    var current: ClipItem? {
        currentID.flatMap { id in items.first { $0.id == id } }
    }

    /// Selected entries in list order; falls back to the current entry.
    var selection: [ClipItem] {
        let picked = items.filter { selectedIDs.contains($0.id) }
        if picked.isEmpty { return current.map { [$0] } ?? [] }
        return picked
    }

    var isShowingOverlay: Bool { editor != nil || namePrompt != nil || confirmation != nil }

    var currentPinboard: Pinboard? {
        guard case .pinboard(let id) = list else { return nil }
        return pinboards.first { $0.id == id }
    }

    var primaryActionTitle: String {
        settings.pasteDestination == .activeApp ? L("action.paste") : L("action.copy")
    }

    var canEditCurrent: Bool { current?.kind.isTextual ?? false }

    private var selectedPinboardID: Int64? {
        if case .pinboard(let id) = list { return id }
        return nil
    }

    private var query: ClipQuery {
        ClipQuery(
            search: searchText,
            kind: kindFilter,
            pinboardID: selectedPinboardID,
            sourceBundleID: sourceFilter,
            minDate: dateFilter.cutoff()
        )
    }

    // MARK: - Presentation

    /// Called just before the panel is shown for `target`.
    func prepare(list target: PanelList) {
        isPresented = true
        editor = nil
        namePrompt = nil
        confirmation = nil
        toast = nil
        suppressReload = true
        list = target
        searchText = ""
        suppressReload = false
        reload(resetSelection: true)
    }

    func didHide() {
        isPresented = false
    }

    /// Esc: dismiss an overlay first, otherwise close the panel.
    func escape() {
        if isShowingOverlay {
            editor = nil
            namePrompt = nil
            confirmation = nil
        } else {
            controller?.closePanel()
        }
    }

    func historyDidChange() {
        if isPresented {
            reload()
        }
    }

    func showToast(_ message: String) {
        toast = message
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.toast = nil }
        }
    }

    func focusSearch(with character: Character? = nil) {
        if let character {
            searchText = String(character)
        }
        searchFocusToken += 1
    }

    // MARK: - Loading

    /// Reloads the first page. With `resetSelection` the first entry becomes current;
    /// otherwise the selection follows the same entries, or the same position if they vanished.
    func reload(resetSelection: Bool = false) {
        generation += 1
        let ticket = generation
        let query = query
        let isStack = list == .stack
        let previous = resetSelection ? [] : items.map(\.id)
        let previousCurrent = resetSelection ? nil : currentID
        let previousSelection = resetSelection ? [] : selectedIDs
        isLoading = true

        Task.detached(priority: .userInitiated) { [store] in
            let page = try? (isStack ? store.stackItems() : store.fetchPage(query, limit: PanelModel.pageSize, offset: 0))
            let boards = try? store.pinboards()
            let apps = try? store.sources()
            let count = (try? store.stackCount()) ?? 0
            await MainActor.run {
                guard ticket == self.generation else { return }
                self.items = page ?? []
                self.hasMore = !isStack && self.items.count == PanelModel.pageSize
                self.pinboards = boards ?? []
                self.sources = apps ?? []
                self.stackCount = count
                self.isLoading = false
                self.reconcileSelection(previous: previous, previousCurrent: previousCurrent, previousSelection: previousSelection)
            }
        }
    }

    func loadMore() {
        guard hasMore, !isLoading, list != .stack else { return }
        let query = query
        let offset = items.count
        isLoading = true
        Task.detached(priority: .userInitiated) { [store] in
            let page = try? store.fetchPage(query, limit: PanelModel.pageSize, offset: offset)
            await MainActor.run {
                self.isLoading = false
                guard query == self.query, let page, !page.isEmpty else {
                    if query == self.query { self.hasMore = false }
                    return
                }
                let known = Set(self.items.map(\.id))
                self.items += page.filter { !known.contains($0.id) }
                self.hasMore = page.count == PanelModel.pageSize
            }
        }
    }

    private func reconcileSelection(previous: [Int64], previousCurrent: Int64?, previousSelection: Set<Int64>) {
        let ids = Set(items.map(\.id))
        if let current = previousCurrent, ids.contains(current) {
            selectedIDs = previousSelection.intersection(ids).union([current])
            return
        }
        if let current = previousCurrent, let index = previous.firstIndex(of: current), index < items.count {
            currentID = items[index].id
            selectedIDs = [items[index].id]
        } else {
            currentID = items.first?.id
            selectedIDs = currentID.map { [$0] } ?? []
        }
    }

    // MARK: - Navigation

    enum MoveDirection {
        case left, right, up, down
    }

    func move(_ direction: MoveDirection, extend: Bool) {
        guard !items.isEmpty else { return }
        if currentID == nil || !items.contains(where: { $0.id == currentID }) {
            currentID = items[0].id
            selectedIDs = [items[0].id]
            return
        }
        // One row of cards: ↑ and ↓ behave like ← and →.
        let currentIndex = items.firstIndex { $0.id == currentID } ?? 0
        let index: Int
        switch direction {
        case .left, .up: index = max(0, currentIndex - 1)
        case .right, .down: index = min(items.count - 1, currentIndex + 1)
        }
        guard index != currentIndex else { return }
        let id = items[index].id
        currentID = id
        if extend {
            selectedIDs.insert(id)
        } else {
            selectedIDs = [id]
        }
        if index >= items.count - 3 {
            loadMore()
        }
    }

    /// ⌘N: selects the Nth card in the row and runs the primary action on it.
    func pasteItem(at index: Int) {
        guard items.indices.contains(index) else { return }
        click(items[index], extend: false)
        primaryAction()
    }

    /// History, the stack, then every pinboard, in tab order.
    private var orderedLists: [PanelList] {
        [.history, .stack] + pinboards.map { .pinboard($0.id) }
    }

    /// Cycles through history, the stack and the pinboards.
    func showAdjacentList(offset: Int) {
        let lists = orderedLists
        guard let index = lists.firstIndex(of: list) else { return }
        let next = (index + offset + lists.count) % lists.count
        prepare(list: lists[next])
    }

    func selectSource(_ source: ClipSource?) {
        sourceFilter = source?.bundleID
    }

    var hasFilters: Bool {
        kindFilter != nil || sourceFilter != nil || dateFilter != .any
    }

    func clearFilters() {
        kindFilter = nil
        sourceFilter = nil
        dateFilter = .any
    }

    func click(_ item: ClipItem, extend: Bool) {
        currentID = item.id
        if extend {
            if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
        } else {
            selectedIDs = [item.id]
        }
    }

    func selectAll() {
        selectedIDs = Set(items.map(\.id))
    }

    // MARK: - Delivering

    func primaryAction() { deliver(selection, plainText: false, paste: true) }
    func copySelection() { deliver(selection, plainText: false, paste: false) }
    func pasteAsPlainText() { deliver(selection, plainText: true, paste: true) }

    private func deliver(_ items: [ClipItem], plainText: Bool, paste: Bool) {
        guard !items.isEmpty else { return }
        let ids = items.map(\.id)
        // Pasting from the stack consumes the entries, oldest first.
        let consumesStack = list == .stack && paste
        Task.detached(priority: .userInitiated) { [store] in
            let full = (try? store.fullItems(ids: ids)) ?? []
            if consumesStack { try? store.removeFromStack(itemIDs: ids) }
            await MainActor.run {
                self.controller?.deliver(full, plainText: plainText, paste: paste)
                if consumesStack { self.controller?.historyDidChange() }
            }
        }
    }

    // MARK: - Deleting

    func deleteSelection() {
        let ids = selection.map(\.id)
        guard !ids.isEmpty else { return }
        if ids.count > 1 {
            confirmation = ConfirmationRequest(
                message: LF("panel.confirm.deleteMany", ids.count),
                confirmTitle: L("action.delete"),
                isDestructive: true
            ) { [weak self] in
                self?.performDelete(ids: ids)
            }
        } else {
            performDelete(ids: ids)
        }
    }

    func delete(_ item: ClipItem) {
        performDelete(ids: [item.id])
    }

    private func performDelete(ids: [Int64]) {
        Task.detached(priority: .userInitiated) { [store] in
            try? store.delete(ids: ids)
            await MainActor.run { self.controller?.historyDidChange() }
        }
    }

    // MARK: - Editing

    func editCurrent() {
        guard let item = current, item.kind.isTextual else { return }
        editorDraft = item.text
        editor = EditorRequest(itemID: item.id, pinboardID: nil)
    }

    func createNewItem() {
        editorDraft = ""
        editor = EditorRequest(itemID: nil, pinboardID: currentPinboard?.id)
    }

    func saveEditor() {
        let text = editorDraft
        guard let request = editor, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        editor = nil
        Task.detached(priority: .userInitiated) { [store] in
            if let id = request.itemID {
                try? store.updateText(id: id, text: text)
            } else {
                _ = try? store.createTextItem(text, pinboardID: request.pinboardID)
            }
            await MainActor.run {
                self.controller?.historyDidChange()
                self.showToast(L("panel.toast.saved"))
            }
        }
    }

    // MARK: - Pinboards

    func pin(_ items: [ClipItem]? = nil, to boardID: Int64) {
        let ids = (items ?? selection).map(\.id)
        guard !ids.isEmpty else { return }
        Task.detached(priority: .userInitiated) { [store] in
            try? store.pin(itemIDs: ids, to: boardID)
            await MainActor.run {
                self.controller?.historyDidChange()
                self.showToast(L("panel.toast.pinned"))
            }
        }
    }

    func unpin(_ items: [ClipItem]? = nil) {
        let ids = (items ?? selection).map(\.id)
        guard !ids.isEmpty else { return }
        Task.detached(priority: .userInitiated) { [store] in
            try? store.unpin(itemIDs: ids)
            await MainActor.run {
                self.controller?.historyDidChange()
                self.showToast(L("panel.toast.unpinned"))
            }
        }
    }

    func beginCreatePinboard() {
        namePrompt = NamePrompt(boardID: nil, name: "")
    }

    func beginRename(_ board: Pinboard) {
        namePrompt = NamePrompt(boardID: board.id, name: board.name)
    }

    func confirmNamePrompt(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let prompt = namePrompt else { return }
        namePrompt = nil
        Task.detached(priority: .userInitiated) { [store] in
            if let id = prompt.boardID {
                try? store.renamePinboard(id: id, name: trimmed)
            } else {
                _ = try? store.createPinboard(name: trimmed)
            }
            await MainActor.run { self.controller?.historyDidChange() }
        }
    }

    func confirmDeletePinboard(_ board: Pinboard) {
        confirmation = ConfirmationRequest(
            message: LF("panel.confirm.deletePinboard", board.name),
            confirmTitle: L("action.delete"),
            isDestructive: true
        ) { [weak self] in
            guard let self else { return }
            let boardID = board.id
            Task.detached(priority: .userInitiated) { [store] in
                try? store.deletePinboard(id: boardID)
                await MainActor.run {
                    if case .pinboard(boardID) = self.list { self.list = .history }
                    self.controller?.historyDidChange()
                }
            }
        }
    }

    // MARK: - Paste Stack

    func addToStack(_ items: [ClipItem]? = nil) {
        let ids = (items ?? selection).map(\.id)
        guard !ids.isEmpty else { return }
        Task.detached(priority: .userInitiated) { [store] in
            try? store.pushToStack(itemIDs: ids)
            await MainActor.run {
                self.controller?.historyDidChange()
                self.showToast(L("panel.toast.addedToStack"))
            }
        }
    }

    func removeFromStack(_ items: [ClipItem]? = nil) {
        let ids = (items ?? selection).map(\.id)
        guard !ids.isEmpty else { return }
        Task.detached(priority: .userInitiated) { [store] in
            try? store.removeFromStack(itemIDs: ids)
            await MainActor.run { self.controller?.historyDidChange() }
        }
    }

    func pasteAllFromStack() {
        let all = items
        guard !all.isEmpty else { return }
        Task.detached(priority: .userInitiated) { [store] in
            try? store.clearStack()
            await MainActor.run {
                self.controller?.historyDidChange()
                self.deliver(all, plainText: false, paste: true)
            }
        }
    }

    func reverseStack() {
        let reversed = items.reversed().map(\.id)
        guard !reversed.isEmpty else { return }
        Task.detached(priority: .userInitiated) { [store] in
            try? store.setStack(itemIDs: reversed)
            await MainActor.run { self.controller?.historyDidChange() }
        }
    }

    func clearStack() {
        Task.detached(priority: .userInitiated) { [store] in
            try? store.clearStack()
            await MainActor.run { self.controller?.historyDidChange() }
        }
    }

    // MARK: - Opening & sharing

    func canOpen(_ item: ClipItem) -> Bool {
        item.kind == .link || item.kind == .file || item.kind == .image
    }

    var canOpenCurrent: Bool { current.map(canOpen) ?? false }

    func openCurrent() {
        guard let current else { return }
        open(current)
    }

    func open(_ item: ClipItem) {
        switch item.kind {
        case .link:
            if let link = item.link, let url = URL(string: link) { NSWorkspace.shared.open(url) }
        case .file:
            for path in item.filePaths where FileManager.default.fileExists(atPath: path) {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            }
        case .image:
            if let url = store.imageURL(for: item) { NSWorkspace.shared.open(url) }
        case .text, .richText, .color:
            controller?.openQuickLook(for: item)
        }
        controller?.closePanel()
    }

    func revealInFinder(_ item: ClipItem) {
        let urls: [URL]
        switch item.kind {
        case .file:
            urls = item.filePaths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        case .image:
            urls = store.imageURL(for: item).map { [$0] } ?? []
        default:
            return
        }
        guard !urls.isEmpty else { return }
        controller?.closePanel()
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyHex(_ item: ClipItem) {
        deliver([item], plainText: true, paste: false)
    }

    func copyAsPlainText() {
        deliver(selection, plainText: true, paste: false)
    }

    func quickLookCurrent() {
        guard let current else { return }
        quickLook(current)
    }

    func quickLook(_ item: ClipItem) {
        controller?.openQuickLook(for: item)
    }

    // MARK: - Pause & settings

    var isPaused: Bool { settings.isPaused }

    func togglePause() {
        if settings.isPaused {
            controller?.resume()
        } else {
            controller?.pause(for: .untilResumed)
        }
    }

    func openSettings() {
        controller?.closePanel()
        controller?.openSettings()
    }

    func pause(for duration: PauseDuration) {
        controller?.pause(for: duration)
    }

    func resume() {
        controller?.resume()
    }

    func showAbout() {
        controller?.showAbout()
    }

    /// Asks before wiping the history; pinned and queued entries are kept.
    func confirmEraseHistory() {
        confirmation = ConfirmationRequest(
            message: L("panel.confirm.eraseHistory"),
            confirmTitle: L("action.erase"),
            isDestructive: true
        ) { [weak self] in
            self?.controller?.eraseHistory()
        }
    }

    func quit() {
        NSApp.terminate(nil)
    }

    /// Text entries are shared as strings, files and images as the files themselves.
    func share(_ item: ClipItem) {
        controller?.closePanel()
        NSApp.activate(ignoringOtherApps: true)

        // The sharing picker is a popover and needs a view to anchor to; the panel is
        // hidden by now, so give it a one-point window in the middle of the screen.
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 100, height: 100)
        let anchorWindow = NSWindow(
            contentRect: NSRect(x: screen.midX, y: screen.midY, width: 1, height: 1),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        anchorWindow.isOpaque = false
        anchorWindow.backgroundColor = .clear
        anchorWindow.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        anchorWindow.orderFrontRegardless()
        shareAnchor = anchorWindow

        let items: [Any]
        switch item.kind {
        case .file:
            items = item.filePaths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        case .image:
            items = store.imageURL(for: item).map { [$0] } ?? [item.text]
        case .text, .richText, .link, .color:
            items = [item.text]
        }
        guard !items.isEmpty, let anchor = anchorWindow.contentView else { return }
        NSSharingServicePicker(items: items).show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
}
