import AppKit
import SwiftUI

/// Форма 2 — налаштування (⌘,): мова, оболонка і сервер (ЛР8–ЛР9), готові теми (ЛР6), вигляд вікна і кольори.
///
/// Вкладка «Загальні» застосовується одразу — там немає ні перегляду коду, ні кнопок «Зберегти»/«Скинути»,
/// бо їм нічого було б робити. Зміни оформлення («Теми», «Вигляд», «Кольори») накопичуються в чернетці
/// з живим переглядом і потрапляють у БД лише після «Зберегти».
struct SettingsView: View {
    enum Tab: Hashable {
        case general, themes, appearance, colors

        /// Вкладка редагує чернетку оформлення (є перегляд і «Зберегти»).
        var editsDraft: Bool { self != .general }
    }

    @ObservedObject private var theme: ThemeStore
    @ObservedObject private var language = LanguageStore.shared
    /// Оболонка нових вкладок (ключ той самий, що `AppEnvironment.defaultShellKey`).
    @AppStorage("defaultShell") private var defaultShell = ShellDialect.powershell.rawValue
    /// Адреса сервера сесій (ЛР9), ключі ті самі, що `ServerConnection.hostKey/portKey`.
    @AppStorage("serverHost") private var serverHost = "127.0.0.1"
    @AppStorage("serverPort") private var serverPort = 7878
    @State private var tab: Tab = .general
    @State private var draft: Profile
    @State private var draftColors: [TokenKind: TokenColor]
    @State private var status: String?
    @State private var statusIsError = false

    /// Зразок коду для перегляду; коментар і рядок — мовою інтерфейсу.
    static var sample: String {
        """
        # \(L("Знайти великі PDF-файли"))
        $limit = 10MB
        Get-ChildItem -Path ~/Documents -Recurse -Filter *.pdf |
            Where-Object { $_.Length -gt $limit } |
            Sort-Object Length -Descending
        if ($?) { Write-Output "\(L("Готово: 3 файли"))" }
        """
    }

