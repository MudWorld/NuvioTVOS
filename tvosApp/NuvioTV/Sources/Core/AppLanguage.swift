//
//  AppLanguage.swift
//  NuvioTV
//
//  In-app language selection matching Android TV's supported locales.
//

import Combine
import Darwin
import Foundation
import SwiftUI

/// Languages available for the app UI, matching Android TV `locale_config` /
/// ThemeSettingsScreen (plus System default).
enum AppLanguage: String, CaseIterable, Identifiable, Hashable {
    case system = ""
    case english = "en"
    case russian = "ru"
    case arabic = "ar"
    case bulgarian = "bg"
    case bosnian = "bs"
    case danish = "da"
    case german = "de"
    case greek = "el"
    case spanish = "es"
    case spanishLatinAmerica = "es-419"
    case hungarian = "hu"
    case french = "fr"
    case indonesian = "in"
    case italian = "it"
    case norwegian = "no"
    case polish = "pl"
    case portuguesePortugal = "pt-PT"
    case portugueseBrazil = "pt-BR"
    case turkish = "tr"
    case ukrainian = "uk"
    case czech = "cs"
    case slovak = "sk"
    case slovenian = "sl"
    case swedish = "sv"
    case tamil = "ta"
    case romanian = "ro"
    case japanese = "ja"
    case dutch = "nl"
    case vietnamese = "vi"
    case hindi = "hi"
    case lithuanian = "lt"
    case hebrew = "he"
    case chineseSimplified = "zh-CN"
    case chineseTraditional = "zh-TW"

    var id: String { rawValue.isEmpty ? "system" : rawValue }

    /// BCP-47 tag stored in settings, or empty string for system default.
    var tag: String { rawValue }

    /// Native endonym shown in the picker (e.g. "Deutsch", "日本語").
    var nativeDisplayName: String {
        if self == .system {
            return L10n.string("appearance_language_system", fallback: "System default")
        }
        let locale = Locale(identifier: tag)
        let name = locale.localizedString(forIdentifier: tag)
            ?? Locale(identifier: "en").localizedString(forIdentifier: tag)
            ?? tag
        guard let first = name.first else { return name }
        return String(first).uppercased() + name.dropFirst()
    }

    /// English name used by subtitle/audio preference matching.
    var audioLanguageName: String? {
        switch self {
        case .system: return nil
        case .english: return "English"
        case .russian: return "Russian"
        case .arabic: return "Arabic"
        case .bulgarian: return "Bulgarian"
        case .bosnian: return "Bosnian"
        case .danish: return "Danish"
        case .german: return "German"
        case .greek: return "Greek"
        case .spanish, .spanishLatinAmerica: return "Spanish"
        case .hungarian: return "Hungarian"
        case .french: return "French"
        case .indonesian: return "Indonesian"
        case .italian: return "Italian"
        case .norwegian: return "Norwegian"
        case .polish: return "Polish"
        case .portuguesePortugal, .portugueseBrazil: return "Portuguese"
        case .turkish: return "Turkish"
        case .ukrainian: return "Ukrainian"
        case .czech: return "Czech"
        case .slovak: return "Slovak"
        case .slovenian: return "Slovenian"
        case .swedish: return "Swedish"
        case .tamil: return "Tamil"
        case .romanian: return "Romanian"
        case .japanese: return "Japanese"
        case .dutch: return "Dutch"
        case .vietnamese: return "Vietnamese"
        case .hindi: return "Hindi"
        case .lithuanian: return "Lithuanian"
        case .hebrew: return "Hebrew"
        case .chineseSimplified, .chineseTraditional: return "Chinese"
        }
    }

    /// Foundation locale used for dates, numbers, and layout direction.
    var locale: Locale {
        if self == .system {
            return .autoupdatingCurrent
        }
        return Locale(identifier: tag)
    }

