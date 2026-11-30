import SwiftUI
import PoshTermShared

/// Перемикач оболонки активної панелі вгорі вікна: PowerShell ↔ zsh (звичайний термінал macOS).
/// Вибір іде через `SwitchBackendCommand` (ЛР5/ЛР7), тож його видно в журналі і можна скасувати ⌥⌘Z.
/// Якщо панель працює на сервері (ЛР9), перемикач змінює оболонку там само — на сервері.
struct ShellPicker: View {
    let center: CommandCenter
    let pane: TerminalPane
    @ObservedObject var session: TerminalSession
    let powerShellFallback: BackendKind
    @ObservedObject var language = LanguageStore.shared

    var body: some View {
        Picker(L("Оболонка"), selection: Binding(
            get: { session.dialect },
            set: { dialect in
                let target = session.backendKind.switching(to: dialect, powerShellFallback: powerShellFallback)
                if target != session.backendKind { center.perform(SwitchBackendCommand(target, pane: pane)) }
            })) {
            Text("PowerShell").tag(ShellDialect.powershell)
            Text(L("Термінал")).tag(ShellDialect.zsh)
        }
        .pickerStyle(.segmented)
        .disabled(session.isExecuting)
        .help(L("Оболонка активної панелі: PowerShell 7 або zsh, як у Terminal.app"))
        .id(language.language)
    }
}

/// Меню «де виконуються команди» вгорі вікна: цей Mac, сервер poshterm-server (ЛР9),
/// пісочниця, демо, а також список сесій сервера для під'єднання.
struct LocationMenu: View {
    let center: CommandCenter
    let pane: TerminalPane
    @ObservedObject var session: TerminalSession
    let powerShellFallback: BackendKind
    @Binding var showsServerSessions: Bool
    @ObservedObject var language = LanguageStore.shared

    var body: some View {
        Menu {
            Section(L("Де виконуються команди")) {
                item(L("На цьому Mac"), symbol: "desktopcomputer",
                     target: session.backendKind.moving(toServer: false, powerShellFallback: powerShellFallback),
                     selected: !session.backendKind.isRemote && session.backendKind != .sandbox && session.backendKind != .demo)
                item(L("На сервері %@", "\(ServerConnection.configuredHost):\(ServerConnection.configuredPort)"),
                     symbol: "server.rack",
                     target: session.backendKind.moving(toServer: true),
                     selected: session.backendKind.isRemote)
            }
            Section(L("Сервер сесій")) {
                Button {
                    showsServerSessions = true
                } label: {
                    Label(L("Сесії сервера…"), systemImage: "list.bullet.rectangle")
                }
                Button {
                    center.perform(AttachServerSessionCommand(selector: nil, pane: pane))
                } label: {
                    Label(L("Під'єднатися до останньої від'єднаної"), systemImage: "arrow.triangle.branch")
                }
                .disabled(session.isExecuting)
            }
            Section(L("Для навчання й тестів")) {
                item(BackendKind.sandbox.title, symbol: BackendKind.sandbox.symbol, target: .sandbox,
                     selected: session.backendKind == .sandbox)
                item(BackendKind.demo.title, symbol: BackendKind.demo.symbol, target: .demo,
                     selected: session.backendKind == .demo)
            }
        } label: {
            Label(session.backendKind.isRemote ? L("Сервер") : L("Цей Mac"),
                  systemImage: session.backendKind.isRemote ? "server.rack" : "desktopcomputer")
                .labelStyle(.titleAndIcon)
        }
        .help(L("Де виконуються команди: %@ — %@", session.backendKind.title, session.backendDetail))
        .id(language.language)
    }

    private func item(_ title: String, symbol: String, target: BackendKind, selected: Bool) -> some View {
        Button {
            if target != session.backendKind { center.perform(SwitchBackendCommand(target, pane: pane)) }
        } label: {
            Label(selected ? "\(title) ✓" : title, systemImage: symbol)
        }
        .disabled(selected || session.isExecuting)
    }
}

/// Вікно зі списком сесій сервера (ЛР9): які оболонки живуть на сервері, хто до них під'єднаний,
/// що виконується. Звідси можна під'єднати активну панель до сесії або завершити сесію.
struct ServerSessionsView: View {
    let center: CommandCenter
    let pane: TerminalPane
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var language = LanguageStore.shared
    @State private var sessions: [RemoteSessionInfo] = []
    @State private var error: String?
    @State private var isLoading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("Сесії сервера %@", "\(ServerConnection.configuredHost):\(ServerConnection.configuredPort)"),
                      systemImage: "server.rack")
                    .font(.headline)
                Spacer()
                if isLoading { ProgressView().controlSize(.small) }
                Button(L("Оновити")) { Task { await reload() } }
            }
            if let error {
                VStack(alignment: .leading, spacing: 6) {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(L("Запустіть сервер у Terminal.app:"))
                        .font(.callout)
                    Text(RemoteServerBackend.startHint)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
            } else if sessions.isEmpty && !isLoading {
                Text(L("На сервері немає сесій. Оберіть «Сервер» угорі вікна, щоб відкрити першу."))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                Table(sessions) {
                    TableColumn(L("Сесія")) { Text($0.shortID).font(.system(.body, design: .monospaced)) }
                        .width(80)
                    TableColumn(L("Оболонка")) { Text($0.shell.title) }
                        .width(80)
                    TableColumn(L("Папка")) { Text(TerminalSession.abbreviate($0.directory)).lineLimit(1) }
                    TableColumn(L("Стан")) { info in
                        Text(info.isBusy ? L("виконує: %@", info.lastCommand ?? "") : L("очікує"))
                            .foregroundStyle(info.isBusy ? Color.orange : Color.secondary)
                            .lineLimit(1)
                    }
                    TableColumn(L("Клієнти")) { info in
                        Text(info.clients == 0 ? L("від'єднана") : "\(info.clients)")
                    }
                    .width(80)
                    TableColumn("") { info in
                        HStack {
                            Button(L("Під'єднати")) {
                                center.perform(AttachServerSessionCommand(selector: info.shortID, shell: info.shell, pane: pane))
                                dismiss()
                            }
                            .disabled(pane.session.isExecuting)
                            Button(role: .destructive) {
                                Task { await close(info) }
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .help(L("Завершити сесію на сервері"))
                        }
                    }
                    .width(130)
                }
            }
            HStack {
                Text(L("Сесія живе на сервері, а не у вкладці: довга команда не зупиняється, якщо закрити вкладку."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("Закрити")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 760, height: 380)
        .task { await reload() }
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        do {
            sessions = try await ServerConnection.sessions()
            error = nil
        } catch {
            sessions = []
            self.error = (error as? BackendError)?.message ?? error.localizedDescription
        }
    }

    private func close(_ info: RemoteSessionInfo) async {
        do {
            try await ServerConnection.closeSession(info.id)
        } catch {
            self.error = (error as? BackendError)?.message ?? error.localizedDescription
        }
        await reload()
    }
}
