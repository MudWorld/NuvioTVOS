import Foundation

// WatchParty friends list: models of the server answers (server side: friends.py, RPCs friends_*).
// Every field is read leniently, so a missing or new field never hides the whole list.

extension KeyedDecodingContainer {
    fileprivate func lenient<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }

    fileprivate func lenientOptional<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}

/// A film, series or episode as the friends feature sends it around.
struct FriendMedia: Decodable, Equatable, Hashable {
    var type = ""
    var metaID = ""
    var metaType = ""
    var title = ""
    var episodeTitle: String? = nil
    var poster: String? = nil
    var background: String? = nil
    var releaseInfo: String? = nil
    var description: String? = nil
    var season: Int? = nil
    var episode: Int? = nil

    enum CodingKeys: String, CodingKey {
        case type, title, poster, background, description, season, episode
        case metaID = "meta_id", metaType = "meta_type"
        case episodeTitle = "episode_title", releaseInfo = "release_info"
    }

    var key: String { "\(metaID)|\(season.map(String.init) ?? "")|\(episode.map(String.init) ?? "")" }
    var contentType: String { metaType.isEmpty ? type : metaType }

    /// Request body; absent fields are left out.
    var json: [String: Any] {
        var out: [String: Any] = ["type": type, "meta_id": metaID, "meta_type": metaType, "title": title]
        if let episodeTitle { out["episode_title"] = episodeTitle }
        if let poster { out["poster"] = poster }
        if let background { out["background"] = background }
        if let releaseInfo { out["release_info"] = releaseInfo }
        if let description { out["description"] = description }
        if let season { out["season"] = season }
        if let episode { out["episode"] = episode }
        return out
    }

    /// Card for the home rows and the title page.
    var meta: NuvioMeta {
        NuvioMeta(
            id: metaID, name: title, description: description, posterUrl: poster, backgroundUrl: background,
            imdbId: NuvioMeta.canonicalImdbID(from: metaID), type: contentType, releaseInfo: releaseInfo
        )
    }
}

extension FriendMedia {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            type: c.lenient(.type, ""), metaID: c.lenient(.metaID, ""), metaType: c.lenient(.metaType, ""),
            title: c.lenient(.title, ""), episodeTitle: c.lenientOptional(.episodeTitle),
            poster: c.lenientOptional(.poster), background: c.lenientOptional(.background),
            releaseInfo: c.lenientOptional(.releaseInfo), description: c.lenientOptional(.description),
            season: c.lenientOptional(.season), episode: c.lenientOptional(.episode)
        )
    }

    /// The whole title for recommendations and the shared list, not one episode.
    init(meta: NuvioMeta) {
        let kind = meta.isSeries ? "series" : "movie"
        self.init(
            type: kind, metaID: meta.streamId, metaType: kind, title: meta.name, poster: meta.posterUrl,
            background: meta.backgroundUrl, releaseInfo: meta.releaseInfo ?? meta.year.map(String.init),
            description: meta.description
        )
    }
}

struct FriendPerson: Decodable, Equatable, Identifiable {
    var userID = ""
    var username = ""
    var name = ""
    var avatarURL: String? = nil
    var avatarColor: String? = nil

    var id: String { userID }

    enum CodingKeys: String, CodingKey {
        case username, name, userID = "user_id", avatarURL = "avatar_url", avatarColor = "avatar_color"
    }
}

extension FriendPerson {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            userID: c.lenient(.userID, ""), username: c.lenient(.username, ""), name: c.lenient(.name, ""),
            avatarURL: c.lenientOptional(.avatarURL), avatarColor: c.lenientOptional(.avatarColor)
        )
    }
}

struct FriendActivity: Decodable, Equatable {
    var media = FriendMedia()
    var positionMs: Int64 = 0
    var durationMs: Int64 = 0
    var paused = false
    var at: Int64 = 0

    enum CodingKeys: String, CodingKey {
        case media, paused, at, positionMs = "position_ms", durationMs = "duration_ms"
    }

    /// 0...1, or nil when the length is unknown. `serverNowMs` moves a running title forward.
    func progress(serverNowMs: Int64) -> Double? {
        guard durationMs > 0 else { return nil }
        let moved = paused ? 0 : min(max(serverNowMs - at, 0), 5 * 60_000)
        return min(max(Double(positionMs + moved) / Double(durationMs), 0), 1)
    }
}

extension FriendActivity {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            media: c.lenient(.media, FriendMedia()), positionMs: c.lenient(.positionMs, 0),
            durationMs: c.lenient(.durationMs, 0), paused: c.lenient(.paused, false), at: c.lenient(.at, 0)
        )
    }
}

/// The title a friend watched last, and when.
struct FriendLastWatched: Decodable, Equatable {
    var media = FriendMedia()
    var at: Int64 = 0

    enum CodingKeys: String, CodingKey { case media, at }
}

extension FriendLastWatched {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(media: c.lenient(.media, FriendMedia()), at: c.lenient(.at, 0))
    }
}

enum FriendStatus: String, Decodable, CaseIterable {
    case watching, online, offline