    static func fromStored(_ value: String?) -> AppLanguage {
        let raw = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty || raw.caseInsensitiveCompare("System") == .orderedSame
            || raw.caseInsensitiveCompare("system") == .orderedSame
            || raw.caseInsensitiveCompare("device") == .orderedSame {
            return .system
        }
        // Legacy display-name values from the audio-fallback placeholder.
        if let byName = legacyDisplayNameMap[raw] {
            return byName
        }
        if let exact = AppLanguage(rawValue: raw) {
            return exact
        }
        // Tolerate underscore / case variants (pt_BR, ZH-cn, id for Indonesian).
        let normalized = raw.replacingOccurrences(of: "_", with: "-")
        if let exact = AppLanguage(rawValue: normalized) {
            return exact
        }
        if normalized.caseInsensitiveCompare("id") == .orderedSame {
            return .indonesian
        }
        if normalized.caseInsensitiveCompare("nb") == .orderedSame
            || normalized.caseInsensitiveCompare("nn") == .orderedSame {
            return .norwegian
        }
        if normalized.caseInsensitiveCompare("iw") == .orderedSame {
            return .hebrew
        }
        if let match = allCases.first(where: { $0.tag.caseInsensitiveCompare(normalized) == .orderedSame }) {
            return match
        }
        return .system
    }

    /// WatchParty: only German, English, and System default are offered.
    static var pickerLanguages: [AppLanguage] {
        [.system, .german, .english]
    }

    private static let legacyDisplayNameMap: [String: AppLanguage] = [
        "English": .english,
        "Arabic": .arabic,
        "Bulgarian": .bulgarian,
        "Chinese": .chineseSimplified,
        "Croatian": .system, // not in Android TV app set; fall back to system
        "Czech": .czech,
        "Danish": .danish,
        "Dutch": .dutch,
        "Finnish": .system,
        "French": .french,
        "German": .german,
        "Greek": .greek,
        "Hebrew": .hebrew,
        "Hindi": .hindi,
        "Hungarian": .hungarian,
        "Indonesian": .indonesian,
        "Italian": .italian,
        "Japanese": .japanese,
        "Korean": .system,
        "Norwegian": .norwegian,
        "Polish": .polish,
        "Portuguese": .portuguesePortugal,
        "Romanian": .romanian,
        "Russian": .russian,
        "Spanish": .spanish,
        "Swedish": .swedish,
        "Thai": .system,
        "Turkish": .turkish,
        "Ukrainian": .ukrainian,
        "Vietnamese": .vietnamese,
    ]
}

// MARK: - Source language mode (WatchParty device-local)

/// WatchParty: device-local stream source language filter (never synced across devices).
enum SourceLanguageMode: String, CaseIterable, Identifiable, Hashable {
    case germanOnly = "de"
    case englishOnly = "en"
    case both = "both"

    var id: String { rawValue }

    var displayLabel: String {
        let isGerman = AppLocaleManager.shared.effectiveIsGerman
        switch self {
        case .germanOnly: return isGerman ? "Nur Deutsch" : "German only"
        case .englishOnly: return isGerman ? "Nur Englisch" : "English only"
        case .both: return isGerman ? "Deutsch & Englisch" : "German & English"
        }
    }

    /// Effective mode for the title being searched / played right now:
    /// its per-title override (WatchParty "Sprache pro Titel"), else `global`.
    static var current: SourceLanguageMode {
        mode(forContentId: SourceLanguageOverrideStore.activeContentId)
    }

    /// Effective mode for a specific title / episode stream id.
    static func mode(forContentId contentId: String?) -> SourceLanguageMode {
        SourceLanguageOverrideStore.override(forContentId: contentId) ?? global
    }

    /// The device-wide setting, ignoring per-title overrides.
    static var global: SourceLanguageMode {
        if let raw = UserDefaults.standard.string(forKey: SettingsKey.sourceLanguageMode),
           let mode = SourceLanguageMode(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
            return mode
        }
        let appLang = AppLanguage.fromStored(
            UserDefaults.standard.string(forKey: SettingsKey.language)
                ?? ProfileSettings.current.string(forKey: SettingsKey.language)
        )
        return defaultForAppLanguage(appLang)
    }

