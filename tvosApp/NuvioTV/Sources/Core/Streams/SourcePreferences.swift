import Foundation

/// WatchParty: learns which providers this profile watches (same idea as the PC's SmartStreamSelector).
///
/// Every stream that starts playing is remembered per series and overall: provider (the plugin or add-on name,
/// e.g. "Aniworld"), format (MP4 / HLS) and language. `bonus(for:seriesKey:)` turns that into extra points for
/// `SmartPlaybackSelector.rankedStreams`, so the next episode comes from the same provider as the last one and
/// new titles start with the providers watched most. Direct MP4 files are preferred over HLS. Episodes split for
/// German TV come as "Teil 1/2" and "Teil 2/2" from the plugins: automatic picks never start with a later part,
/// unless the player asks for exactly that part (`wantedPartLabel`).
enum SourcePreferences {
    enum Format: String, Codable { case mp4, hls, torrent, unknown }

    struct SeriesEntry: Codable {
        var lastProvider: String?
        var lastFormat: String?
        var providerPlays: [String: Int] = [:]
        var updated: Date = .distantPast
    }

    struct ProviderEntry: Codable {
        var plays: Int = 0
        var mp4Plays: Int = 0
        var lastPlay: Date = .distantPast
    }

    struct Snapshot: Codable {
        var series: [String: SeriesEntry] = [:]
        var providers: [String: ProviderEntry] = [:]
    }

    private static let key = "watchparty.sourcePreferences.v1"
    private static let maxSeries = 400
    private static let lock = NSLock()

    /// Set by the player while it looks for the next part of a split episode ("Teil 2/2").
    static var wantedPartLabel: String?

    // MARK: - Reading a stream

    static func providerKey(_ stream: NuvioStream) -> String {
        let raw = stream.addonName ?? stream.name?.components(separatedBy: " · ").first ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func format(_ stream: NuvioStream) -> Format {
        if stream.directURL == nil, stream.infoHash != nil { return .torrent }
        let url = (stream.directURL ?? stream.url ?? "").lowercased()
        if url.contains(".m3u8") || url.contains("/hls") { return .hls }
        if url.range(of: #"\.(mp4|m4v|mkv|webm|mov)(\?|#|$|/)"#, options: .regularExpression) != nil { return .mp4 }
        let text = [stream.name, stream.description, stream.filename].compactMap { $0 }.joined(separator: " ")
        if text.range(of: #"\bHLS\b|m3u8"#, options: [.regularExpression, .caseInsensitive]) != nil { return .hls }
        if text.range(of: #"\bMP4\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return .mp4 }
        return .unknown
    }

    /// (part, total) for "Teil 2/2", nil otherwise.
    static func splitPart(_ text: String?) -> (part: Int, total: Int)? {
        guard let text,
              let range = text.range(of: #"Teil (\d+)/(\d+)"#, options: .regularExpression) else { return nil }
        let numbers = text[range].dropFirst(5).split(separator: "/").compactMap { Int($0) }
        guard numbers.count == 2 else { return nil }
        return (numbers[0], numbers[1])
    }

    /// "Teil 2/2" when the stream named [name] is part 1 of 2; nil when it is no split episode or the last part.
    static func nextPartLabel(after name: String?) -> String? {
        guard let part = splitPart(name), part.part < part.total else { return nil }
        return "Teil \(part.part + 1)/\(part.total)"
    }

    // MARK: - Scoring

    /// Extra ranking points; sized to decide between links of similar quality (the German plugins all have
    /// unknown resolution), not to beat a clearly better resolution.
    static func bonus(for stream: NuvioStream, seriesKey: String?, profileId: String? = nil) -> Int {
        let name = stream.name ?? ""
        if let wanted = wantedPartLabel {
            if name.contains(wanted) { return 5_000_000 }
        } else if let part = splitPart(name), part.part > 1 {
            return -1_000_000
        }
        let data = load(profileId: profileId)
        let provider = Self.providerKey(stream)
        let fmt = Self.format(stream)
        var score = 0
        switch fmt {
        case .mp4: score += 8_000
        case .unknown: score += 3_000
        case .hls: score += 0
        case .torrent: score -= 5_000
        }
        let sourceMode = SourceLanguageMode.current
        let preferGerman: Bool
        switch sourceMode {
        case .germanOnly: preferGerman = true
        case .englishOnly: preferGerman = false
        case .both:
            let localLang = AppLanguage.fromStored(UserDefaults.standard.string(forKey: SettingsKey.language))
            preferGerman = localLang != .english
        }
        switch StreamLanguageClassifier.classify(stream) {
        case .german: score += preferGerman ? 6_000 : 0
        case .germanSubtitled: score += preferGerman ? 2_000 : 0
        case .unknown: break
        case .other: score += preferGerman ? -6_000 : 0
        }
        if let seriesKey, let series = data.series[normalizedSeriesKey(seriesKey)] {
            if series.lastProvider == provider { score += 60_000 }
            score += min(series.providerPlays[provider] ?? 0, 6) * 2_000
            if series.lastFormat == fmt.rawValue { score += 3_000 }
        }
        if let entry = data.providers[provider] {
            score += min(entry.plays, 30) * 600
        }
        return score
    }

    // MARK: - Remembering

    static func record(seriesKey: String?, stream: NuvioStream, profileId: String? = nil) {
        let provider = Self.providerKey(stream)
        guard !provider.isEmpty else { return }
        let fmt = Self.format(stream)
        lock.lock()
        defer { lock.unlock() }
        var data = loadUnlocked(profileId: profileId)
        var entry = data.providers[provider] ?? ProviderEntry()
        entry.plays += 1
        if fmt == .mp4 { entry.mp4Plays += 1 }
        entry.lastPlay = Date()
        data.providers[provider] = entry
        if let seriesKey {
            let key = normalizedSeriesKey(seriesKey)
            var series = data.series[key] ?? SeriesEntry()
            series.lastProvider = provider
            series.lastFormat = fmt.rawValue
            series.providerPlays[provider, default: 0] += 1
            series.updated = Date()
            data.series[key] = series
            if data.series.count > maxSeries {
                let keep = data.series.sorted { $0.value.updated > $1.value.updated }.prefix(maxSeries)
                data.series = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
            }
        }
        if let encoded = try? JSONEncoder().encode(data) {
            store(profileId: profileId).set(encoded, forKey: key)
        }
    }

    // MARK: - Storage

    /// "tt0131179:1:52" and "tt0131179" are the same series.
    private static func normalizedSeriesKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        if parts.count >= 3, Int(parts[parts.count - 1]) != nil, Int(parts[parts.count - 2]) != nil {
            return parts.dropLast(2).joined(separator: ":")
        }
        return trimmed
    }

    private static func store(profileId: String?) -> UserDefaults {
        profileId.map { ProfileSettings.store(for: $0) } ?? ProfileSettings.current
    }

    static func load(profileId: String? = nil) -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked(profileId: profileId)
    }

    private static func loadUnlocked(profileId: String?) -> Snapshot {
        guard let raw = store(profileId: profileId).data(forKey: key),
              let decoded = try? JSONDecoder().decode(Snapshot.self, from: raw) else { return Snapshot() }
        return decoded
    }
}
