import SwiftUI

/// Історія команд з БД (⌘Y): пошук за підрядком, код виходу, папка, час і тривалість.
/// Подвійний клік або «Вставити» — команда повертається в рядок вводу;
/// «Виконати» — повтор через команду `RerunFromHistoryCommand` (ЛР5).
struct HistoryView: View {
    let repository: any HistoryRepository
    /// Курсова: папка поточної сесії — для фільтра «Лише ця папка».
    var currentDirectory: String? = nil
    var onInsert: (String) -> Void
    var onRun: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var onlyThisFolder = false
    @State private var onlySuccessful = false
    @State private var entries: [HistoryEntry] = []
    @State private var selection: Int64?
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Історія команд")).font(.title3.bold())
            TextField(L("Пошук у командах…"), text: $query)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 16) {
                if let currentDirectory {
                    Toggle(L("Лише ця папка (%@)", TerminalSession.abbreviate(currentDirectory)), isOn: $onlyThisFolder)
                }
                Toggle(L("Лише успішні"), isOn: $onlySuccessful)
            }
            .toggleStyle(.checkbox)

            List(selection: $selection) {
                ForEach(entries, id: \.id) { entry in
                    row(entry).tag(entry.id ?? -1)
                }
            }
            .contextMenu(forSelectionType: Int64.self, menu: { _ in }, primaryAction: { ids in
                if let id = ids.first { insert(id) }
            })
            .overlay {
                if entries.isEmpty {
                    Text(query.isEmpty ? L("Історія порожня") : L("Нічого не знайдено"))
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                if let errorText {
                    Text(errorText).foregroundStyle(.red)
                } else {
                    Text(L("Записів: %ld", entries.count)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Закрити")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if let onRun {
                    Button(L("Виконати")) {
                        if let selection, let entry = entries.first(where: { $0.id == selection }) {
                            dismiss()
                            onRun(entry.command)
                        }
                    }
                    .disabled(selection == nil)
                }
                Button(L("Вставити в рядок вводу")) {
                    if let selection { insert(selection) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil)
            }
        }
        .padding()
        .frame(width: 680, height: 460)
        .onAppear(perform: reload)
        .onChange(of: query) { _, _ in reload() }
        .onChange(of: onlyThisFolder) { _, _ in reload() }
        .onChange(of: onlySuccessful) { _, _ in reload() }
    }

    private func row(_ entry: HistoryEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon(for: entry))
                .foregroundStyle(entry.exitCode == nil ? Color.secondary : (entry.succeeded ? Color.green : Color.red))
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.command)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1)
                Text(details(for: entry))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func icon(for entry: HistoryEntry) -> String {
        guard let code = entry.exitCode else { return "clock" }
        return code == 0 ? "checkmark.circle.fill" : "xmark.circle.fill"
    }

    private func details(for entry: HistoryEntry) -> String {
        var parts = [TerminalSession.abbreviate(entry.workingDirectory),
                     entry.startedAt.formatted(date: .abbreviated, time: .standard)]
        if let code = entry.exitCode { parts.append(L("код %ld", code)) }
        if let duration = entry.durationMs { parts.append(OutputRenderer.formatDuration(duration)) }
        if entry.source != .typed { parts.append(entry.source == .ai ? "AI" : L("з історії")) }
        return parts.joined(separator: " · ")
    }

    /// Вибірка з БД: SELECT … WHERE command LIKE '%запит%' [AND фільтри] ORDER BY started_at DESC.
    private func reload() {
        do {
            entries = try repository.search(HistoryQuery(text: query,
                                                         directory: onlyThisFolder ? currentDirectory : nil,
                                                         onlySuccessful: onlySuccessful), limit: 300)
            errorText = nil
        } catch {
            errorText = L("Помилка БД: %@", error.localizedDescription)
        }
    }

    private func insert(_ id: Int64) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        onInsert(entry.command)
        dismiss()
    }
}