    static func defaultForAppLanguage(_ language: AppLanguage) -> SourceLanguageMode {
        language == .english ? .englishOnly : .germanOnly
    }

    static func fromDisplayLabel(_ label: String) -> SourceLanguageMode? {
        allCases.first { $0.displayLabel == label }
    }

    func matchesScraperLanguages(_ languages: [String]) -> Bool {
        if self == .both { return true }
        let normalized = languages
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        if normalized.isEmpty {
            return self != .englishOnly
        }
        let supportsGerman = normalized.contains { $0 == "de" || $0 == "deu" || $0 == "ger" || $0 == "german" || $0 == "deutsch" || $0.hasPrefix("de-") }
        let supportsEnglish = normalized.contains { $0 == "en" || $0 == "eng" || $0 == "english" || $0 == "englisch" || $0.hasPrefix("en-") }
        switch self {
        case .germanOnly: return supportsGerman
        case .englishOnly: return supportsEnglish
        case .both: return true
        }
    }
}

// MARK: - Locale manager

/// Loads, persists, and applies the selected app language.
final class AppLocaleManager: ObservableObject {
    static let shared = AppLocaleManager()

    static let storageKey = SettingsKey.language

    @Published private(set) var language: AppLanguage
    @Published private(set) var sourceLanguageMode: SourceLanguageMode
    @Published private(set) var revision: UInt = 0

    var effectiveIsGerman: Bool {
        switch language {
        case .german: return true
        case .english: return false
        case .system:
            return (Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("de")
        default:
            return false
        }
    }

    private init() {
        // Device-local standard UserDefaults takes precedence over profile store.
        let standardRaw = UserDefaults.standard.string(forKey: Self.storageKey)
        let profileRaw = ProfileSettings.current.string(forKey: Self.storageKey)
        let storedSourceRaw = UserDefaults.standard.string(forKey: SettingsKey.sourceLanguageMode)
        let storedSource = storedSourceRaw.flatMap { SourceLanguageMode(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }

        let resolvedLanguage: AppLanguage
        if let standardRaw, !standardRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedLanguage = AppLanguage.fromStored(standardRaw)
        } else if let storedSource, storedSource == .englishOnly {
            resolvedLanguage = .english
        } else if let storedSource, storedSource == .germanOnly {
            resolvedLanguage = .german
        } else {
            resolvedLanguage = AppLanguage.fromStored(profileRaw)
        }

        language = resolvedLanguage
        sourceLanguageMode = storedSource ?? SourceLanguageMode.defaultForAppLanguage(resolvedLanguage)
        applyToProcess(resolvedLanguage, bumpRevision: false)
    }

    var locale: Locale { language.locale }

    var currentDisplayName: String { language.nativeDisplayName }

    /// Updates language from a stored tag (without exiting the app).
    func applyStoredTag(_ raw: String?) {
        let next = AppLanguage.fromStored(raw)
        guard next != language else { return }
        setLanguage(next, persist: true, restartApp: false)
    }

    func setLanguage(_ next: AppLanguage, persist: Bool = true, restartApp: Bool = false) {
        let previous = language
        if persist {
            UserDefaults.standard.set(next.tag, forKey: Self.storageKey)
            ProfileSettings.current.set(next.tag, forKey: Self.storageKey)
            if next == .german || next == .english {
                TmdbMetadataLanguage.selectAutomatic(in: ProfileSettings.current)
            }
            if sourceLanguageMode != .both {
                let defaultMode = SourceLanguageMode.defaultForAppLanguage(next)
                sourceLanguageMode = defaultMode
                UserDefaults.standard.set(defaultMode.rawValue, forKey: SettingsKey.sourceLanguageMode)
            }
            UserDefaults.standard.synchronize()
        }
        guard next != previous || persist else { return }
        language = next
        applyToProcess(next, bumpRevision: previous != next)
        if restartApp && next != previous {
            UserDefaults.standard.synchronize()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                exit(0)
            }
        }
    }

