import AppKit
import PasteItCore
import SwiftUI

enum PanelLayout {
    /// A long bar docked at the bottom of the screen, a small margin in from each side.
    static let panelMargin: CGFloat = 10
    static let panelBottomGap: CGFloat = 8
    static let panelCornerRadius: CGFloat = 18
    static let toolbarHeight: CGFloat = 56

    static let cardSize: CGFloat = 236
    static let cardCornerRadius: CGFloat = 14
    static let cardHeaderHeight: CGFloat = 48
    static let cardFooterHeight: CGFloat = 30
    static let cardSpacing: CGFloat = 16
    /// Room between a card and its selection outline.
    static let selectionGap: CGFloat = 4

    /// Cards shrink a little on short screens so the bar never dominates the display.
    static func fittedCardSize(forScreenHeight height: CGFloat) -> CGFloat {
        min(cardSize, max(170, (height * 0.22).rounded()))
    }

    static func panelHeight(cardSize: CGFloat) -> CGFloat {
        toolbarHeight + cardSize + selectionGap * 2 + 14
    }
}

/// Dot colors for pinboard tabs, indexed by `Pinboard.colorIndex`.
/// Keep in step with `Pinboard.colorCount` in PasteItCore.
enum PinboardPalette {
    static let colors: [Color] = [
        Color(red: 0.19, green: 0.82, blue: 0.35), // green
        Color(red: 0.04, green: 0.66, blue: 1.00),  // blue
        Color(red: 1.00, green: 0.62, blue: 0.04),  // orange
        Color(red: 1.00, green: 0.27, blue: 0.23),  // red
        Color(red: 0.75, green: 0.35, blue: 0.95),  // purple
        Color(red: 1.00, green: 0.22, blue: 0.37),  // pink
        Color(red: 0.25, green: 0.78, blue: 0.88),  // teal
        Color(red: 0.56, green: 0.56, blue: 0.58),  // gray
    ]

    static func color(_ index: Int) -> Color {
        colors[((index % colors.count) + colors.count) % colors.count]
    }
}

/// Exposes the store to leaf views (for image thumbnails) without threading it through.
private struct ClipStoreKey: EnvironmentKey {
    static let defaultValue: ClipStore? = nil
}

extension EnvironmentValues {
    var clipStore: ClipStore? {
        get { self[ClipStoreKey.self] }
        set { self[ClipStoreKey.self] = newValue }
    }
}

/// Keyboard shortcuts are handled by `PanelController`; this view only draws.
@MainActor
struct PanelRootView: View {
    @ObservedObject var model: PanelModel
    @FocusState private var isSearchFocused: Bool
    /// Set when a search is requested; cleared again once the field loses focus empty.
    @State private var isSearchRequested = false

    private var isSearchActive: Bool {
        isSearchRequested || !model.searchText.isEmpty
    }

