import Foundation
import Combine

/// Одна панель терміналу: власна сесія pwsh, контекст стратегій (ЛР4) і текст рядка вводу.
/// Текст зберігається в моделі, а не у вигляді, щоб не губитися при перемиканні вкладок.
@MainActor
final class TerminalPane: ObservableObject, Identifiable {
    let id = UUID()
    let dispatcher: CommandDispatcher
    @Published var input = ""
    @Published var showsHistory = false
    /// Курсова: таблиця об'єктів від :grid, показана поверх панелі.
    @Published var grid: ObjectTable?
    /// Курсова: показувати лише команди з помилками (⇧⌘E).
    @Published var showsOnlyFailures = false
    /// Курсова: бічна панель довідки (⌘/).
    @Published var showsHelp = false
    /// Курсова: блок, до якого перейти (⌘↑ / ⌘↓); `revision` змінюється на кожен перехід.
    @Published private(set) var focusedBlock: (id: UUID, revision: Int)?

    /// Блоки, які зараз видно в панелі (з урахуванням фільтра «лише помилки»).
    var visibleBlocks: [OutputBlock] {
        guard showsOnlyFailures else { return session.blocks }
        return session.blocks.filter { !$0.isSystem && ($0.isRunning || $0.exitCode != 0) }
    }

    /// Перейти до попереднього (`-1`) або наступного (`+1`) блоку команди. `false` — далі блоків немає.
    @discardableResult
    func moveBlockFocus(by step: Int) -> Bool {
        let commands = visibleBlocks.filter { !$0.isSystem }
        guard !commands.isEmpty else { return false }
        let current = focusedBlock.flatMap { focus in commands.firstIndex { $0.id == focus.id } }
        let start = current ?? (step < 0 ? commands.count : -1)
        let target = start + step
        guard commands.indices.contains(target) else { return false }
        focusedBlock = (commands[target].id, (focusedBlock?.revision ?? 0) + 1)
        return true
    }
    @Published private(set) var isClosed = false

    var session: TerminalSession { dispatcher.session }
    /// Як створити реалізацію мосту для перемикання бекенду (ЛР7); `nil` — перемикання немає.
    let makeBackend: (@MainActor (BackendKind) -> any SessionBackend)?

    init(dispatcher: CommandDispatcher,
         makeBackend: (@MainActor (BackendKind) -> any SessionBackend)? = nil) {
        self.dispatcher = dispatcher
        self.makeBackend = makeBackend
    }

    /// Замінити бекенд сесії цієї панелі (вигляд панелі не змінюється).
    @discardableResult
    func switchBackend(to kind: BackendKind) -> Bool {
        guard let makeBackend, session.backendKind != kind, !session.isExecuting else { return false }
        return session.switchBackend(to: makeBackend(kind))
    }

    /// Замінити бекенд готовим об'єктом (ЛР9: під'єднання до наявної сесії сервера).
    @discardableResult
    func switchBackend(to backend: any SessionBackend) -> Bool {
        guard !session.isExecuting else { return false }
        return session.switchBackend(to: backend)
    }

    /// Остаточне закриття: процес pwsh завершується.
    func shutdown() {
        guard !isClosed else { return }
        isClosed = true
        dispatcher.stop()
        session.shutdown()
    }
}

/// Вкладка: одна панель або дві поруч (split).
struct WorkspaceTab: Identifiable {
    let id = UUID()
    var panes: [TerminalPane]
    var activePaneID: UUID

    init(pane: TerminalPane) {
        panes = [pane]
        activePaneID = pane.id
    }

    var activePane: TerminalPane { panes.first { $0.id == activePaneID } ?? panes[0] }
    var isSplit: Bool { panes.count > 1 }
}

/// Де стояла закрита панель — щоб команда могла повернути її на те саме місце.
enum ClosedPaneLocation {
    /// Панель була однією з двох у вкладці.
    case inTab(tabID: UUID, index: Int)
    /// Панель була єдиною — закрилась уся вкладка.
    case wholeTab(WorkspaceTab, index: Int)
}

/// Одержувач (Receiver) патерну «Команда»: вкладки й панелі одного вікна.
///
/// Модель уміє лише змінювати свою структуру (відкрити, розділити, закрити, повернути)
/// і нічого не знає про меню, кнопки чи скасування — це справа команд та ініціатора.
@MainActor
final class WorkspaceModel: ObservableObject {
    static let maxPanesPerTab = 2

