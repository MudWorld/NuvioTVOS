import Foundation

/// WatchParty: cross-device source history ("Zuletzt genutzt").
///
/// When a stream really plays for ~20 s, the Apple TV reports provider, stream name, language, quality and device to
/// the sync server (per profile, RPC `sync_push_source_history`). The source picker loads the newest entries of the
/// same title (`sync_pull_source_history`) and shows up to three of them in front of the add-on filter chips, so a
/// source used yesterday on the iPad is one click away here (and the other way round).
struct SourceHistoryEntry: Decodable, Equatable, Identifiable {
    let contentId: String
    let season: Int?
    let episode: Int?
    let provider: String
    let streamName: String
    let quality: String?
    let language: String?
    let device: String?
    let platform: String?
    let watchedMs: Int64?

    var id: String { "\(provider.lowercased())|\(streamName)|\(season ?? -1)|\(episode ?? -1)" }
}

@MainActor
enum SourceHistoryStore {
    private struct Pending {
        let metaId: String
        let stream: NuvioStream
        let startedAt: Date
    }

    private static var pending: Pending?

    /// Called when a stream is handed to the player.
    static func notePlaybackStarted(metaId: String, stream: NuvioStream) {
        guard !stream.isNotPlayable else { return }
        if let url = stream.url, !url.isEmpty, !url.lowercased().hasPrefix("http") { return } // local file, not a source
        pending = Pending(metaId: metaId, stream: stream, startedAt: Date())
    }

    /// Called from the player's periodic progress save while playing; reports the source once, after 20 s.
    static func confirmPlaying(metaId: String?, season: Int?, episode: Int?) {
        guard let current = pending, let metaId, current.metaId == metaId,
              Date().timeIntervalSince(current.startedAt) >= 20 else { return }
        pending = nil
        let stream = current.stream
        let provider = providerName(stream)
        let name = displayName(stream)
        guard !provider.isEmpty, !name.isEmpty else { return }
        var entry: [String: Any] = [
            "content_id": metaId,
            "provider": provider,
            "stream_name": name,
            "quality": quality(stream),
            "language": language(stream),
            "device": "Apple TV",
            "platform": "tvOS",
            "watched_ms": Int64(Date().timeIntervalSince1970 * 1000)
        ]
        if let season { entry["season"] = season }
        if let episode { entry["episode"] = episode }
        Task { await NuvioSyncManager.current?.pushSourceHistory(entry: entry) }
    }

    static func load(metaId: String, season: Int?, episode: Int?) async -> [SourceHistoryEntry] {
        await NuvioSyncManager.current?.pullSourceHistory(contentId: metaId, season: season, episode: episode) ?? []
    }

    // MARK: - labels shared with the other apps (same rules as SourceHistory.kt)

    static func providerName(_ stream: NuvioStream) -> String {
        let raw = stream.addonName ?? stream.name?.components(separatedBy: " · ").first ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func displayName(_ stream: NuvioStream) -> String {
        let raw = (stream.name?.isEmpty == false ? stream.name : stream.description) ?? ""
        let joined = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        return String(joined.prefix(160))
    }

    static func language(_ stream: NuvioStream) -> String {
        let text = [stream.name, stream.description, stream.addonName].compactMap { $0 }.joined(separator: " ").lowercased()
        if text.contains("omu") || text.contains("ger sub") || text.contains("gersub") || text.contains("untertitel") { return "OmU" }
        if text.contains("deutsch") || text.contains("german") || text.contains("gerdub") || text.contains("[de") || text.contains(" de ") || text.contains("🇩🇪") { return "DE" }
        if text.contains("english") || text.contains("(en)") || text.contains("[en") || text.contains("🇬🇧") || text.contains("🇺🇸") { return "EN" }
        return ""
    }

    static func quality(_ stream: NuvioStream) -> String {
        let text = [stream.name, stream.description].compactMap { $0 }.joined(separator: " ").lowercased()
        for q in ["2160p", "4k", "1440p", "1080p", "720p", "480p", "360p"] where text.contains(q) {
            return q == "4k" ? "2160p" : q
        }
        return ""
    }

    /// The stream of the current search that matches an entry: same provider and name, else same provider and language.
    static func match(_ entry: SourceHistoryEntry, in streams: [NuvioStream]) -> NuvioStream? {
        let provider = entry.provider.trimmingCharacters(in: .whitespaces).lowercased()
        let sameProvider = streams.filter { providerName($0).lowercased() == provider && !$0.isNotPlayable }
        if let exact = sameProvider.first(where: { displayName($0) == entry.streamName }) { return exact }
        if let lang = entry.language, !lang.isEmpty, let byLanguage = sameProvider.first(where: { language($0) == lang }) {
            return byLanguage
        }
        return nil
    }

    static func chipTitle(_ entry: SourceHistoryEntry, currentSeason: Int?, currentEpisode: Int?) -> String {
        let english = (Locale.preferredLanguages.first ?? "de").hasPrefix("en")
        var parts = [entry.provider, String(entry.streamName.prefix(28))]
        if let lang = entry.language, !lang.isEmpty { parts.append(lang) }
        var title = parts.joined(separator: " · ")
        var info: [String] = []
        if let ep = entry.episode, entry.season != currentSeason || ep != currentEpisode {
            info.append(entry.season.map { "S\($0) E\(ep)" } ?? "E\(ep)")
        }
        if let ms = entry.watchedMs {
            let days = max(0, Int((Date().timeIntervalSince1970 * 1000 - Double(ms)) / 86_400_000))
            switch days {
            case 0: info.append(english ? "today" : "heute")
            case 1: info.append(english ? "yesterday" : "gestern")
            default: info.append(english ? "\(days) days ago" : "vor \(days) Tagen")
            }
        }
        if let device = entry.device, !device.isEmpty { info.append(device) }
        if !info.isEmpty { title += " (" + info.joined(separator: ", ") + ")" }
        return "↺ " + title
    }
}