    var body: some View {
        Group {
            if model.editor != nil {
                TextEditorView(model: model)
            } else {
                VStack(spacing: 0) {
                    PanelToolbar(model: model, isSearchFocused: $isSearchFocused, isSearchActive: isSearchActive)
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                    browser
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: PanelLayout.panelCornerRadius, style: .continuous))
        .background { PanelChrome() }
        .overlay { toast }
        .overlay { dialogOverlay }
        .animation(.easeOut(duration: 0.15), value: model.isShowingOverlay)
        .animation(.easeInOut(duration: 0.15), value: model.toast)
        .onChange(of: model.searchFocusToken) { _ in
            // Enable the field in this update; it only accepts focus on the next turn
            // of the run loop.
            isSearchRequested = true
            DispatchQueue.main.async { isSearchFocused = true }
        }
        .onChange(of: isSearchFocused) { focused in
            if !focused, model.searchText.isEmpty { isSearchRequested = false }
        }
        .environment(\.clipStore, model.store)
        .environmentObject(model.settings)
    }

    // MARK: - Browser

    @ViewBuilder
    private var browser: some View {
        if model.items.isEmpty {
            emptyState
        } else {
            cardRow
        }
    }

    private var isFiltering: Bool {
        !model.searchText.isEmpty || model.kindFilter != nil || model.sourceFilter != nil || model.dateFilter != .any
    }

    private var emptyState: some View {
        let title = L(isFiltering ? "panel.empty.noResults" : emptyTitleKey)
        let hint = Text(LocalizedStringKey(isFiltering ? "panel.empty.noResultsHint" : emptyHintKey))
        let symbol = isFiltering ? "magnifyingglass" : (model.list == .stack ? "square.stack.3d.up" : "list.clipboard")
        return UnavailableView(title: title, systemImage: symbol, description: hint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitleKey: String {
        switch model.list {
        case .history: "panel.empty.history"
        case .stack: "panel.empty.stack"
        case .pinboard: "panel.empty.pinboard"
        }
    }

    private var emptyHintKey: String {
        switch model.list {
        case .history: "panel.empty.historyHint"
        case .stack: "panel.empty.stackHint"
        case .pinboard: "panel.empty.pinboardHint"
        }
    }

    private var cardRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: PanelLayout.cardSpacing) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { entry in
                        CardCell(item: entry.element, index: entry.offset, model: model).id(entry.element.id)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
            }
            // Without an anchor this scrolls just far enough to reveal the selection.
            .onChange(of: model.currentID) { id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
    }

    // MARK: - Overlays (kept inside the panel so keyboard focus never leaves it)

    @ViewBuilder
    private var toast: some View {
        if let toast = model.toast {
            Text(toast)
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background { Capsule().fill(.regularMaterial) }
                .overlay { Capsule().strokeBorder(Color.primary.opacity(0.12)) }
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var dialogOverlay: some View {
        ZStack {
            // The editor takes the place of the panel's content, so only the two dialog
            // cards dim what is under them; over the editor the material hid it entirely.
            if model.namePrompt != nil || model.confirmation != nil {
                Rectangle().fill(.ultraThinMaterial)
            }
            if model.namePrompt != nil {
                NamePromptCard(model: model).cardStyle()
            }
            if let confirmation = model.confirmation {
                ConfirmationCard(request: confirmation, cancel: { model.confirmation = nil }).cardStyle()
            }
        }
    }
}

/// What the panel shows when the list is empty: a symbol, a title and a line of help,
/// centered. This is what `ContentUnavailableView` draws, which needs macOS 14.
private struct UnavailableView: View {
    var title: String
    var systemImage: String
    var description: Text

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
                .padding(.bottom, 6)
            Text(title)
                .font(.title2.weight(.semibold))
            description
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PanelChrome: View {
    var body: some View {
        RoundedRectangle(cornerRadius: PanelLayout.panelCornerRadius, style: .continuous)
            .fill(.regularMaterial)
            .overlay {
                RoundedRectangle(cornerRadius: PanelLayout.panelCornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            }
    }
}

private extension View {
    func cardStyle() -> some View {
        padding(20)
            .background { RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)) }
            .shadow(radius: 16)
    }
}

// MARK: - Toolbar

@MainActor
private struct PanelToolbar: View {
    @ObservedObject var model: PanelModel
    var isSearchFocused: FocusState<Bool>.Binding
    /// The search field stands in for the board tabs while it is in use.
    var isSearchActive: Bool

    var body: some View {
        HStack(spacing: 12) {
            // Always in the hierarchy, collapsed and disabled while idle, so a focus
            // request always lands on a view that exists. Being disabled keeps AppKit
            // from making it first responder as soon as the panel becomes key.
            SearchField(model: model, isFocused: isSearchFocused)
                .frame(width: isSearchActive ? 300 : 0)
                .clipped()
                .opacity(isSearchActive ? 1 : 0)
                .disabled(!isSearchActive)
            if !isSearchActive {
                Button { model.focusSearch() } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 15))
                }
                .buttonStyle(.borderless)
                .help(L("panel.search.placeholder"))
                BoardTabs(model: model)
            }
            Spacer(minLength: 0)
            if model.list == .stack {
                StackControls(model: model)
            } else if model.selection.count > 1 {
                Text(LF("panel.selectedCount", model.selection.count))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            FilterMenu(model: model)
            MoreMenu(model: model)
        }
        .padding(.horizontal, 16)
        .frame(height: PanelLayout.toolbarHeight)
        .controlSize(.small)
    }
}

@MainActor
private struct SearchField: View {
    @ObservedObject var model: PanelModel
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("panel.search.placeholder", text: $model.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(isFocused)
                .onSubmit { model.primaryAction() }
            if !model.searchText.isEmpty {
                Button { model.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L("action.clear"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background { RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)) }
    }
}

@MainActor
private struct BoardTabs: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                BoardTab(
                    title: L("panel.list.history"), systemImage: "list.clipboard", tint: nil, count: nil,
                    isSelected: model.list == .history
                ) {
                    model.prepare(list: .history)
                }
                BoardTab(
                    title: L("panel.list.stack"), systemImage: "square.stack.3d.up", tint: nil, count: model.stackCount,
                    isSelected: model.list == .stack
                ) {
                    model.prepare(list: .stack)
                }
                ForEach(model.pinboards) { board in
                    BoardTab(
                        title: board.name, systemImage: nil, tint: PinboardPalette.color(board.colorIndex), count: nil,
                        isSelected: model.list == .pinboard(board.id)
                    ) {
                        model.prepare(list: .pinboard(board.id))
                    }
                    .contextMenu {
                        Button("action.rename") { model.beginRename(board) }
                        Button("action.delete", role: .destructive) { model.confirmDeletePinboard(board) }
                    }
                }
                Button { model.beginCreatePinboard() } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help(L("action.newPinboard"))
            }
        }
    }
}

