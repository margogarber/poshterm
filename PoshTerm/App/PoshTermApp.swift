//
//  PoshTermApp.swift
//  PoshTerm — нативний термінал для PowerShell 7 на macOS
//
//  Курсовий проєкт ТРПЗ, тема №8 «PowerShell terminal».
//  Гарбєр М.О., гр. ІА-з41
//

import Foundation
import SwiftUI

@main
struct PoshTermApp: App {
    @StateObject private var environment = AppEnvironment()

    init() {
        // Запис у канал pwsh, що вже завершився, не повинен вбивати застосунок сигналом SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
    }

    var body: some Scene {
        // Форма 1: вікно терміналу. Кожне вікно (⌘N) — окрема сесія pwsh.
        WindowGroup("PoshTerm") {
            TerminalWindowView(environment: environment)
        }
        .defaultSize(width: 980, height: 620)

        // Форма 2: налаштування (⌘,).
        Settings {
            SettingsView(theme: environment.theme)
        }
    }
}