    @Published private(set) var tabs: [WorkspaceTab]
    @Published private(set) var selectedTabID: UUID
    /// Папка активної панелі — для заголовка вікна.
    @Published private(set) var activeDirectory = ""

    /// Як створити нову панель у заданій папці (у тестах — сесії без pwsh).
    private let makePane: @MainActor (_ directory: String?) -> TerminalPane
    /// Приватна панель (ЛР7, `PrivateSession`); `nil` — приватних вкладок немає.
    private let makePrivatePane: (@MainActor (_ directory: String?) -> TerminalPane)?
    /// Панель з конкретним бекендом (ЛР8: вкладка zsh); `nil` — лише бекенд за замовчуванням.
    private let makeBackendPane: (@MainActor (_ directory: String?, _ backend: BackendKind) -> TerminalPane)?
    private var directoryObserver: AnyCancellable?

    init(makePane: @escaping @MainActor (_ directory: String?) -> TerminalPane,
         makePrivatePane: (@MainActor (_ directory: String?) -> TerminalPane)? = nil,
         makeBackendPane: (@MainActor (_ directory: String?, _ backend: BackendKind) -> TerminalPane)? = nil) {
        self.makePane = makePane
        self.makePrivatePane = makePrivatePane
        self.makeBackendPane = makeBackendPane
        let tab = WorkspaceTab(pane: makePane(nil))
        tabs = [tab]
        selectedTabID = tab.id
        observeActivePane()
    }

    // MARK: - Стан

    var selectedIndex: Int { tabs.firstIndex { $0.id == selectedTabID } ?? 0 }
    var selectedTab: WorkspaceTab { tabs[selectedIndex] }
    var activePane: TerminalPane { selectedTab.activePane }
    var allPanes: [TerminalPane] { tabs.flatMap(\.panes) }

    var canSplit: Bool { selectedTab.panes.count < Self.maxPanesPerTab }
    /// Останню панель вікна не закриваємо командою — для цього є закриття вікна.
    var canClosePane: Bool { allPanes.count > 1 }

    // MARK: - Вкладки

    /// Нова вкладка в папці активної панелі, одразу праворуч від поточної.
    @discardableResult
    func openTab() -> WorkspaceTab {
        let tab = WorkspaceTab(pane: makePane(activePane.session.workingDirectory))
        tabs.insert(tab, at: selectedIndex + 1)
        select(tabID: tab.id)
        return tab
    }

    var canOpenPrivateTab: Bool { makePrivatePane != nil }

    func canOpenTab(backend: BackendKind) -> Bool { makeBackendPane != nil }

    /// Нова вкладка з обраною оболонкою (ЛР8), напр. zsh поруч із PowerShell.
    @discardableResult
    func openTab(backend: BackendKind) -> WorkspaceTab? {
        guard let makeBackendPane else { return nil }
        let tab = WorkspaceTab(pane: makeBackendPane(activePane.session.workingDirectory, backend))
        tabs.insert(tab, at: selectedIndex + 1)
        select(tabID: tab.id)
        return tab
    }

    /// Приватна вкладка (ЛР7): та сама панель, але сесія не пише історію.
    @discardableResult
    func openPrivateTab() -> WorkspaceTab? {
        guard let makePrivatePane else { return nil }
        let tab = WorkspaceTab(pane: makePrivatePane(activePane.session.workingDirectory))
        tabs.insert(tab, at: selectedIndex + 1)
        select(tabID: tab.id)
        return tab
    }

    /// Прибрати вкладку з вікна (без завершення процесів). Повертає її і позицію.
    @discardableResult
    func removeTab(id: UUID) -> (tab: WorkspaceTab, index: Int)? {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let tab = tabs.remove(at: index)
        if selectedTabID == id { selectedTabID = tabs[min(index, tabs.count - 1)].id }
        observeActivePane()
        return (tab, index)
    }

    func insertTab(_ tab: WorkspaceTab, at index: Int) {
        tabs.insert(tab, at: min(max(index, 0), tabs.count))
        select(tabID: tab.id)
    }

    func select(tabID: UUID) {
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        selectedTabID = tabID
        observeActivePane()
    }