private struct BoardTab: View {
    var title: String
    var systemImage: String?
    var tint: Color?
    var count: Int?
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let tint {
                    Circle().fill(tint).frame(width: 8, height: 8)
                } else if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background { Capsule().fill(isSelected ? Color.primary.opacity(0.14) : Color.clear) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

@MainActor
private struct FilterMenu: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        Menu {
            Section("panel.filter.kind") {
                kindItems
            }
            Section("panel.filter.app") {
                appItems
            }
            Section("panel.filter.date") {
                dateItems
            }
            Divider()
            Button("panel.filter.clear") { model.clearFilters() }
                .disabled(!model.hasFilters)
        } label: {
            Image(systemName: model.hasFilters
                ? "line.3.horizontal.decrease.circle.fill"
                : "line.3.horizontal.decrease.circle")
            .font(.system(size: 14))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("panel.filter.title"))
    }

    @ViewBuilder
    private var kindItems: some View {
        Button { model.kindFilter = nil } label: {
            if model.kindFilter == nil {
                Label(LocalizedStringKey("panel.filter.allKinds"), systemImage: "checkmark")
            } else {
                Text(LocalizedStringKey("panel.filter.allKinds"))
            }
        }
        ForEach(ClipKind.allCases) { kind in
            Button { model.kindFilter = kind } label: {
                if model.kindFilter == kind {
                    Label(LocalizedStringKey(kind.localizationKey), systemImage: "checkmark")
                } else {
                    Text(LocalizedStringKey(kind.localizationKey))
                }
            }
        }
    }

    @ViewBuilder
    private var appItems: some View {
        Button { model.selectSource(nil) } label: {
            if model.sourceFilter == nil {
                Label(LocalizedStringKey("panel.filter.allApps"), systemImage: "checkmark")
            } else {
                Text(LocalizedStringKey("panel.filter.allApps"))
            }
        }
        ForEach(model.sources) { source in
            Button { model.selectSource(source) } label: {
                if model.sourceFilter == source.bundleID {
                    Label(source.name, systemImage: "checkmark")
                } else {
                    Text(source.name)
                }
            }
        }
    }

