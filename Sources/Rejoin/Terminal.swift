import AppKit

let ghosttyURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.mitchellh.ghostty")

/// Ghostty when it is installed, otherwise Terminal
var terminalName: String { ghosttyURL == nil ? "Terminal" : "Ghostty" }

func appleScriptString(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

/// Opens a new terminal tab in the session's directory and types the resume command into its shell,
/// so the shell stays open after the agent exits
@MainActor
func openInTerminal(_ session: Session) {
    openInTerminal(directory: session.cwd, command: session.command)
}

/// Opens a new terminal tab in the directory and types the command into its shell.
/// Returns false, after telling the user, when the terminal could not be opened.
@MainActor @discardableResult
func openInTerminal(directory: String, command: String) -> Bool {
    let script: String
    if ghosttyURL != nil {
        let cwd = directory.isEmpty ? home.path : directory
        script = """
            tell application "Ghostty"
                activate
                set cfg to new surface configuration
                set initial working directory of cfg to \(appleScriptString(cwd))
                set initial input of cfg to \(appleScriptString(command)) & linefeed
                if (count of windows) > 0 then
                    new tab in front window with configuration cfg
                else
                    new window with configuration cfg
                end if
            end tell
            """
    } else {
        let commandWithCd = directory.isEmpty ? command : "cd \(shellQuote(directory)) && \(command)"
        script = """
            tell application "Terminal"
                activate
                do script \(appleScriptString(commandWithCd))
            end tell
            """
    }
    var error: NSDictionary?
    NSAppleScript(source: script)?.executeAndReturnError(&error)
    if let error {
        let alert = NSAlert()
        alert.messageText = String(localized: "Could not open \(terminalName)")
        alert.informativeText = error[NSAppleScript.errorMessage] as? String ?? ""
        alert.runModal()
        return false
    }
    return true
}
