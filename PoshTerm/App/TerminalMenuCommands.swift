import SwiftUI

/// Меню «Термінал» у рядку меню macOS. Пункти, гарячі клавіші й доступність
/// беруться з тих самих об'єктів-команд, що й кнопки та палітра ⇧⌘P активного вікна.
struct TerminalMenuCommands: Commands {
    @FocusedObject private var center: CommandCenter?

    var body: some Commands {
        CommandMenu(L("Термінал")) {
            if let center {
                let commands = center.commands
                ForEach(CommandCategory.allCases, id: \.self) { category in
                    Section(category.title) {
                        ForEach(commands.filter { $0.category == category }.map { MenuItem($0) }) { item in
                            // Команда створюється заново в момент натискання: меню могло бути
                            // побудоване ще до зміни активної панелі.
                            Button {
                                center.perform(id: item.id)
                            } label: {
                                Label(item.command.title, systemImage: item.command.symbol)
                            }
                            .commandShortcut(item.command.shortcut)
                            .disabled(!item.command.isEnabled)
                        }
                    }
                }
            } else {
                Text(L("Відкрийте вікно терміналу (⌘N)"))
            }
        }
        // ⇧⌘P у стандартному меню — «Параметри сторінки»; друку в терміналі немає.
        CommandGroup(replacing: .printItem) {}
    }

    private struct MenuItem: Identifiable {
        let id: String
        let command: any TerminalCommand

        @MainActor
        init(_ command: any TerminalCommand) {
            self.id = command.id
            self.command = command
        }
    }
}

extension View {
    /// Гаряча клавіша з команди (або жодної).
    @ViewBuilder
    func commandShortcut(_ shortcut: CommandShortcut?) -> some View {
        if let shortcut {
            keyboardShortcut(shortcut.keyEquivalent, modifiers: shortcut.modifiers)
        } else {
            self
        }
    }
}
