import Foundation

/// WatchParty: marks anime filler / recap episodes.
///
/// MAL id: straight from a `mal:` id, otherwise looked up on arm-server
/// (the same mapping service the calendar's AniList lookup uses) from the
/// kitsu / anilist / TMDB / IMDb id. The episode list then comes from our own
/// server (`/v1/anime/filler`, which caches Jikan for 7 days).
/// Anything that cannot be resolved simply shows no badges.
@MainActor
enum AnimeFillerService {
    private struct Resolved {
        let malId: Int
        /// true when the title's own episode numbers are the MAL numbers
        /// (kitsu/anilist/mal ids are one entry per cour); false for TMDB/IMDb
        /// titles, which are counted through all regular seasons instead.
        let perCour: Bool
    }

    private static let fillerEndpoint = "https://sync.mudworld.space/v1/anime/filler"
    private static let armEndpoint = "https://arm.haglund.dev/api/v2"

    /// nil value = looked up, nothing found.
    private static var resolvedByMeta: [String: Resolved?] = [:]
    private static var episodesByMal: [Int: [Int: String]] = [:]
    private static var inFlight: [String: Task<Resolved?, Never>] = [:]

    static var isSkipEnabled: Bool {
        ProfileSettings.current.bool(forKey: SettingsKey.skipAnimeFiller)
    }

    /// "season:episode" → "filler" / "recap" for the given episode list.
    static func kinds(for meta: NuvioMeta, episodes: [NuvioVideo]) async -> [String: String] {
        guard meta.isSeries, !episodes.isEmpty else { return [:] }
        if resolvedByMeta[meta.id] == nil {
            guard looksLikeAnime(meta) else {
                resolvedByMeta[meta.id] = .some(nil)
                return [:]
            }
            let task: Task<Resolved?, Never>
            if let running = inFlight[meta.id] {
                task = running
            } else {
                task = Task { await AnimeFillerService.resolve(meta: meta) }
                inFlight[meta.id] = task
            }
            let resolved = await task.value
            inFlight[meta.id] = nil
            resolvedByMeta[meta.id] = .some(resolved)
        }
        return cachedKinds(metaId: meta.id, episodes: episodes) ?? [:]
    }

    /// Synchronous read for the player's next-episode logic; nil while the
    /// title has not been looked up yet in this app session.
    static func cachedKinds(metaId: String, episodes: [NuvioVideo]) -> [String: String]? {
        guard let entry = resolvedByMeta[metaId] else { return nil }
        guard let resolved = entry, let byNumber = episodesByMal[resolved.malId] else { return [:] }
        let regular = episodes
            .filter { $0.season > 0 }
            .sorted { ($0.season, $0.episode) < ($1.season, $1.episode) }
        var result: [String: String] = [:]
        var absolute = 0
        var seen = Set<String>()
        for video in regular {
            let key = "\(video.season):\(video.episode)"
            guard seen.insert(key).inserted else { continue }
            absolute += 1
            let number = resolved.perCour ? video.episode : absolute
            if let kind = byNumber[number], kind == "filler" || kind == "recap" {
                result[key] = kind
            }
        }
        return result
    }

    /// Episode ids the player should skip when "Skip filler" is on.
    static func skippableEpisodeIDs(metaId: String, episodes: [NuvioVideo]) -> Set<String> {
        guard isSkipEnabled, let kinds = cachedKinds(metaId: metaId, episodes: episodes), !kinds.isEmpty else {
            return []
        }
        var ids = Set<String>()
        for video in episodes where kinds["\(video.season):\(video.episode)"] != nil {
            ids.insert(video.id)
        }
        return ids
    }

    // MARK: - Lookup

    private static func looksLikeAnime(_ meta: NuvioMeta) -> Bool {
        let id = meta.id.lowercased()
        if id.hasPrefix("mal:") || id.hasPrefix("kitsu:") || id.hasPrefix("anilist:") { return true }
        let genres = (meta.genres ?? []).map { $0.lowercased() }
        guard genres.contains(where: { $0.contains("anim") }) else { return false }
        let country = (meta.country ?? "").lowercased()
        let language = (meta.language ?? "").lowercased()
        if country.isEmpty && language.isEmpty { return true }
        return country.contains("jp") || country.contains("japan") || country.contains("japon")
            || language.contains("ja") || language.contains("japan")
    }

    private static func resolve(meta: NuvioMeta) async -> Resolved? {
        let ids = CustomPosterURLResolver.extractIDs(from: meta)
        var malIds: [Int] = []
        var perCour = true
        if let mal = ids.malId.flatMap({ Int(AnimeFillerService.firstComponent($0)) }) {
            malIds = [mal]
        } else if let kitsu = ids.kitsuId {
            malIds = await armMalIds(path: "ids", query: [("source", "kitsu"), ("id", firstComponent(kitsu))])
        } else if let anilist = ids.anilistId {
            malIds = await armMalIds(path: "ids", query: [("source", "anilist"), ("id", firstComponent(anilist))])
        } else {
            perCour = false
            if let tmdb = ids.tmdbId {
                malIds = await armMalIds(path: "themoviedb", query: [("id", tmdb)])
            }
            if malIds.isEmpty, let imdb = ids.imdbId, imdb.hasPrefix("tt") {
                malIds = await armMalIds(path: "imdb", query: [("id", imdb)])
            }
        }
        // Several MAL entries (one per cour) can't be mapped to TMDB seasons
        // reliably: show nothing rather than wrong badges.
        guard malIds.count == 1, let malId = malIds.first else { return nil }
        if episodesByMal[malId] == nil {
            guard let episodes = await fetchFillerList(malId: malId) else { return nil }
            episodesByMal[malId] = episodes
        }
        return Resolved(malId: malId, perCour: perCour)
    }

    private static func firstComponent(_ value: String) -> String {
        value.split(separator: ":").first.map(String.init) ?? value
    }

    private static func armMalIds(path: String, query: [(String, String)]) async -> [Int] {
        guard var components = URLComponents(string: "\(armEndpoint)/\(path)") else { return [] }
        components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let answer = try? await URLSession.shared.data(for: request),
              let http = answer.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let object = try? JSONSerialization.jsonObject(with: answer.0, options: [.fragmentsAllowed]) else {
            return []
        }
        let list: [[String: Any]]
        if let array = object as? [[String: Any]] {
            list = array
        } else if let single = object as? [String: Any] {
            list = [single]
        } else {
            return []
        }
        var seen = Set<Int>()
        var result: [Int] = []
        for entry in list {
            let value: Int?
            if let number = entry["myanimelist"] as? Int {
                value = number
            } else if let text = entry["myanimelist"] as? String {
                value = Int(text)
            } else {
                value = nil
            }
            if let value, seen.insert(value).inserted {
                result.append(value)
            }
        }
        return result
    }

    private static func fetchFillerList(malId: Int) async -> [Int: String]? {
        guard var components = URLComponents(string: fillerEndpoint) else { return nil }
        components.queryItems = [URLQueryItem(name: "mal", value: String(malId))]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let answer = try? await URLSession.shared.data(for: request),
              let http = answer.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: answer.0) as? [String: Any],
              let episodes = root["episodes"] as? [String: Any] else {
            return nil
        }
        var result: [Int: String] = [:]
        for (key, value) in episodes {
            guard let number = Int(key), let kind = value as? String else { continue }
            result[number] = kind.lowercased()
        }
        return result
    }
}