    /// Наступна (+1) або попередня (−1) вкладка по колу.
    func selectTab(offset: Int) {
        guard tabs.count > 1 else { return }
        let index = (selectedIndex + offset % tabs.count + tabs.count) % tabs.count
        select(tabID: tabs[index].id)
    }

    // MARK: - Панелі

    /// Розділити поточну вкладку: друга панель у тій самій папці стає активною.
    @discardableResult
    func split() -> TerminalPane? {
        guard canSplit else { return nil }
        // Друга половина приватної вкладки теж приватна.
        // Друга половина вкладки zsh — теж zsh (ЛР8).
        let source = activePane.session
        let pane: TerminalPane
        if source.isPrivate {
            pane = (makePrivatePane ?? makePane)(source.workingDirectory)
        } else if let makeBackendPane {
            pane = makeBackendPane(source.workingDirectory, source.backendKind)
        } else {
            pane = makePane(source.workingDirectory)
        }
        let index = selectedIndex
        tabs[index].panes.append(pane)
        tabs[index].activePaneID = pane.id
        observeActivePane()
        return pane
    }

    func activate(_ pane: TerminalPane) {
        guard let tabIndex = tabs.firstIndex(where: { $0.panes.contains { $0.id == pane.id } }) else { return }
        if tabs[tabIndex].activePaneID != pane.id { tabs[tabIndex].activePaneID = pane.id }
        if selectedTabID != tabs[tabIndex].id { selectedTabID = tabs[tabIndex].id }
        observeActivePane()
    }

    /// Фокус на іншу панель розділеної вкладки.
    func focusNextPane() {
        let tab = selectedTab
        guard tab.isSplit, let index = tab.panes.firstIndex(where: { $0.id == tab.activePaneID }) else { return }
        activate(tab.panes[(index + 1) % tab.panes.count])
    }

    /// Прибрати панель з вікна (процес не завершується — панель можна повернути).
    func removePane(id: UUID) -> ClosedPaneLocation? {
        guard canClosePane,
              let tabIndex = tabs.firstIndex(where: { $0.panes.contains { $0.id == id } }) else { return nil }
        if tabs[tabIndex].panes.count == 1 {
            guard let removed = removeTab(id: tabs[tabIndex].id) else { return nil }
            return .wholeTab(removed.tab, index: removed.index)
        }
        let paneIndex = tabs[tabIndex].panes.firstIndex { $0.id == id }!
        tabs[tabIndex].panes.remove(at: paneIndex)
        tabs[tabIndex].activePaneID = tabs[tabIndex].panes[0].id
        observeActivePane()
        return .inTab(tabID: tabs[tabIndex].id, index: paneIndex)
    }

    /// Повернути закриту панель на її місце і зробити активною.
    func restorePane(_ pane: TerminalPane, at location: ClosedPaneLocation) {
        switch location {
        case .wholeTab(let tab, let index):
            insertTab(tab, at: index)
        case .inTab(let tabID, let index):
            guard let tabIndex = tabs.firstIndex(where: { $0.id == tabID }),
                  tabs[tabIndex].panes.count < Self.maxPanesPerTab else {
                // Вкладки вже немає або в ній немає місця — повертаємо панель окремою вкладкою.
                insertTab(WorkspaceTab(pane: pane), at: selectedIndex + 1)
                return
            }
            tabs[tabIndex].panes.insert(pane, at: min(index, tabs[tabIndex].panes.count))
            tabs[tabIndex].activePaneID = pane.id
            selectedTabID = tabID
            observeActivePane()
        }
    }

    /// Закриття вікна: завершуються всі сесії.
    func shutdownAll() {
        allPanes.forEach { $0.shutdown() }
    }

    // MARK: - Заголовок

    private func observeActivePane() {
        // @Published шле нове значення ще до запису у властивість, тому беремо його з потоку.
        // Домашня папка залежить від бекенду (у пісочниці «~» — її папка), тому слухаємо обидва.
        let session = activePane.session
        directoryObserver = Publishers.CombineLatest(session.$workingDirectory, session.$backendKind)
            .map { [unowned session] directory, _ in
                TerminalSession.abbreviate(directory, home: session.backend.homeDirectory)
            }
            .removeDuplicates()
            .sink { [weak self] directory in self?.activeDirectory = directory }
    }
}
