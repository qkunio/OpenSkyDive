import Foundation

/// Resolves and stores the user's Gemini API key without ever logging its value.
/// Priority: user-saved credential override -> `GEMINI_API_KEY` process environment variable.
///
/// Uses an owner-only (`0700` dir / `0600` file) credential store inside Application Support
/// rather than the legacy macOS login Keychain, preventing blocking macOS Keychain ACL dialogs
/// when running ad-hoc signed builds (`./scripts/build-app.sh`) or `swift test`.
public struct APIKeyStore: Sendable {
    private let storageURL: URL?
    private let environmentOverride: [String: String]?

    public init(
        service: String = "dev.openskydive.app",
        account: String = "GEMINI_API_KEY",
        useKeychain: Bool = true,
        storageURL: URL? = nil,
        environment: [String: String]? = nil
    ) {
        self.environmentOverride = environment
        if let storageURL {
            self.storageURL = storageURL
        } else if useKeychain {
            self.storageURL = Self.defaultStorageURL(service: service, account: account)
        } else {
            self.storageURL = nil
        }
    }

    public func loadAPIKey() -> String? {
        if let stored = readStoredKey(), !stored.isEmpty {
            return stored
        }
        return readEnvironmentKey()
    }

    public var isUsingEnvironmentKey: Bool {
        if let stored = readStoredKey(), !stored.isEmpty {
            return false
        }
        return readEnvironmentKey() != nil
    }

    @discardableResult
    public func saveAPIKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteStoredAPIKey()
        }
        guard let url = storageURL, let data = trimmed.data(using: .utf8) else {
            return false
        }
        do {
            let dir = url.deletingLastPathComponent()
            let fm = FileManager.default
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(
                    at: dir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            } else {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            }
            try data.write(to: url, options: [.atomic])
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    public func deleteStoredAPIKey() -> Bool {
        guard let url = storageURL else { return true }
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return true }
        do {
            try fm.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Private Helpers

    private func readStoredKey() -> String? {
        guard let url = storageURL else { return nil }
        guard let data = try? Data(contentsOf: url),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func readEnvironmentKey() -> String? {
        let env = environmentOverride ?? ProcessInfo.processInfo.environment
        guard let raw = env["GEMINI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private static func defaultStorageURL(service: String, account: String) -> URL? {
        let fm = FileManager.default
        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let safeService = sanitizeFilename(service)
        let safeAccount = sanitizeFilename(account)
        return appSupport
            .appendingPathComponent("OpenSkyDive", isDirectory: true)
            .appendingPathComponent("\(safeService).\(safeAccount).key", isDirectory: false)
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let scalars = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let result = String(scalars)
        return result.isEmpty ? "default" : result
    }
}
