import AppKit
import NearsideCore
import OSLog

/// "Save Logs…" in Settings: what Nearside logged since it started, into a text file to attach to
/// a bug report. The log holds connection steps and message types and sizes, never names,
/// numbers or what's in a message (see Log.swift and MessageTrace.swift).
@MainActor
enum LogExport {
    static func save(engine: SyncEngine) {
        let panel = NSSavePanel()
        let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
        panel.nameFieldStringValue = "Nearside logs \(stamp).txt"
        panel.allowedContentTypes = [.plainText]
        panel.message = "Nearside's log since it started, without names, numbers or message content"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let header = engine.diagnosticsSummary(app: "\(Flavor.appName) \(version) (\(build)) for Mac")
        Task.detached {
            let text = header + "\n\n" + lines()
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch {
                await MainActor.run {
                    let alert = NSAlert()
                    alert.messageText = "Couldn't save the logs"
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
        }
    }

    /// This process's lines from Nearside's subsystems, oldest first.
    private nonisolated static func lines() -> String {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return "(the log couldn't be read)" }
        let entries = (try? store.getEntries()) ?? AnySequence([])
        var out: [String] = []
        let time = Date.FormatStyle().year().month().day().hour().minute().second()
        for case let entry as OSLogEntryLog in entries {
            let ours = entry.subsystem.hasPrefix("dev.nearside") || entry.subsystem.isEmpty && entry.composedMessage.hasPrefix("Nearside")
            guard ours else { continue }
            let level = switch entry.level {
            case .error, .fault: "error"
            case .notice: "notice"
            default: "info"
            }
            out.append("\(entry.date.formatted(time)) \(level) [\(entry.category)] \(entry.composedMessage)")
        }
        return out.isEmpty ? "(nothing logged yet)" : out.joined(separator: "\n")
    }
}