    init(theme: ThemeStore) {
        _theme = ObservedObject(wrappedValue: theme)
        _draft = State(initialValue: theme.profile)
        _draftColors = State(initialValue: theme.colors)
    }

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $tab) {
                generalTab
                    .tabItem { Label(L("Загальні"), systemImage: "gearshape") }
                    .tag(Tab.general)
                themesTab
                    .tabItem { Label(L("Теми"), systemImage: "swatchpalette") }
                    .tag(Tab.themes)
                appearanceTab
                    .tabItem { Label(L("Вигляд"), systemImage: "macwindow") }
                    .tag(Tab.appearance)
                colorsTab
                    .tabItem { Label(L("Кольори"), systemImage: "paintpalette") }
                    .tag(Tab.colors)
            }
            .padding([.horizontal, .top])
            if tab.editsDraft {
                preview
                footer
            } else {
                Spacer(minLength: 20)
            }
        }
        .frame(width: 640, height: 700)
        // Тему могли змінити поза налаштуваннями (⌃⌘1…3, :theme у ЛР8) — чернетка береться з БД заново.
        .onChange(of: theme.revision) { _, _ in resetDraft() }
    }

    // MARK: - Вкладка «Загальні» (ЛР8): мова інтерфейсу і оболонка нових вкладок

    private var generalTab: some View {
        Form {
            Section {
                Picker(L("Мова"), selection: $language.language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.nativeName).tag(language)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text(L("Мова інтерфейсу"))
            } footer: {
                Text(L("Змінюється одразу, без перезапуску. У рядку вводу: :lang en або :lang uk."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker(L("Оболонка"), selection: $defaultShell) {
                    Text("PowerShell 7 (pwsh)").tag(ShellDialect.powershell.rawValue)
                    Text(L("zsh — як у Terminal.app")).tag(ShellDialect.zsh.rawValue)
                }
                .pickerStyle(.menu)
            } header: {
                Text(L("Оболонка нових вкладок"))
            } footer: {
                Text(L("Оболонку відкритої вкладки перемикає «PowerShell | Термінал» угорі вікна; також ⌃⌘T або :tab zsh."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField(L("Адреса"), text: $serverHost, prompt: Text("127.0.0.1"))
                TextField(L("Порт"), value: $serverPort, format: .number.grouping(.never))
            } header: {
                Text(L("Сервер сесій poshterm-server"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Використовується, коли вгорі вікна обрано «Сервер». Запуск сервера:"))
                    Text(RemoteServerBackend.startHint)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section {
                Label(L("Зміни на цій вкладці застосовуються одразу — зберігати їх не потрібно."),
                      systemImage: "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Вкладка «Теми» (абстрактна фабрика)

    /// Кожна картка малюється палітрою, яку повністю створює одна фабрика теми,
    /// тому кольори, фон, шрифт і курсор на картці завжди з одного сімейства.
    private var themesTab: some View {
        let current = ThemeKind.matching(profile: draft, colors: draftColors)
        return VStack(alignment: .leading, spacing: 14) {
            Text(L("Оберіть готову тему — фон, шрифт, курсор і кольори всіх токенів зміняться разом. Розмір вікна і прозорість лишаться вашими."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                ForEach(ThemeKind.allCases) { kind in
                    ThemeCard(kind: kind, isSelected: kind == current) { choose(kind) }
                }
            }
            if current == nil {
                Label(L("Поточні кольори налаштовано вручну (тема з профілю «%@»).", draft.name),
                      systemImage: "slider.horizontal.3")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
    }

    /// Підставити продукти фабрики в чернетку: перегляд унизу оновлюється одразу,
    /// у БД тема потрапить після «Зберегти».
    private func choose(_ kind: ThemeKind) {
        let applied = kind.factory.apply(to: draft, existing: draftColors)
        draft = applied.profile
        draftColors = applied.colors
        status = nil
    }

    // MARK: - Вкладка «Вигляд»

    private var appearanceTab: some View {
        Form {
            Section(L("Шрифт")) {
                Picker(L("Шрифт"), selection: $draft.fontName) {
                    ForEach(SyntaxPalette.fontChoices, id: \.self) { Text($0).tag($0) }
                }
                Stepper(value: $draft.fontSize, in: 8...48, step: 1) {
                    Text(L("Розмір шрифту: %ld pt", Int(draft.fontSize)))
                }
            }
            Section(L("Фон вікна")) {
                ColorPicker(L("Колір фону"), selection: color(for: $draft.backgroundHex), supportsOpacity: false)
                HStack {
                    Text(L("Непрозорість"))
                    Slider(value: $draft.opacity, in: 0.3...1.0)
                    Text("\(Int((draft.opacity * 100).rounded())) %")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            }
            Section {
                Stepper(value: $draft.columns, in: 40...400, step: 10) {
                    Text(L("Колонки: %ld", draft.columns))
                }
                Stepper(value: $draft.rows, in: 10...200, step: 2) {
                    Text(L("Рядки: %ld", draft.rows))
                }
            } header: {
                Text(L("Розмір вікна в символах"))
            } footer: {
                Text(L("Відкриті вікна змінять розмір після «Зберегти»."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Вкладка «Кольори»

    private var colorsTab: some View {
        let background = NSColor(hex: draft.backgroundHex) ?? .black
        return Form {
            Section {
                ForEach(TokenKind.allCases, id: \.self) { kind in
                    HStack(spacing: 12) {
                        Text(kind.title)
                            .frame(width: 120, alignment: .leading)
                        ColorPicker(kind.title, selection: tokenColor(kind), supportsOpacity: false)
                            .labelsHidden()
                        Text(draftColors[kind]?.hex ?? "—")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 64, alignment: .leading)
                        Toggle(L("Жирний"), isOn: tokenBold(kind))
                            .toggleStyle(.checkbox)
                        Spacer()
                        let ratio = contrast(of: kind, on: background)
                        if ratio < 3 {
                            Label(String(format: "%.1f : 1", ratio), systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .help(L("Низький контраст з фоном — текст буде погано видно"))
                        }
                    }
                }
            } header: {
                Text(L("Кольори синтаксичних конструкцій"))
            } footer: {
                Text(L("⚠ — контраст з фоном менше 3 : 1 (рекомендація WCAG для тексту)."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Перегляд і кнопки

    private var preview: some View {
        let palette = SyntaxPalette(profile: draft, colors: draftColors)
        return VStack(alignment: .leading, spacing: 6) {
            Text(L("Попередній перегляд")).font(.headline)
            AttributedTextView(text: SyntaxHighlighter.highlight(Self.sample, palette: palette))
                .frame(height: 150)
                .background(Color(nsColor: palette.background).opacity(draft.opacity))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }

    private var footer: some View {
        HStack {
            if let status {
                Label(status, systemImage: statusIsError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                    .foregroundStyle(statusIsError ? Color.red : Color.green)
            }
            Spacer()
            Button(L("Скинути зміни")) { resetDraft() }
                .disabled(!isDirty)
            Button(L("Зберегти")) { save() }
                .keyboardShortcut(.defaultAction)
                .disabled(!isDirty)
        }
        .padding(20)
    }

    private var isDirty: Bool {
        draft != theme.profile || draftColors != theme.colors
    }

    private func resetDraft() {
        draft = theme.profile
        draftColors = theme.colors
    }

    private func save() {
        do {
            try theme.save(profile: draft, colors: draftColors)
            resetDraft()
            status = L("Збережено в БД о %@", Date().formatted(date: .omitted, time: .standard))
            statusIsError = false
        } catch {
            status = L("Не вдалося зберегти: %@", error.localizedDescription)
            statusIsError = true
        }
    }

    // MARK: - Прив'язки "#RRGGBB" ↔ Color

    private func color(for hex: Binding<String>) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hex: hex.wrappedValue) ?? .black) },
            set: { hex.wrappedValue = NSColor($0).hexString })
    }

    private func tokenColor(_ kind: TokenKind) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hex: draftColors[kind]?.hex ?? "#CCCCCC") ?? .gray) },
            set: { newValue in
                var token = draftColors[kind] ?? TokenColor(profileId: draft.id ?? 0, tokenKind: kind, hex: "#CCCCCC")
                token.hex = NSColor(newValue).hexString
                draftColors[kind] = token
            })
    }

    private func tokenBold(_ kind: TokenKind) -> Binding<Bool> {
        Binding(
            get: { draftColors[kind]?.isBold ?? false },
            set: { newValue in
                var token = draftColors[kind] ?? TokenColor(profileId: draft.id ?? 0, tokenKind: kind, hex: "#CCCCCC")
                token.isBold = newValue
                draftColors[kind] = token
            })
    }

    private func contrast(of kind: TokenKind, on background: NSColor) -> Double {
        guard let hex = draftColors[kind]?.hex, let color = NSColor(hex: hex) else { return 21 }
        return NSColor.contrastRatio(color, background)
    }
}

/// Картка готової теми: міні-термінал, намальований продуктами однієї фабрики.
struct ThemeCard: View {
    /// Перемальовувати картку при зміні мови (ЛР8).
    @ObservedObject var language = LanguageStore.shared
    let kind: ThemeKind
    let isSelected: Bool
    let choose: () -> Void

    static var sample: String {
        """
        Get-Item -Path ~
        $n = 10MB  # \(L("ліміт"))
        if ($?) { "OK" }
        """
    }

    var body: some View {
        let palette = SyntaxPalette(factory: kind.factory)
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                AttributedTextView(text: SyntaxHighlighter.highlight(Self.sample, palette: palette))
                    .frame(height: 70)
                    .allowsHitTesting(false)
                // Рядок вводу з курсором — продукт CursorStyle тієї ж фабрики.
                HStack(spacing: 4) {
                    Text("PS ~>")
                        .font(Font(palette.boldFont as CTFont))
                        .foregroundStyle(Color(nsColor: palette.dimmed))
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color(nsColor: palette.cursor))
                        .frame(width: 2, height: 15)
                }
                .padding(.leading, 10)
                .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: palette.background))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.3),
                        lineWidth: isSelected ? 3 : 1))

            HStack(spacing: 6) {
                Text(kind.title).font(.headline)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                }
            }
            Text(kind.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(kind.factory.makeFont().name) \(Int(kind.factory.makeFont().size)) pt · \(kind.factory.makeBackground().color.hexString)")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
            Button(isSelected ? L("Обрано") : L("Обрати")) { choose() }
                .disabled(isSelected)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
