import Foundation
import Synchronization

/// Supported UI & system-prompt languages resolved automatically from macOS system locale.
public enum AppLanguage: String, Sendable, Equatable, CaseIterable {
    case zh
    case en
}

/// Lightweight bilingual localization helper following macOS system language:
/// Simplified Chinese (`zh`) when the primary preferred language starts with `zh`, English (`en`) for all others.
public enum L10n: Sendable {
    private static let overrideLock = Mutex<AppLanguage?>(nil)

    /// Deterministic resolver:
    /// 1. `OPENSKYDIVE_LANG` environment override (`zh*` -> `.zh`, `en*` -> `.en`) for deterministic QA/screenshots.
    /// 2. Primary system preferred language starting with `zh` -> `.zh`, otherwise `.en`.
    public static func resolve(
        preferredLanguages: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AppLanguage {
        if let envLang = environment["OPENSKYDIVE_LANG"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !envLang.isEmpty {
            if envLang == "zh" || envLang.hasPrefix("zh-") || envLang.hasPrefix("zh_") {
                return .zh
            }
            if envLang == "en" || envLang.hasPrefix("en-") || envLang.hasPrefix("en_") {
                return .en
            }
        }

        if let first = preferredLanguages.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           first.hasPrefix("zh") {
            return .zh
        }
        return .en
    }

    /// Thread-safe override intended for unit tests and visual snapshot harnesses; pass `nil` to restore automatic resolution.
    public static func setOverride(_ language: AppLanguage?) {
        overrideLock.withLock { $0 = language }
    }

    public static var current: AppLanguage {
        if let forced = overrideLock.withLock({ $0 }) {
            return forced
        }
        return resolve(preferredLanguages: Locale.preferredLanguages)
    }

    public static var isChinese: Bool {
        current == .zh
    }

    public static func t(_ zh: String, _ en: String) -> String {
        current == .zh ? zh : en
    }
}
