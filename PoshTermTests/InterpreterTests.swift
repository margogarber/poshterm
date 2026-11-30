import XCTest
@testable import PoshTerm

/// ЛР8 — патерн «Інтерпретатор»: лексери PowerShell і zsh, синтаксичне дерево, інтерпретація
/// в контексті (кольори, команди, небезпечні дії), міні-мова вбудованих команд і бекенд zsh.
final class InterpreterTests: XCTestCase {
    // MARK: - Допоміжне

    private func kinds(_ text: String, _ dialect: ShellDialect) -> [LexemeKind] {
        dialect.lexer.tokenize(text).map(\.kind)
    }

    private func kind(of fragment: String, in text: String, _ dialect: ShellDialect = .powershell) -> TokenKind? {
        let range = (text as NSString).range(of: fragment)
        precondition(range.location != NSNotFound, "фрагмента «\(fragment)» немає в тексті")
        return SyntaxHighlighter.spans(in: text, dialect: dialect)
            .first { NSIntersectionRange($0.range, range).length == range.length }?
            .kind
    }

    // MARK: - Лексери (термінальні символи)

    func testPowerShellLexer() {
        let line = "Get-ChildItem -Path ~/Documents -Recurse | Where-Object { $_.Length -gt 10MB } # великі"
        XCTAssertEqual(kinds(line, .powershell), [
            .word, .parameter, .word, .parameter, .pipe, .word,
            .groupOpen, .variable, .word, .operator, .number, .groupClose, .comment,
        ])
    }

    func testZshLexer() {
        let line = #"ls -la ~/Documents | grep -i pdf && echo "готово" 2>/dev/null # коментар"#
        XCTAssertEqual(kinds(line, .zsh), [
            .word, .parameter, .word, .pipe, .word, .parameter, .word,
            .operator, .word, .string, .operator, .word, .comment,
        ])
    }