    fileprivate var order: Int {
        switch self {
        case .watching: return 0
        case .online: return 1
        case .offline: return 2
        }
    }
}

struct Friend: Decodable, Equatable, Identifiable {
    var person = FriendPerson()
    var status = FriendStatus.offline
    var activity: FriendActivity? = nil
    var lastSeenMs: Int64? = nil
    var lastWatched: FriendLastWatched? = nil
    /// Names of the others in the watch party, empty when alone in it, nil without one.
    var party: [String]? = nil
    /// The device can answer "may I watch along?".
    var canAsk = false
    var unread = 0

    var id: String { person.userID }
    var name: String { person.name }
    var isOnline: Bool { status != .offline }

    enum CodingKeys: String, CodingKey {
        case status, activity, party, unread
        case lastSeenMs = "last_seen_ms", lastWatched = "last_watched", canAsk = "can_ask"
    }
}

extension Friend {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            person: try FriendPerson(from: decoder), status: c.lenient(.status, .offline),
            activity: c.lenientOptional(.activity), lastSeenMs: c.lenientOptional(.lastSeenMs),
            lastWatched: c.lenientOptional(.lastWatched), party: c.lenientOptional(.party),
            canAsk: c.lenient(.canAsk, false), unread: c.lenient(.unread, 0)
        )
    }
}

struct FriendStatusEvent: Decodable {
    let state: Friend
    let serverTimeMs: Int64?

    enum CodingKeys: String, CodingKey { case serverTimeMs = "server_time_ms" }

    init(from decoder: Decoder) throws {
        state = try Friend(from: decoder)
        serverTimeMs = try decoder.container(keyedBy: CodingKeys.self).lenientOptional(.serverTimeMs)
    }
}

enum FriendsVisibility: String, CaseIterable {
    case all, online, hidden
}

struct FriendsMe: Decodable, Equatable {
    var userID = ""
    var username = ""
    var name = ""
    var visibility = FriendsVisibility.all.rawValue
    var shareLibrary = true

    enum CodingKeys: String, CodingKey {
        case username, name, visibility, userID = "user_id", shareLibrary = "share_library"
    }
}

extension FriendsMe {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            userID: c.lenient(.userID, ""), username: c.lenient(.username, ""), name: c.lenient(.name, ""),
            visibility: c.lenient(.visibility, FriendsVisibility.all.rawValue), shareLibrary: c.lenient(.shareLibrary, true)
        )
    }
}

struct FriendInvite: Decodable, Equatable, Identifiable {
    var id = ""
    /// "ask" = someone wants to watch along with me, "invite" = I may join their watch party.
    var kind = ""
    var from = FriendPerson()
    var media: FriendMedia? = nil
    var code: String? = nil
    /// Id of my own question that this invitation answers.
    var answers: String? = nil

    var isAsk: Bool { kind == "ask" }

    enum CodingKeys: String, CodingKey { case id, kind, from, media, code, answers }
}

extension FriendInvite {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: c.lenient(.id, ""), kind: c.lenient(.kind, ""), from: c.lenient(.from, FriendPerson()),
            media: c.lenientOptional(.media), code: c.lenientOptional(.code), answers: c.lenientOptional(.answers)
        )
    }
}

struct FriendsSnapshot: Decodable {
    let me: FriendsMe
    let friends: [Friend]
    let incoming: [FriendPerson]
    let outgoing: [FriendPerson]
    let invites: [FriendInvite]
    let serverTimeMs: Int64?

    enum CodingKeys: String, CodingKey {
        case me, friends, incoming, outgoing, invites, serverTimeMs = "server_time_ms"
    }

    /// `me` is required: an answer without it is not the friends state and must not empty the list.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        me = try c.decode(FriendsMe.self, forKey: .me)
        friends = c.lenient(.friends, [])
        incoming = c.lenient(.incoming, [])
        outgoing = c.lenient(.outgoing, [])
        invites = c.lenient(.invites, [])
        serverTimeMs = c.lenientOptional(.serverTimeMs)
    }
}

struct FriendMessage: Decodable, Equatable, Identifiable {
    static let recommendKind = "recommend"

    var serverID: Int64 = 0
    var sender = ""
    var target = ""
    var kind = "text"
    var body = ""
    var media: FriendMedia? = nil
    var clientID: String? = nil
    var sentAt: Int64 = 0
    var read = false
    var mine = false
    /// Only local: not confirmed by the server yet, or refused.
    var pending = false
    var failed = false

    var id: String { clientID ?? "id-\(serverID)" }
    var friendID: String { mine ? target : sender }

    enum CodingKeys: String, CodingKey {
        case sender, target, kind, body, media, read, mine
        case serverID = "id", clientID = "client_id", sentAt = "sent_at"
    }
}

extension FriendMessage {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            serverID: c.lenient(.serverID, 0), sender: c.lenient(.sender, ""), target: c.lenient(.target, ""),
            kind: c.lenient(.kind, "text"), body: c.lenient(.body, ""), media: c.lenientOptional(.media),
            clientID: c.lenientOptional(.clientID), sentAt: c.lenient(.sentAt, 0), read: c.lenient(.read, false),
            mine: c.lenient(.mine, false)
        )
    }
}