    func setSourceLanguageMode(_ mode: SourceLanguageMode, restartIfLanguageChanged: Bool = true) {
        if sourceLanguageMode != mode {
            sourceLanguageMode = mode
            UserDefaults.standard.set(mode.rawValue, forKey: SettingsKey.sourceLanguageMode)
            UserDefaults.standard.synchronize()
        }
        let syncedAppLanguage: AppLanguage?
        switch mode {
        case .englishOnly: syncedAppLanguage = .english
        case .germanOnly: syncedAppLanguage = .german
        case .both: syncedAppLanguage = nil
        }
        if let syncedAppLanguage, language != syncedAppLanguage {
            setLanguage(syncedAppLanguage, persist: true, restartApp: restartIfLanguageChanged)
        }
    }

    /// Re-read from the current profile store (call on app launch, profile switch, and settings sync).
    /// Keeps device-local language choice intact if set on this Apple TV, and aligns the
    /// device-local `tmdbFollowAppLanguage` flag for DE/EN without modifying synced `tmdbLanguage`.
    func reloadFromProfileStore(
        systemLanguage: String = Locale.preferredLanguages.first ?? "en"
    ) {
        let profileStore = ProfileSettings.current
        let localRaw = UserDefaults.standard.string(forKey: Self.storageKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let local = localRaw, !local.isEmpty {
            profileStore.set(local, forKey: Self.storageKey)
            let localLang = AppLanguage.fromStored(local)
            if localLang == .german || localLang == .english {
                TmdbMetadataLanguage.selectAutomatic(in: profileStore)
            }
            setLanguage(localLang, persist: false, restartApp: false)
            return
        }

        let storedSource = UserDefaults.standard.string(forKey: SettingsKey.sourceLanguageMode)
            .flatMap { SourceLanguageMode(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
        if storedSource == .englishOnly {
            profileStore.set(AppLanguage.english.tag, forKey: Self.storageKey)
            TmdbMetadataLanguage.selectAutomatic(in: profileStore)
            setLanguage(.english, persist: false, restartApp: false)
            return
        }
        if storedSource == .germanOnly {
            profileStore.set(AppLanguage.german.tag, forKey: Self.storageKey)
            TmdbMetadataLanguage.selectAutomatic(in: profileStore)
            setLanguage(.german, persist: false, restartApp: false)
            return
        }

        let storedRaw = profileStore.string(forKey: Self.storageKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let storedLang = AppLanguage.fromStored(storedRaw)
        if storedLang == .german || storedLang == .english {
            TmdbMetadataLanguage.selectAutomatic(in: profileStore)
            setLanguage(storedLang, persist: false, restartApp: false)
            return
        }

        // System app language: if tvOS itself runs in German and this device has not set
        // a local TMDB follow preference yet, follow German locally instead of staying on
        // a synced English `tmdbLanguage`.
        if storedLang == .system,
           profileStore.object(forKey: SettingsKey.tmdbFollowAppLanguage) == nil,
           systemLanguage.lowercased().hasPrefix("de") {
            TmdbMetadataLanguage.selectAutomatic(in: profileStore)
        }
        setLanguage(storedLang, persist: false, restartApp: false)
    }

    /// Call as early as possible at process start.
    static func bootstrap() {
        _ = shared
    }

    private func applyToProcess(_ language: AppLanguage, bumpRevision: Bool) {
        let defaults = UserDefaults.standard
        if language == .system {
            defaults.removeObject(forKey: "AppleLanguages")
            defaults.removeObject(forKey: "AppleLocale")
        } else {
            defaults.set([language.tag], forKey: "AppleLanguages")
            defaults.set(language.tag, forKey: "AppleLocale")
        }
        defaults.synchronize()
        L10n.reload(languageTag: language == .system ? nil : language.tag)
        if bumpRevision {
            revision &+= 1
        }
    }
}

// MARK: - L10n

/// Lightweight string table backed by `AppLanguageCatalog.json` (ported from Android).
enum L10n {
    private static var catalog: [String: [String: String]] = loadCatalog()
    private static var activeTag: String?
    private static var activeTable: [String: String] = [:]

    static func reload(languageTag: String?) {
        activeTag = languageTag
        let english = catalog["en"] ?? [:]
        let selected: [String: String]
        if let tag = languageTag, let table = catalog[tag] {
            selected = table
        } else if let preferred = Locale.preferredLanguages.first {
            // System: pick best matching catalog entry.
            let match = resolveCatalogTag(for: preferred)
            selected = catalog[match] ?? english
            activeTag = match
        } else {
            selected = english
            activeTag = "en"
        }
        // English underlay so partial locales (and tvOS-only keys) still resolve.
        var merged = english
        for (key, value) in selected where !value.isEmpty {
            merged[key] = value
        }
        activeTable = merged
    }

    static func string(_ key: String, fallback: String) -> String {
        if activeTable.isEmpty {
            reload(languageTag: AppLocaleManager.shared.language == .system
                ? nil
                : AppLocaleManager.shared.language.tag)
        }
        if let value = activeTable[key], !value.isEmpty {
            return value
        }
        return fallback
    }

    /// Formats Android-style templates (`%1$s`, `%d`) with the active locale.
    static func format(_ key: String, fallback: String, _ args: CVarArg...) -> String {
        var template = string(key, fallback: fallback)
        for index in 1...9 {
            // Keep positional indices so translators can reorder arguments for
            // languages whose grammar requires it. Foundation accepts `%1$@`
            // for objects, while Android's `%1$s` is not a valid Swift object
            // conversion specifier.
            template = template.replacingOccurrences(of: "%\(index)$s", with: "%\(index)$@")
        }
        return String(format: template, locale: AppLocaleManager.shared.locale, arguments: args)
    }

    /// Localized *display* label for stored settings option values.
    /// Storage stays English (e.g. `"Modern"`) so preferences keep working.
    static func optionLabel(_ stored: String) -> String {
        switch stored {
        case "System":
            return string("tvos_common_system", fallback: "System")
        case "None":
            return string("action_none", fallback: "None")
        case "Off":
            return string("tvos_common_off", fallback: "Off")
        case "On":
            return string("tvos_common_on", fallback: "On")
        case "Auto":
            return string("tvos_settings_option_auto", fallback: "Auto")
        case "Modern":
            return string("tvos_settings_option_modern", fallback: "Modern")
        case "Compact":
            return string("tvos_settings_option_compact", fallback: "Compact")
        case "Grid View":
            return string("tvos_settings_option_grid_view", fallback: "Grid View")
        case "Search":
            return string("nav_search", fallback: "Search")
        case "Home":
            return string("nav_home", fallback: "Home")
        case "Library":
            return string("nav_library", fallback: "Library")
        case "Default":
            return string("tvos_settings_option_default", fallback: "Default")
        case "Streaming Style":
            return string("layout_cw_sort_streaming", fallback: "Streaming Style")
        case "Separate Upcoming Row":
            return string("layout_cw_sort_separate_upcoming", fallback: "Separate Upcoming Row")
        case "Recently watched":
            return string("tvos_settings_option_recently_watched", fallback: "Recently watched")
        case "Release order":
            return string("tvos_settings_option_release_order", fallback: "Release order")
        case "Next up":
            return string("tvos_settings_option_next_up", fallback: "Next up")
        case "Highest":
            return string("tvos_settings_option_highest", fallback: "Highest")
        case "Smallest":
            return string("tvos_settings_option_smallest", fallback: "Smallest")
        case "On start/stop":
            return string("tvos_settings_option_on_start_stop", fallback: "On start/stop")
        case "Always":
            return string("tvos_settings_option_always", fallback: "Always")
        case "Conservative":
            return string("tvos_settings_option_conservative", fallback: "Conservative")
        case "Medium":
            return string("tvos_settings_option_medium", fallback: "Medium")
        case "Large":
            return string("tvos_settings_option_large", fallback: "Large")
        case "Max":
            return string("tvos_settings_option_max", fallback: "Max")
        case "Strip":
            return string("tvos_settings_option_strip", fallback: "Strip")
        case "Scale":
            return string("tvos_settings_option_scale", fallback: "Scale")
        case "Force":
            return string("tvos_settings_option_force", fallback: "Force")
        case "Movie":
            return string("type_movie", fallback: "Movie")
        case "TV", "Series":
            return string("type_series", fallback: "Series")
        case "Built-in":
            return string("tvos_settings_option_built_in", fallback: "Built-in")
        case "Top":
            return string("tvos_settings_option_top", fallback: "Top")
        case "Bottom":
            return string("tvos_settings_option_bottom", fallback: "Bottom")
        case "Quality":
            return string("tvos_settings_option_quality", fallback: "Quality")
        case "Size":
            return string("tvos_settings_option_size", fallback: "Size")
        case "Name":
            return string("tvos_settings_option_name", fallback: "Name")
        default:
            return stored
        }
    }

    private static func resolveCatalogTag(for preferred: String) -> String {
        let preferred = preferred.replacingOccurrences(of: "_", with: "-")
        if catalog[preferred] != nil { return preferred }
        // Try language-region variants used by Android.
        let lower = preferred.lowercased()
        if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower == "zh-hk" {
            return "zh-TW"
        }
        if lower.hasPrefix("zh") {
            return "zh-CN"
        }
        if lower.hasPrefix("pt-br") || lower == "pt-br" {
            return "pt-BR"
        }
        if lower.hasPrefix("pt") {
            return "pt-PT"
        }
        if lower.hasPrefix("es-419") || lower.hasPrefix("es-mx") || lower.hasPrefix("es-ar")
            || lower.hasPrefix("es-co") || lower.hasPrefix("es-cl") {
            return "es-419"
        }
        if lower.hasPrefix("nb") || lower.hasPrefix("nn") || lower.hasPrefix("no") {
            return "no"
        }
        if lower.hasPrefix("id") || lower.hasPrefix("in") {
            return "in"
        }
        if lower.hasPrefix("he") || lower.hasPrefix("iw") {
            return "he"
        }
        let lang = String(preferred.split(separator: "-").first ?? Substring(preferred))
        if catalog[lang] != nil { return lang }
        // Indonesian stored as "in" in Android resources.
        if lang == "id", catalog["in"] != nil { return "in" }
        return "en"
    }

    private static func loadCatalog() -> [String: [String: String]] {
        let candidates: [URL?] = [
            Bundle.main.url(forResource: "AppLanguageCatalog", withExtension: "json"),
            Bundle.main.url(forResource: "AppLanguageCatalog", withExtension: "json", subdirectory: "Resources"),
        ]
        for url in candidates.compactMap({ $0 }) {
            if let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode([String: [String: String]].self, from: data) {
                return decoded
            }
        }
        return [:]
    }
}

// MARK: - SwiftUI helpers

private struct AppLocaleKey: EnvironmentKey {
    static let defaultValue: Locale = AppLocaleManager.shared.locale
}

extension EnvironmentValues {
    var appLocale: Locale {
        get { self[AppLocaleKey.self] }
        set { self[AppLocaleKey.self] = newValue }
    }
}

extension View {
    /// Applies the selected app language locale and forces redraw on change.
    func appliesAppLocale() -> some View {
        modifier(AppLocaleViewModifier())
    }
}

private struct AppLocaleViewModifier: ViewModifier {
    @ObservedObject private var manager = AppLocaleManager.shared

    func body(content: Content) -> some View {
        content
            .environment(\.locale, manager.locale)
            .environment(\.layoutDirection, layoutDirection(for: manager.language))
            .environment(\.appLocale, manager.locale)
            .id(manager.revision)
    }

    private func layoutDirection(for language: AppLanguage) -> LayoutDirection {
        switch language {
        case .arabic, .hebrew:
            return .rightToLeft
        case .system:
            return Locale.Language(identifier: Locale.preferredLanguages.first ?? "en").characterDirection == .rightToLeft
                ? .rightToLeft
                : .leftToRight
        default:
            return .leftToRight
        }
    }
}
