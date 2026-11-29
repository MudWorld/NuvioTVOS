import Foundation

/// WatchParty: TMDB's search in the TMDB language (German), merged in front of the add-on search results.
///
/// Cinemeta and the Nuvio catalog only know English titles, so "Die Eiskönigin" found nothing useful. TMDB searches
/// translated titles too. Results carry their IMDb id (from `external_ids`) where TMDB has one, so they open the same
/// details page, streams and watch progress as add-on results, and the search de-duplication merges them.
enum TmdbLocalizedSearch {
    private struct SearchItem: Decodable {
        let id: Int
        let title: String?
        let name: String?
        let overview: String?
        let poster_path: String?
        let backdrop_path: String?
        let release_date: String?
        let first_air_date: String?
        let popularity: Double?
        let vote_average: Double?
    }

    private struct SearchResponse: Decodable { let results: [SearchItem]? }
    private struct ExternalIds: Decodable { let imdb_id: String? }

    static func search(query: String, limit: Int = 12) async -> [NuvioMeta] {
        let store = ProfileSettings.current
        guard (store.object(forKey: SettingsKey.tmdbEnabled) as? Bool) ?? false,
              let apiKey = TmdbDetailsService.currentApiKey else { return [] }
        let language = TmdbDetailsService.preferredLanguage
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, !language.lowercased().hasPrefix("en") else { return [] }

        async let movies = searchType("movie", query: trimmed, language: language, apiKey: apiKey)
        async let shows = searchType("tv", query: trimmed, language: language, apiKey: apiKey)
        let combined = (await movies + shows)
            .sorted { ($0.item.popularity ?? 0) > ($1.item.popularity ?? 0) }
            .prefix(limit)

        return await withTaskGroup(of: (Int, NuvioMeta?).self) { group in
            for (index, entry) in combined.enumerated() {
                group.addTask {
                    let imdb = await imdbId(tmdbId: entry.item.id, type: entry.type, apiKey: apiKey)
                    return (index, meta(from: entry.item, type: entry.type, imdbId: imdb))
                }
            }
            var results: [(Int, NuvioMeta)] = []
            for await (index, meta) in group {
                if let meta { results.append((index, meta)) }
            }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private static func searchType(_ type: String, query: String, language: String, apiKey: String) async -> [(item: SearchItem, type: String)] {
        var components = URLComponents(string: "https://api.themoviedb.org/3/search/\(type)")
        components?.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "include_adult", value: "false"),
        ]
        guard let url = components?.url,
              let response: SearchResponse = await fetch(url) else { return [] }
        return (response.results ?? []).map { ($0, type) }
    }

    private static func imdbId(tmdbId: Int, type: String, apiKey: String) async -> String? {
        guard let url = URL(string: "https://api.themoviedb.org/3/\(type)/\(tmdbId)/external_ids?api_key=\(apiKey)"),
              let ids: ExternalIds = await fetch(url),
              let imdb = ids.imdb_id?.trimmingCharacters(in: .whitespacesAndNewlines),
              imdb.hasPrefix("tt") else { return nil }
        return imdb
    }

    private static func fetch<T: Decodable>(_ url: URL) async -> T? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let result = try? await URLSession.shared.data(for: request),
              let http = result.1 as? HTTPURLResponse, 200..<300 ~= http.statusCode else { return nil }
        return try? JSONDecoder().decode(T.self, from: result.0)
    }

    private static func meta(from item: SearchItem, type: String, imdbId: String?) -> NuvioMeta? {
        let title = (item.title ?? item.name)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }
        let date = item.release_date ?? item.first_air_date
        let year = date.flatMap { $0.count >= 4 ? Int($0.prefix(4)) : nil }
        return NuvioMeta(
            id: imdbId ?? "tmdb:\(item.id)",
            name: title,
            description: item.overview?.isEmpty == false ? item.overview : nil,
            posterUrl: item.poster_path.map { "https://image.tmdb.org/t/p/w500\($0)" },
            backgroundUrl: item.backdrop_path.map { "https://image.tmdb.org/t/p/w1280\($0)" },
            logoUrl: nil,
            imdbId: imdbId,
            tmdbId: item.id,
            type: type == "movie" ? "movie" : "series",
            year: year,
            genres: nil,
            rating: item.vote_average,
            releaseInfo: year.map(String.init),
            runtime: nil,
            cast: nil,
            director: nil,
            writer: nil,
            certification: nil,
            country: nil,
            language: nil,
            released: date,
            status: nil,
            videos: nil,
            trailerYtIds: nil,
            externalRatings: nil,
            posterShape: nil,
            isFromAddon: nil,
            landscapePosterUrl: nil
        )
    }
}
