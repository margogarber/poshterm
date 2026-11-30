import Foundation

/// Конкретна реалізація 1 мосту (ЛР7): постійний процес PowerShell 7 на цьому Mac.
@MainActor
class LocalPwshBackend: LocalShellBackend {
    var pwshURL: URL? { shellURL }

    init(pwshURL: URL? = PwshProcess.locate()) {
        super.init(shellURL: pwshURL)
    }

    override var detail: String { pwshURL?.path ?? L("pwsh не знайдено") }

    override func missingShellError() -> BackendError {
        BackendError(message: L("PowerShell 7 не знайдено. Встановіть: brew install --cask powershell або перемкніть бекенд на «Демо без pwsh»"),
                     summary: L("PowerShell 7 (pwsh) не знайдено"))
    }

    override func startupScript(marker: String) -> String {
        """
        if ($PSStyle) { $PSStyle.OutputRendering = 'PlainText' }
        $ProgressPreference = 'SilentlyContinue'
        "PowerShell $($PSVersionTable.PSVersion) · $([System.Runtime.InteropServices.RuntimeInformation]::OSDescription)"
        \(Self.markerCommand(marker))

        """
    }

    override func commandScript(_ command: String, marker: String) -> String {
        "$global:LASTEXITCODE = 0; \(command)\n\(Self.markerCommand(marker))\n"
    }

    /// `$?` стоїть першим: будь-який підвираз `$( )` у рядку змінив би його значення.
    static func markerCommand(_ marker: String) -> String {
        "\"\(marker) $? $LASTEXITCODE $((Get-Location).Path)\""
    }
}
