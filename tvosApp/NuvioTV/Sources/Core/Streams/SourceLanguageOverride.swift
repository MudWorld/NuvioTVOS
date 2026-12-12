import Foundation

extension Notification.Name {
    /// WatchParty: a title's DE/EN source language override changed.
    static let sourceLanguageOverrideDidChange = Notification.Name("watchparty.sourceLanguageOverride.changed")
}

/// WatchParty: per-title DE/EN source language ("Sprache pro Titel").
///
/// Stored locally per profile and title, never synced and never touching the
/// app language (so no restart). `SourceLanguageMode.current` reads the
/// override of the title that is being searched / played right now
/// (`activeContentId`, set by Details and by every stream search), so all
/// existing readers (plugins, stream filter, smart selection, last link)
/// follow it without extra parameters.
enum SourceLanguageOverrideStore {
    private static let storageKey = "watchparty.sourceLanguageOverrides.v1"
    private static let lock = NSLock()
    private static var _activeContentId: String?

    /// Title (or episode stream id) whose sources are being looked at now.
    static var activeContentId: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _activeContentId
        }
        set {
            let clean = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            lock.lock()
            _activeContentId = (clean?.isEmpty ?? true) ? nil : clean
            lock.unlock()
        }
    }

    /// Override for a title, episode stream id ("tt123:1:5") or meta id.
    static func override(forContentId contentId: String?) -> SourceLanguageMode? {
        guard let contentId else { return nil }
        let candidates = candidateKeys(for: contentId)
        guard !candidates.isEmpty else { return nil }
        lock.lock()
        let map = loadMap()
        lock.unlock()
        for key in candidates {
            if let raw = map[key], let mode = SourceLanguageMode(rawValue: raw) {
                return mode
            }
        }
        return nil
    }

    static func override(for meta: NuvioMeta) -> SourceLanguageMode? {
        for key in metaKeys(meta) {
            if let mode = override(forContentId: key) { return mode }
        }
        return nil
    }

    /// `nil` removes the override (title follows the global setting again).
    static func setOverride(_ mode: SourceLanguageMode?, for meta: NuvioMeta) {
        let keys = metaKeys(meta)
        guard !keys.isEmpty else { return }
        lock.lock()
        var map = loadMap()
        for key in keys {
            if let mode {
                map[key] = mode.rawValue
            } else {
                map.removeValue(forKey: key)
            }
        }
        ProfileSettings.current.set(map, forKey: storageKey)
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .sourceLanguageOverrideDidChange, object: meta.id)
        }
    }

    // MARK: - Keys

    private static func loadMap() -> [String: String] {
        (ProfileSettings.current.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
    }

    /// Every id a stream search for this title may use.
    private static func metaKeys(_ meta: NuvioMeta) -> [String] {
        var keys: [String] = []
        func add(_ value: String?) {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty, !keys.contains(value) else { return }
            keys.append(value)
        }
        add(meta.id)
        add(meta.imdbId)
        if let tmdb = meta.tmdbId, tmdb > 0 { add("tmdb:\(tmdb)") }
        add(meta.streamId)
        return keys
    }

    /// "tt123:1:5" → ["tt123:1:5", "tt123"]; "tmdb:42:2:3" → [..., "tmdb:42"].
    private static func candidateKeys(for contentId: String) -> [String] {
        let clean = contentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        var keys = [clean]
        let parts = clean.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts.count >= 3,
           Int(parts[parts.count - 1]) != nil,
           Int(parts[parts.count - 2]) != nil {
            let base = parts.dropLast(2).joined(separator: ":")
            if !base.isEmpty { keys.append(base) }
        }
        return keys
    }
}
