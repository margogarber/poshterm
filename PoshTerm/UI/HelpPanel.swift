import SwiftUI

/// Курсова: бічна панель довідки (⌘/) для команди, яку зараз набирають.
/// Картка з БД (ЛР2: опис українською і приклади) + синтаксис від самого PowerShell.
struct HelpPanel: View {
    let topic: String?
    let card: HelpCard?
    let syntax: CommandSyntax?
    let palette: SyntaxPalette
    var onInsertExample: (String) -> Void
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L("Довідка"), systemImage: "book")
                    .font(.headline)
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .help(L("Сховати довідку (⌘/)"))
            }
            if let topic {
                Text(syntax?.name ?? topic)
                    .font(Font(palette.boldFont as CTFont))
                    .foregroundStyle(Color(nsColor: palette.styles[.cmdlet]?.color ?? palette.foreground))
                    .textSelection(.enabled)
                if let card {
                    Text(card.summaryUk)
                    if !card.examples.isEmpty {
                        Text(L("Приклади")).font(.subheadline.bold())
                        ForEach(card.examples, id: \.self) { example in
                            Button { onInsertExample(example) } label: {
                                Text(example)
                                    .font(Font(palette.smallFont as CTFont))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .help(L("Вставити приклад у рядок вводу"))
                        }
                    }
                } else {
                    Text(L("Картки PoshTerm для цієї команди немає. Нижче — синтаксис від PowerShell; повна довідка: :help %@",
                           syntax?.name ?? topic))
                        .foregroundStyle(.secondary)
                }
                if let syntax, !syntax.syntax.isEmpty {
                    Text(L("Синтаксис")).font(.subheadline.bold())
                    ScrollView {
                        Text(syntax.syntax)
                            .font(Font(palette.smallFont as CTFont))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                Text(L("Почніть набирати команду — тут з'явиться її опис, приклади і параметри."))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(12)
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial)
    }
}
