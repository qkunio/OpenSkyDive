import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public enum DesktopContextError: Error, Sendable, LocalizedError {
    case applicationNotFound(String)
    case processFailed(tool: String, exitCode: Int32, stderr: String)
    case processTimedOut(tool: String, seconds: Double)

    public var errorDescription: String? {
        switch self {
        case .applicationNotFound(let name):
            return L10n.t("未找到应用程序「\(name)」。", "Could not find macOS application '\(name)'.")
        case .processFailed(let tool, let code, let stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "\(tool) exited with status \(code)"
                : "\(tool) failed (\(code)): \(detail)"
        case .processTimedOut(let tool, let seconds):
            return L10n.t("\(tool) 执行超时（\(Int(seconds)) 秒）。", "\(tool) timed out after \(Int(seconds))s.")
        }
    }
}

/// Native macOS semantic desktop context and fast-path automation service:
/// - Inspects frontmost app, focused window title, and AX selected text (when Accessibility is granted).
/// - Launches or activates macOS apps in ~20ms via `NSWorkspace` (skipping slow Spotlight round-trips).
/// - Reads/writes `NSPasteboard.general` clipboard.
/// - Runs bounded-timeout `osascript` (AppleScript) and Apple `shortcuts` CLI workflows.
public final class DesktopContextService: DesktopContextProviding, Sendable {
    public init() {}

    public func currentActiveWindowContext() async -> DesktopWindowContext? {
        await MainActor.run {
            let ownBundle = Bundle.main.bundleIdentifier
            let frontApp = NSWorkspace.shared.frontmostApplication
            guard let app = frontApp else { return nil }

            let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
            let bundleID = app.bundleIdentifier
            let displayID = ScreenCaptureService.resolveCurrentCursorDisplayID()

            // Skip deep AX introspection if Accessibility isn't granted or OpenSkyDive itself is frontmost
            var windowTitle: String?
            var selectedText: String?

            if AXIsProcessTrusted(), bundleID != ownBundle {
                let axApp = AXUIElementCreateApplication(app.processIdentifier)
                var focusedWindowRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedWindowRef) == .success,
                   let winRef = focusedWindowRef {
                    let axWin = winRef as! AXUIElement
                    var titleRef: CFTypeRef?
                    if AXUIElementCopyAttributeValue(axWin, kAXTitleAttribute as CFString, &titleRef) == .success,
                       let title = titleRef as? String, !title.isEmpty {
                        windowTitle = title
                    }
                }

                var focusedElemRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(axApp, kAXFocusedUIElementAttribute as CFString, &focusedElemRef) == .success,
                   let elemRef = focusedElemRef {
                    let axElem = elemRef as! AXUIElement
                    var selRef: CFTypeRef?
                    if AXUIElementCopyAttributeValue(axElem, kAXSelectedTextAttribute as CFString, &selRef) == .success,
                       let sel = selRef as? String, !sel.isEmpty {
                        selectedText = sel.count > 240 ? String(sel.prefix(240)) + "…" : sel
                    }
                }
            }

            return DesktopWindowContext(
                appName: appName,
                bundleIdentifier: bundleID,
                windowTitle: windowTitle,
                selectedText: selectedText,
                displayID: displayID,
                timestamp: Date()
            )
        }
    }

    public func openApplication(nameOrBundleID: String) async throws -> String {
        let query = nameOrBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            throw DesktopContextError.applicationNotFound(nameOrBundleID)
        }

        let appURL: URL? = await MainActor.run {
            let ws = NSWorkspace.shared
            // 1. Direct bundle identifier lookup
            if let url = ws.urlForApplication(withBundleIdentifier: query) {
                return url
            }

            // 2. Running app localized name match (case-insensitive)
            let lower = query.lowercased()
            if let running = ws.runningApplications.first(where: {
                ($0.localizedName?.lowercased() == lower) || ($0.bundleIdentifier?.lowercased() == lower)
            }), let url = running.bundleURL {
                return url
            }

            // 3. Common macOS application directories
            let cleanName = query.hasSuffix(".app") ? String(query.dropLast(4)) : query
            let candidates = [
                "/Applications/\(cleanName).app",
                "/System/Applications/\(cleanName).app",
                "/System/Applications/Utilities/\(cleanName).app",
                NSHomeDirectory() + "/Applications/\(cleanName).app"
            ]
            let fm = FileManager.default
            for path in candidates where fm.fileExists(atPath: path) {
                return URL(fileURLWithPath: path)
            }

            // 4. Case-insensitive scan across /Applications & /System/Applications
            let searchRoots = [
                "/Applications",
                "/System/Applications",
                "/System/Applications/Utilities",
                NSHomeDirectory() + "/Applications"
            ]
            for root in searchRoots {
                guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
                if let match = entries.first(where: { entry in
                    guard entry.hasSuffix(".app") else { return false }
                    let stem = String(entry.dropLast(4)).lowercased()
                    return stem == lower || stem.contains(lower)
                }) {
                    return URL(fileURLWithPath: root).appendingPathComponent(match)
                }
            }

            return nil
        }

        guard let resolvedURL = appURL else {
            // Fallback via `/usr/bin/open -a <name>` (handles localized Chinese/English app names via LaunchServices!)
            _ = try await runProcess(
                executablePath: "/usr/bin/open",
                arguments: ["-a", query],
                stdinData: nil,
                timeoutSeconds: 6,
                toolName: "open"
            )
            return query
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let runningApp = try await NSWorkspace.shared.openApplication(at: resolvedURL, configuration: config)
        return runningApp.localizedName ?? resolvedURL.deletingPathExtension().lastPathComponent
    }

    public func readClipboard() async -> String {
        await MainActor.run {
            NSPasteboard.general.string(forType: .string) ?? ""
        }
    }

    public func writeClipboard(_ text: String) async throws {
        await MainActor.run {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
        }
    }

    public func runAppleScript(_ script: String) async throws -> String {
        try await runProcess(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", script],
            stdinData: nil,
            timeoutSeconds: 10,
            toolName: "osascript"
        )
    }

    public func runShortcut(name: String, input: String?) async throws -> String {
        let stdinData = input?.data(using: .utf8)
        return try await runProcess(
            executablePath: "/usr/bin/shortcuts",
            arguments: ["run", name],
            stdinData: stdinData,
            timeoutSeconds: 15,
            toolName: "shortcuts"
        )
    }

    // MARK: - Bounded Process Runner

    private func runProcess(
        executablePath: String,
        arguments: [String],
        stdinData: Data?,
        timeoutSeconds: Double,
        toolName: String
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executablePath)
                proc.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                if let stdinData {
                    let inPipe = Pipe()
                    proc.standardInput = inPipe
                    inPipe.fileHandleForWriting.write(stdinData)
                    try? inPipe.fileHandleForWriting.close()
                }

                let doneSem = DispatchSemaphore(value: 0)
                proc.terminationHandler = { _ in
                    doneSem.signal()
                }

                do {
                    try proc.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                let waitResult = doneSem.wait(timeout: .now() + timeoutSeconds)
                if waitResult == .timedOut {
                    proc.terminate()
                    continuation.resume(throwing: DesktopContextError.processTimedOut(tool: toolName, seconds: timeoutSeconds))
                    return
                }

                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let stdout = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let stderr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                if proc.terminationStatus == 0 {
                    continuation.resume(returning: stdout)
                } else {
                    continuation.resume(
                        throwing: DesktopContextError.processFailed(
                            tool: toolName,
                            exitCode: proc.terminationStatus,
                            stderr: stderr
                        )
                    )
                }
            }
        }
    }
}