struct FriendMessages: Decodable {
    let messages: [FriendMessage]
    let more: Bool
    let error: String?

    enum CodingKeys: String, CodingKey { case messages, more, error }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        messages = c.lenient(.messages, [])
        more = c.lenient(.more, false)
        error = c.lenientOptional(.error)
    }
}

/// Answer of the calls that only say whether they worked.
struct FriendsResult: Decodable {
    let error: String?
    /// friends_request: both had asked, so they are friends right away.
    let friends: Bool
    let id: String?
    /// friends_send: the stored message.
    let message: FriendMessage?

    enum CodingKeys: String, CodingKey { case error, friends, id, message }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        error = c.lenientOptional(.error)
        friends = c.lenient(.friends, false)
        id = c.lenientOptional(.id)
        message = c.lenientOptional(.message)
    }
}

struct SharedTitle: Decodable, Equatable, Identifiable {
    let media: FriendMedia
    let mine: Bool

    var id: String { media.metaID }

    enum CodingKeys: String, CodingKey { case media, mine }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        media = c.lenient(.media, FriendMedia())
        mine = c.lenient(.mine, false)
    }
}

struct SharedTitles: Decodable {
    let items: [SharedTitle]
    let error: String?

    enum CodingKeys: String, CodingKey { case items, error }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.lenient(.items, [])
        error = c.lenientOptional(.error)
    }
}

struct FriendProfile: Decodable, Equatable {
    struct TogetherTitle: Decodable, Equatable {
        let title: String
        let minutes: Int
    }

    struct Together: Decodable, Equatable {
        var minutes = 0
        var titles: [TogetherTitle] = []
        /// False when one of both switched the statistics off.
        var counted = false
    }

    let together: Together
    let forBoth: [FriendMedia]
    let forBothReady: Bool
    let error: String?

    enum CodingKeys: String, CodingKey {
        case together, error, forBoth = "for_both", forBothReady = "for_both_ready"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        together = c.lenient(.together, Together())
        forBoth = c.lenient(.forBoth, [])
        forBothReady = c.lenient(.forBothReady, false)
        error = c.lenientOptional(.error)
    }
}

struct FriendsHomeItem: Codable, Equatable {
    let media: FriendMedia
    let from: [String]
    let notes: [String]

    enum CodingKeys: String, CodingKey { case media, from, notes }

    init(media: FriendMedia, from: [String], notes: [String]) {
        self.media = media
        self.from = from
        self.notes = notes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        media = c.lenient(.media, FriendMedia())
        from = c.lenient(.from, [])
        notes = c.lenient(.notes, [])
    }
}

struct FriendsHome: Codable, Equatable {
    var recommended: [FriendsHomeItem] = []
    var watchlists: [FriendsHomeItem] = []

    enum CodingKeys: String, CodingKey { case recommended, watchlists }
}

extension FriendsHome {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(recommended: c.lenient(.recommended, []), watchlists: c.lenient(.watchlists, []))
    }
}

// Only the home rows are kept on the device, so they stand right after the start.
extension FriendMedia: Encodable {}

// MARK: - Rules

enum FriendsRules {
    /// Watching first, then online, then offline with the last seen on top; names decide inside a group.
    static func sorted(_ friends: [Friend]) -> [Friend] {
        friends.sorted { lhs, rhs in
            if lhs.status != rhs.status { return lhs.status.order < rhs.status.order }
            if lhs.status == .offline, (lhs.lastSeenMs ?? 0) != (rhs.lastSeenMs ?? 0) {
                return (lhs.lastSeenMs ?? 0) > (rhs.lastSeenMs ?? 0)
            }
            return lhs.name.lowercased() < rhs.name.lowercased()
        }
    }

    /// Adds or replaces messages (a sent message comes back with its client id) and keeps the order.
    static func merge(_ known: [FriendMessage], _ incoming: [FriendMessage]) -> [FriendMessage] {
        let ids = Set(incoming.map(\.serverID))
        let clientIDs = Set(incoming.compactMap(\.clientID))
        let kept = known.filter { old in
            (old.serverID == 0 || !ids.contains(old.serverID))
                && (old.clientID.map { !clientIDs.contains($0) } ?? true)
        }
        return (kept + incoming).sorted { lhs, rhs in
            if (lhs.serverID == 0) != (rhs.serverID == 0) { return lhs.serverID != 0 }
            if lhs.serverID != rhs.serverID { return lhs.serverID < rhs.serverID }
            return lhs.sentAt < rhs.sentAt
        }
    }

    /// What a change of a friend is worth telling: a new title, or coming online.
    static func transition(from before: Friend, to after: Friend) -> FriendNoticeKind? {
        if let now = after.activity?.media.metaID, now != before.activity?.media.metaID { return .watching }
        return !before.isOnline && after.isOnline ? .online : nil
    }

    /// Everything that waits for an answer: unread messages, friend requests and invitations.
    static func badge(friends: [Friend], incoming: Int, invites: Int) -> Int {
        friends.reduce(0) { $0 + $1.unread } + incoming + invites
    }
}
