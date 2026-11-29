import AppKit
import SwiftUI

/// Форма 2 — налаштування (⌘,): вигляд вікна і кольори синтаксису.
/// Зміни накопичуються в чернетці з живим переглядом і потрапляють у БД лише після «Зберегти».
struct SettingsView: View {
    @ObservedObject private var theme: ThemeStore
    @State private var draft: Profile
    @State private var draftColors: [TokenKind: TokenColor]
    @State private var status: String?
    @State private var statusIsError = false

    static let sample = """
        # Знайти великі PDF-файли
        $limit = 10MB
        Get-ChildItem -Path ~/Documents -Recurse -Filter *.pdf |
            Where-Object { $_.Length -gt $limit } |
            Sort-Object Length -Descending
        if ($?) { Write-Output "Готово: 3 файли" }
        """

    init(theme: ThemeStore) {
        _theme = ObservedObject(wrappedValue: theme)
        _draft = State(initialValue: theme.profile)
        _draftColors = State(initialValue: theme.colors)
    }

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                appearanceTab
                    .tabItem { Label("Вигляд", systemImage: "macwindow") }
                colorsTab
                    .tabItem { Label("Кольори", systemImage: "paintpalette") }
            }
            .padding([.horizontal, .top])
            preview
            footer
        }
        .frame(width: 640, height: 700)
    }

    // MARK: - Вкладка «Вигляд»

    private var appearanceTab: some View {
        Form {
            Section("Шрифт") {
                Picker("Шрифт", selection: $draft.fontName) {
                    ForEach(SyntaxPalette.fontChoices, id: \.self) { Text($0).tag($0) }
                }
                Stepper(value: $draft.fontSize, in: 8...48, step: 1) {
                    Text("Розмір шрифту: \(Int(draft.fontSize)) pt")
                }
            }
            Section("Фон вікна") {
                ColorPicker("Колір фону", selection: color(for: $draft.backgroundHex), supportsOpacity: false)
                HStack {
                    Text("Непрозорість")
                    Slider(value: $draft.opacity, in: 0.3...1.0)
                    Text("\(Int((draft.opacity * 100).rounded())) %")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            }
            Section {
                Stepper(value: $draft.columns, in: 40...400, step: 10) {
                    Text("Колонки: \(draft.columns)")
                }
                Stepper(value: $draft.rows, in: 10...200, step: 2) {
                    Text("Рядки: \(draft.rows)")
                }
            } header: {
                Text("Розмір вікна в символах")
            } footer: {
                Text("Відкриті вікна змінять розмір після «Зберегти».")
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
                        Toggle("Жирний", isOn: tokenBold(kind))
                            .toggleStyle(.checkbox)
                        Spacer()
                        let ratio = contrast(of: kind, on: background)
                        if ratio < 3 {
                            Label(String(format: "%.1f : 1", ratio), systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .help("Низький контраст з фоном — текст буде погано видно")
                        }
                    }
                }
            } header: {
                Text("Кольори синтаксичних конструкцій")
            } footer: {
                Text("⚠ — контраст з фоном менше 3 : 1 (рекомендація WCAG для тексту).")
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
            Text("Попередній перегляд").font(.headline)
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
            Button("Скинути зміни") { resetDraft() }
                .disabled(!isDirty)
            Button("Зберегти") { save() }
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
            status = "Збережено в БД о \(Date().formatted(date: .omitted, time: .standard))"
            statusIsError = false
        } catch {
            status = "Не вдалося зберегти: \(error.localizedDescription)"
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