    @ViewBuilder
    private var dateItems: some View {
        ForEach(DateFilter.allCases) { filter in
            Button { model.dateFilter = filter } label: {
                if model.dateFilter == filter {
                    Label(LocalizedStringKey(filter.localizationKey), systemImage: "checkmark")
                } else {
                    Text(LocalizedStringKey(filter.localizationKey))
                }
            }
        }
    }
}

@MainActor
private struct MoreMenu: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        Menu {
            Button("action.newTextItem") { model.createNewItem() }
                .keyboardShortcut("n", modifiers: .command)
            Divider()
            Button("menu.settings") { model.openSettings() }
                .keyboardShortcut(",", modifiers: .command)
            Divider()
            pauseItems
            if model.list == .history {
                Divider()
                Button("settings.eraseHistory", role: .destructive) { model.confirmEraseHistory() }
            }
            Divider()
            Button("menu.about") { model.showAbout() }
            Button("menu.quit", role: .destructive) { model.quit() }
                .keyboardShortcut("q", modifiers: .command)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("action.more"))
    }

    @ViewBuilder
    private var pauseItems: some View {
        if model.isPaused {
            Button("menu.resume") { model.resume() }
        } else {
            Menu("menu.pause") {
                ForEach(PauseDuration.allCases) { duration in
                    Button(L(duration.localizationKey)) { model.pause(for: duration) }
                }
            }
        }
    }
}

@MainActor
private struct StackControls: View {
    @ObservedObject var model: PanelModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 10) {
            Toggle("stack.auto", isOn: $settings.stackModeEnabled)
                .controlSize(.small)
                .help(L("stack.auto.hint"))
            Button("stack.pasteAll") { model.pasteAllFromStack() }.disabled(model.items.isEmpty)
            Button("stack.reverse") { model.reverseStack() }.disabled(model.items.count < 2)
            Button("stack.clear", role: .destructive) { model.clearStack() }.disabled(model.items.isEmpty)
        }
    }
}

// MARK: - Inline editor

@MainActor
private struct TextEditorView: View {
    @ObservedObject var model: PanelModel
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(editorTitle, systemImage: "square.and.pencil").font(.headline)
                Spacer()
                Text(LF("editor.characterCount", model.editorDraft.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $model.editorDraft)
                .font(.system(.body, design: .monospaced))
                .padding(6)
                .background { RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)) }
                .focused($isFocused)
            HStack {
                Text("editor.saveHint").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("action.cancel") { model.escape() }.keyboardShortcut(.cancelAction)
                Button("action.save") { model.saveEditor() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.editorDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .onAppear { isFocused = true }
    }

    private var editorTitle: String {
        model.editor?.itemID == nil ? L("editor.newTitle") : L("editor.editTitle")
    }
}

@MainActor
private struct NamePromptCard: View {
    @ObservedObject var model: PanelModel
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LocalizedStringKey(model.namePrompt?.boardID == nil ? "action.newPinboard" : "action.rename"))
                .font(.headline)
            TextField("pinboard.namePlaceholder", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit { submit() }
            HStack {
                Spacer()
                Button("action.cancel") { model.namePrompt = nil }.keyboardShortcut(.cancelAction)
                Button("action.ok") { submit() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .frame(width: 300)
        .onAppear {
            draft = model.namePrompt?.name ?? ""
            isFocused = true
        }
    }

    private func submit() { model.confirmNamePrompt(draft) }
}

private struct ConfirmationCard: View {
    let request: PanelModel.ConfirmationRequest
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(request.message).textSelection(.enabled)
            HStack {
                Spacer()
                Button("action.cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(role: request.isDestructive ? .destructive : nil) {
                    cancel()
                    request.action()
                } label: {
                    Text(request.confirmTitle)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 340)
    }
}
