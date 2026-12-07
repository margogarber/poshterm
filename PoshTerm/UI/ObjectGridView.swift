import AppKit
import SwiftUI

/// Курсова: вікно таблиці для `:grid` — заміна Out-GridView на macOS.
/// Клік по заголовку сортує (числа — як числа), поле «Фільтр» лишає рядки, де є текст.
struct ObjectGridView: View {
    let table: ObjectTable
    let onClose: () -> Void
    @State private var filter = ""
    @State private var shownRows = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(table.command, systemImage: "tablecells")
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                TextField(L("Фільтр"), text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }
            ObjectGridTable(table: table, filter: filter, shownRows: $shownRows)
            HStack {
                Text(L("Рядків: %ld з %ld", shownRows, table.rows.count))
                    .foregroundStyle(.secondary)
                if table.isTruncated {
                    Text(L("(показано перші %ld об'єктів)", PwshCompletionService.maxRows))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Копіювати CSV"), systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(table.csv(rows: ObjectGridTable.visibleRows(table, filter: filter)),
                                                   forType: .string)
                }
                Button(L("Закрити"), action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding()
        .frame(minWidth: 760, idealWidth: 960, minHeight: 440, idealHeight: 560)
    }
}

/// NSTableView: у SwiftUI `Table` колонки задаються в коді, а тут їх кількість відома лише після команди.
struct ObjectGridTable: NSViewRepresentable {
    let table: ObjectTable
    let filter: String
    @Binding var shownRows: Int

    /// Рядки, що містять текст фільтра в будь-якій колонці (без урахування регістру).
    static func visibleRows(_ table: ObjectTable, filter: String) -> [[String]] {
        let needle = filter.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return table.rows }
        return table.rows.filter { row in row.contains { $0.localizedCaseInsensitiveContains(needle) } }
    }

    /// Порівняння клітинок: обидві — числа → за значенням, інакше як у Finder («file2» < «file10»).
    static func ascending(_ lhs: String, _ rhs: String) -> Bool {
        if let a = Double(lhs), let b = Double(rhs) { return a < b }
        return lhs.localizedStandardCompare(rhs) == .orderedAscending
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsColumnReordering = true
        tableView.allowsMultipleSelection = true
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        for (index, title) in table.columns.enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(index)"))
            column.title = title
            column.minWidth = 60
            column.width = 160
            column.sortDescriptorPrototype = NSSortDescriptor(key: "\(index)", ascending: true)
            tableView.addTableColumn(column)
        }
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .bezelBorder
        context.coordinator.tableView = tableView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.reload()
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: ObjectGridTable?
        weak var tableView: NSTableView?
        private var rows: [[String]] = []

        func reload() {
            guard let parent, let tableView else { return }
            var result = ObjectGridTable.visibleRows(parent.table, filter: parent.filter)
            if let sort = tableView.sortDescriptors.first, let key = sort.key, let column = Int(key) {
                result.sort { lhs, rhs in
                    let a = column < lhs.count ? lhs[column] : ""
                    let b = column < rhs.count ? rhs[column] : ""
                    return sort.ascending ? ObjectGridTable.ascending(a, b) : ObjectGridTable.ascending(b, a)
                }
            }
            rows = result
            tableView.reloadData()
            if parent.shownRows != result.count {
                let count = result.count
                DispatchQueue.main.async { [weak self] in self?.parent?.shownRows = count }
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let column = Int(tableColumn.identifier.rawValue) else { return nil }
            let identifier = NSUserInterfaceItemIdentifier("cell")
            let field = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTextField
                ?? {
                    let label = NSTextField(labelWithString: "")
                    label.identifier = identifier
                    label.lineBreakMode = .byTruncatingTail
                    label.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
                    return label
                }()
            let values = rows[row]
            field.stringValue = column < values.count ? values[column] : ""
            field.toolTip = field.stringValue.count > 40 ? field.stringValue : nil
            return field
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            reload()
        }
    }
}