    /// Діапазони — в UTF-16, тому кирилиця й емодзі не зсувають кольори.
    func testRangesAreUTF16() {
        let line = #"echo "привіт 👋" $HOME"#
        let lexemes = ZshLexer().tokenize(line)
        let string = try? XCTUnwrap(lexemes.first { $0.kind == .string })
        XCTAssertEqual(string?.range, (line as NSString).range(of: #""привіт 👋""#))
        XCTAssertEqual(lexemes.last?.range, (line as NSString).range(of: "$HOME"))
    }

    // MARK: - Дерево і контекст

    func testParserBuildsPipelineOfCommands() throws {
        let line = "Get-ChildItem -Path ~/Documents -Recurse | Where-Object { $_.Length -gt 10MB }"
        let tree = SyntaxParser.parse(line, dialect: .powershell)
        let pipeline = try XCTUnwrap(tree.statements.first as? PipelineExpression)
        XCTAssertEqual(pipeline.commands.count, 2)
        XCTAssertEqual(pipeline.commands.map { $0.name?.lexeme.text }, ["Get-ChildItem", "Where-Object"])
        XCTAssertTrue(pipeline.commands[1].elements.contains { $0 is GroupExpression }, "блок { } — вкладене дерево")

        let analysis = SyntaxHighlighter.analyze(line)
        XCTAssertEqual(analysis.commands.map(\.name), ["Get-ChildItem", "Where-Object"])
        XCTAssertEqual(analysis.commands[0].parameters, ["-Path", "-Recurse"])
        XCTAssertEqual(analysis.commands[0].arguments, ["~/Documents"])
        XCTAssertFalse(analysis.hasUnclosedGroup)
    }

    /// Колір залежить від місця слова в граматиці, а не від того, як слово виглядає.
    func testColorDependsOnGrammar() {
        let help = "Get-Help Get-ChildItem"
        XCTAssertEqual(kind(of: "Get-Help", in: help), .cmdlet)
        XCTAssertNil(kind(of: "Get-ChildItem", in: help), "аргумент Get-Help — не виклик команди")

        let assignment = "$files = Get-ChildItem *.pdf"
        XCTAssertEqual(kind(of: "$files", in: assignment), .variable)
        XCTAssertEqual(kind(of: "=", in: assignment), .operator)
        XCTAssertEqual(kind(of: "Get-ChildItem", in: assignment), .cmdlet, "після = знову очікується команда")
        XCTAssertNil(kind(of: "*.pdf", in: assignment))
    }

    func testZshHighlightingAndCommands() {
        let line = #"ls -la ~/Documents | grep -i pdf && echo "готово" 2>/dev/null # коментар"#
        XCTAssertEqual(kind(of: "ls", in: line, .zsh), .cmdlet)
        XCTAssertEqual(kind(of: "-la", in: line, .zsh), .parameter)
        XCTAssertEqual(kind(of: "&&", in: line, .zsh), .operator)
        XCTAssertEqual(kind(of: #""готово""#, in: line, .zsh), .string)
        XCTAssertEqual(kind(of: "2>", in: line, .zsh), .operator)
        XCTAssertEqual(kind(of: "# коментар", in: line, .zsh), .comment)
        XCTAssertEqual(SyntaxHighlighter.analyze(line, dialect: .zsh).commands.map(\.name), ["ls", "grep", "echo"])
    }

    func testZshKeywordsAssignmentsAndVariables() {
        let condition = "if [[ -f ~/.zshrc ]]; then source ~/.zshrc; fi"
        XCTAssertEqual(kind(of: "if", in: condition, .zsh), .keyword)
        XCTAssertEqual(kind(of: "then", in: condition, .zsh), .keyword)
        XCTAssertEqual(kind(of: "source", in: condition, .zsh), .cmdlet, "після then — ім'я команди")
        XCTAssertEqual(kind(of: "fi", in: condition, .zsh), .keyword)

        let assignment = "EDITOR=nano git commit; echo $HOME $? $1"
        XCTAssertEqual(kind(of: "EDITOR=nano", in: assignment, .zsh), .variable)
        XCTAssertEqual(kind(of: "git", in: assignment, .zsh), .cmdlet)
        XCTAssertEqual(kind(of: "$?", in: assignment, .zsh), .variable)
        XCTAssertEqual(kind(of: "$1", in: assignment, .zsh), .variable)
    }

    /// Недописаний рядок (у полі вводу) теж розбирається — без винятків.
    func testUnfinishedInputIsStillHighlighted() {
        let analysis = SyntaxHighlighter.analyze(#"Get-ChildItem | Where-Object { $_.Name -like "*.pd"#)
        XCTAssertTrue(analysis.hasUnclosedGroup)
        XCTAssertEqual(analysis.commands.map(\.name), ["Get-ChildItem", "Where-Object"])
        XCTAssertFalse(analysis.spans.isEmpty)
    }

    // MARK: - Друга інтерпретація того самого дерева: небезпечні команди

    func testDangerousCommandsAreFoundByGrammar() {
        let dangerous: [(String, ShellDialect)] = [
            ("Remove-Item ./build -Recurse -Force", .powershell),
            ("Get-ChildItem *.tmp | Remove-Item -Recurse", .powershell),
            ("rm -rf ~/tmp/old", .zsh),
            ("sudo softwareupdate -i -a", .zsh),
            ("diskutil eraseDisk APFS Empty disk4", .zsh),
        ]
        for (line, dialect) in dangerous {
            XCTAssertNotNil(SyntaxHighlighter.analyze(line, dialect: dialect).dangerousCommand, line)
        }
        let safe: [(String, ShellDialect)] = [
            ("rm notes.txt", .zsh),
            ("Remove-Item ./old.txt", .powershell),
            ("Get-ChildItem -Recurse", .powershell),
            (#"echo "rm -rf /""#, .zsh),
            ("ls -la # rm -rf ~", .zsh),
            ("diskutil list", .zsh),
        ]
        for (line, dialect) in safe {
            XCTAssertNil(SyntaxHighlighter.analyze(line, dialect: dialect).dangerousCommand, line)
        }
    }

    // MARK: - Міні-мова вбудованих команд: розбір

    func testDirectiveRecognition() {
        XCTAssertTrue(DirectiveParser.isDirective(":theme dark"))
        XCTAssertTrue(DirectiveParser.isDirective("  :help"))
        XCTAssertFalse(DirectiveParser.isDirective(": > file.txt"), "у zsh «:» — порожня команда")
        XCTAssertFalse(DirectiveParser.isDirective("Get-Item :x"))
        XCTAssertFalse(DirectiveParser.isDirective("::"))
    }

    func testDirectiveParserBuildsExpressions() throws {
        let theme = try XCTUnwrap(DirectiveParser.parse(":theme Dark") as? ThemeDirective)
        XCTAssertEqual(theme.kind, .dark)

        let size = try XCTUnwrap(DirectiveParser.parse(":size 120x40") as? WindowSizeDirective)
        XCTAssertEqual(size.columns, 120)
        XCTAssertEqual(size.rows, 40)

        XCTAssertEqual((try DirectiveParser.parse(":shell zsh") as? ShellDirective)?.backend, .zsh)
        XCTAssertNil((try DirectiveParser.parse(":tab") as? NewTabDirective)?.backend)
        XCTAssertEqual((try DirectiveParser.parse(":lang en") as? LanguageDirective)?.language, .english)

        let sequence = try XCTUnwrap(DirectiveParser.parse(":theme light; :font 16; split") as? SequenceDirective)
        XCTAssertEqual(sequence.parts.count, 3)
        XCTAssertTrue(sequence.parts[2] is SplitDirective, "у послідовності «:» можна не повторювати")
    }

    func testDirectiveErrorsAreFoundBeforeExecution() {
        XCTAssertThrowsError(try DirectiveParser.parse(":font 99"))
        XCTAssertThrowsError(try DirectiveParser.parse(":theme neon"))
        XCTAssertThrowsError(try DirectiveParser.parse(":split now"))
        XCTAssertThrowsError(try DirectiveParser.parse(":theme dark; :font 999"), "жодна частина не виконується")
        XCTAssertThrowsError(try DirectiveParser.parse(":nope")) { error in
            XCTAssertTrue((error as? DirectiveError)?.message.contains(":nope") == true)
        }
    }

    // MARK: - Міні-мова: інтерпретація в контексті вікна

    @MainActor
    private func makeCenter() throws -> CommandCenter {
        let database = try AppDatabase.inMemory()
        let history = SQLiteHistoryRepository(database)
        let workspace = WorkspaceModel { directory in
            let session = InteractiveSession(history: history, directory: directory ?? NSTemporaryDirectory(),
                                             backend: DemoBackend())
            return TerminalPane(dispatcher: CommandDispatcher(session: session, assistant: StubAssistant()),
                                makeBackend: { _ in DemoBackend() })
        }
        return CommandCenter(workspace: workspace, helpCards: SQLiteHelpCardRepository(database))
    }

    @MainActor
    func testDirectivesRunTerminalCommands() throws {
        let center = try makeCenter()
        let pane = center.workspace.activePane

        XCTAssertTrue(center.submit(":split", in: pane))
        XCTAssertEqual(center.workspace.selectedTab.panes.count, 2, ":split → SplitPaneCommand (ЛР5)")
        let block = try XCTUnwrap(pane.session.blocks.last)
        XCTAssertEqual(block.kind, .directive)
        XCTAssertEqual(block.exitCode, 0)
        XCTAssertTrue(center.invoker.log.map(\.commandID).contains("layout.split"), "дію видно в журналі")
        XCTAssertTrue(center.invoker.canUndo, "і її можна скасувати ⌥⌘Z")

        XCTAssertTrue(center.submit(":theme dark", in: pane))
        XCTAssertEqual(pane.session.blocks.last?.exitCode, 1, "у цьому вікні немає сховища тем")
        XCTAssertEqual(pane.session.blocks.last?.lines.first?.isError, true)
    }

    @MainActor
    func testHelpDirectiveUsesHelpCardsFromDatabase() throws {
        let center = try makeCenter()
        let pane = center.workspace.activePane

        center.submit(":help ls", in: pane)
        let lines = try XCTUnwrap(pane.session.blocks.last?.lines.map(\.text))
        XCTAssertTrue(lines.first?.hasPrefix("ls — ") == true, "\(lines)")
        XCTAssertTrue(lines.contains("  ls -la ~/Documents"))

        center.submit(":help", in: pane)
        XCTAssertEqual(pane.session.blocks.last?.lines.count, DirectiveParser.catalog.count + 1)
    }

    // MARK: - Бекенд zsh (ще одна реалізація мосту)

    @MainActor
    private func waitUntilIdle(_ session: TerminalSession, timeout: TimeInterval = 20) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while session.state != .idle {
            if case .failed(let message) = session.state { return XCTFail(message) }
            if Date() > deadline { return XCTFail("zsh не відповів за \(Int(timeout)) с") }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    @MainActor
    func testZshBackendKeepsStateAndExitCodes() async throws {
        guard let zsh = LocalZshBackend.locate() else { throw XCTSkip("немає /bin/zsh") }
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let session = InteractiveSession(history: history, directory: NSTemporaryDirectory(),
                                         backend: LocalZshBackend(zshURL: zsh))
        let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
        defer { session.shutdown() }
        try await waitUntilIdle(session)
        XCTAssertEqual(session.dialect, .zsh)
        XCTAssertTrue(session.prompt.hasSuffix(" %"), session.prompt)

        await dispatcher.run(#"cd /tmp && echo "PoshTerm $((6 * 7))""#)
        let block = try XCTUnwrap(session.blocks.last)
        XCTAssertEqual(block.exitCode, 0)
        XCTAssertEqual(block.dialect, .zsh)
        XCTAssertEqual(block.engineTitle, "zsh")
        XCTAssertTrue(block.lines.contains { $0.text == "PoshTerm 42" }, "\(block.lines)")
        XCTAssertTrue(session.workingDirectory.hasSuffix("tmp"), session.workingDirectory)

        await dispatcher.run("export POSHTERM_LAB=8")
        await dispatcher.run("echo lab$POSHTERM_LAB")
        XCTAssertEqual(session.blocks.last?.lines.first?.text, "lab8", "змінні живуть між командами")

        await dispatcher.run("false")
        XCTAssertEqual(session.blocks.last?.exitCode, 1)

        // Програма, що читає stdin, не «з'їдає» маркер кінця команди.
        await dispatcher.run("cat")
        XCTAssertEqual(session.blocks.last?.exitCode, 0)
        XCTAssertEqual(try history.recent(limit: 1).first?.command, "cat")
    }

    // MARK: - Мова інтерфейсу

    func testEnglishTranslationsKeepPlaceholders() {
        let placeholder = try! NSRegularExpression(pattern: #"%(?:\.\d+)?(?:ld|@|f)"#)
        func placeholders(_ text: String) -> [String] {
            placeholder.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
                .map { (text as NSString).substring(with: $0.range) }
        }
        for (key, value) in Localization.english {
            XCTAssertEqual(placeholders(key), placeholders(value), key)
        }
        for entry in DirectiveParser.catalog {
            XCTAssertNotNil(Localization.english[entry.summary], entry.summary)
        }
        for category in CommandCategory.allCases {
            XCTAssertNotNil(Localization.english[category.rawValue], category.rawValue)
        }
    }

    func testLanguageSwitch() {
        XCTAssertEqual(AppLanguage.current, .ukrainian, "у тестах — завжди українська")
        XCTAssertEqual(L("Нова вкладка"), "Нова вкладка")
        AppLanguage.current = .english
        defer { AppLanguage.current = .ukrainian }
        XCTAssertEqual(L("Нова вкладка"), "New Tab")
        XCTAssertEqual(L("Розмір шрифту: %ld pt", 14), "Font size: 14 pt")
        XCTAssertEqual(BackendKind.zsh.title, "zsh (macOS Terminal)")
        XCTAssertEqual(L("Текст без перекладу"), "Текст без перекладу", "без перекладу — український текст")
    }
}
