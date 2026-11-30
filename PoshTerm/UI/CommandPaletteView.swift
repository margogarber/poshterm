import AppKit
import SwiftUI

/// Палітра команд (⇧⌘P): пошук по всіх діях вікна з їхніми гарячими клавішами
/// і журнал останніх виконаних команд. Ще один ініціатор тих самих об'єктів-команд.
struct CommandPaletteView: View {
    @ObservedObject var center: CommandCenter
    @ObservedObject var invoker: CommandInvoker

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var searchFocused: Bool

    private struct Item: Identifiable {
        let id: String
        let command: any TerminalCommand

        @MainActor
        init(_ command: any TerminalCommand) {
            self.id = command.id
            self.command = command
        }
    }

    private var items: [Item] {
        let words = query.lowercased().split(separator: " ")
        return center.commands
            .filter { $0.id != "history.palette" }
            .filter { command in
                let haystack = "\(command.title) \(command.category.title) \(command.category.rawValue) \(command.shortcut?.symbol ?? "")".lowercased()
                return words.allSatisfy { haystack.contains($0) }
            }
            .map { Item($0) }
    }

    var body: some View {
        let items = self.items
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "command").foregroundStyle(.secondary)
                TextField(L("Що зробити? Напр.: вкладка, split, очистити…"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit { run(items, at: selected) }
                    .onKeyPress(.downArrow) { move(1, in: items); return .handled }
                    .onKeyPress(.upArrow) { move(-1, in: items); return .handled }
                Button("Esc") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(L("Закрити палітру"))
            }
            .padding(10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            row(item.command, isSelected: index == selected)
                                .id(item.id)
                                .onTapGesture { run(items, at: index) }
                        }
                        if items.isEmpty {
                            Text(L("Немає такої команди")).foregroundStyle(.secondary).padding(8)
                        }
                    }
                }
                .onChange(of: selected) { _, index in
                    if items.indices.contains(index) { proxy.scrollTo(items[index].id) }
                }
            }

            Divider()
            journal
        }
        .padding(14)
        .frame(width: 560, height: 470)
        .onAppear { searchFocused = true }
        .onChange(of: query) { _, _ in selected = 0 }
    }

    private func row(_ command: any TerminalCommand, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: command.symbol)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(command.title)
                Text(command.category.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let shortcut = command.shortcut {
                Text(shortcut.symbol)
                    .font(.system(.body, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .foregroundStyle(command.isEnabled ? Color.primary : Color.secondary.opacity(0.6))
        .background(isSelected ? Color.accentColor.opacity(0.22) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }

    /// Журнал ініціатора: останні виконані й скасовані команди.
    private var journal: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(L("Журнал команд")).font(.caption.bold())
                Spacer()
                Text(invoker.canUndo ? L("⌥⌘Z — скасувати: %@", invoker.undoTitle ?? "") : L("Немає дій для скасування"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ForEach(invoker.log.suffix(4).reversed()) { entry in
                HStack(spacing: 6) {
                    Image(systemName: entry.undone ? "arrow.uturn.backward" : "checkmark")
                        .foregroundStyle(entry.undone ? Color.orange : Color.green)
                    Text(entry.undone ? L("скасовано: %@", entry.title) : entry.title).lineLimit(1)
                    Spacer()
                    Text(entry.date.formatted(date: .omitted, time: .standard))
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        }
    }

    private func move(_ delta: Int, in items: [Item]) {
        guard !items.isEmpty else { return }
        selected = min(max(selected + delta, 0), items.count - 1)
    }

    /// Спершу закриваємо палітру, потім виконуємо — щоб фокус отримала нова панель чи вкладка.
    private func run(_ items: [Item], at index: Int) {
        guard items.indices.contains(index) else { return }
        let command = items[index].command
        guard command.isEnabled else {
            NSSound.beep()
            return
        }
        dismiss()
        let id = command.id
        Task { @MainActor in center.perform(id: id) }
    }
}
