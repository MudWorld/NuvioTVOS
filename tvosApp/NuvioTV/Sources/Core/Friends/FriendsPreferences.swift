import Foundation

enum FriendNoticeKind { case message, online, watching, ask, invite, request, recommendation, info }

/// Kept on this Apple TV only: whether the Friends UI is shown on this TV and which notices appear.
struct FriendsPreferences: Codable, Equatable {
    /// Friends list, Home rows, tabs and notices stay off by default on Apple TV;
    /// Profile 1 playback activity still reports to friends while off (respecting server visibility).
    var enabledOnTv = false
    var notifyMessages = true
    var notifyOnline = true
    var notifyWatching = true
    var notifyInvites = true
    var notifyRecommendations = true
    /// While a film runs only invitations may appear.
    var quietWhileWatching = true
    var mutedFriends: Set<String> = []

    init() {}

    init(
        enabledOnTv: Bool = false,
        notifyMessages: Bool = true,
        notifyOnline: Bool = true,
        notifyWatching: Bool = true,
        notifyInvites: Bool = true,
        notifyRecommendations: Bool = true,
        quietWhileWatching: Bool = true,
        mutedFriends: Set<String> = []
    ) {
        self.enabledOnTv = enabledOnTv
        self.notifyMessages = notifyMessages
        self.notifyOnline = notifyOnline
        self.notifyWatching = notifyWatching
        self.notifyInvites = notifyInvites
        self.notifyRecommendations = notifyRecommendations
        self.quietWhileWatching = quietWhileWatching
        self.mutedFriends = mutedFriends
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabledOnTv = try container.decodeIfPresent(Bool.self, forKey: .enabledOnTv) ?? false
        notifyMessages = try container.decodeIfPresent(Bool.self, forKey: .notifyMessages) ?? true
        notifyOnline = try container.decodeIfPresent(Bool.self, forKey: .notifyOnline) ?? true
        notifyWatching = try container.decodeIfPresent(Bool.self, forKey: .notifyWatching) ?? true
        notifyInvites = try container.decodeIfPresent(Bool.self, forKey: .notifyInvites) ?? true
        notifyRecommendations = try container.decodeIfPresent(Bool.self, forKey: .notifyRecommendations) ?? true
        quietWhileWatching = try container.decodeIfPresent(Bool.self, forKey: .quietWhileWatching) ?? true
        mutedFriends = try container.decodeIfPresent(Set<String>.self, forKey: .mutedFriends) ?? []
    }

    /// Whether a notice may appear. Invitations and questions get through even while a film runs.
    func allows(_ kind: FriendNoticeKind, friendID: String, watching: Bool) -> Bool {
        if kind == .info { return true }
        if mutedFriends.contains(friendID) { return false }
        let wanted: Bool
        switch kind {
        case .message: wanted = notifyMessages
        case .online: wanted = notifyOnline
        case .watching: wanted = notifyWatching
        case .ask, .invite, .request: wanted = notifyInvites
        case .recommendation: wanted = notifyRecommendations
        case .info: wanted = true
        }
        guard wanted else { return false }
        return !watching || !quietWhileWatching || kind == .ask || kind == .invite
    }

    private static let storageKey = "watchparty.friends.preferences"

    static func load(from defaults: UserDefaults = .standard) -> FriendsPreferences {
        defaults.data(forKey: storageKey)
            .flatMap { try? JSONDecoder().decode(FriendsPreferences.self, from: $0) } ?? FriendsPreferences()
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}

/// The same thing is not announced again within a quiet period (same periods as the PC app).
struct FriendsQuietPeriods {
    static let online: TimeInterval = 10 * 60
    static let watching: TimeInterval = 30 * 60

    private var last: [String: Date] = [:]

    /// The notice a change of a friend leads to now, or nil. Remembers what was announced.
    mutating func announcement(from before: Friend, to after: Friend, now: Date) -> FriendNoticeKind? {
        guard let kind = FriendsRules.transition(from: before, to: after) else { return nil }
        let online = "online-\(after.id)"
        if kind == .watching {
            guard let media = after.activity?.media,
                  fresh("watching-\(after.id)-\(media.metaID)", within: Self.watching, now: now) else { return nil }
            last[online] = now
            return .watching
        }
        return fresh(online, within: Self.online, now: now) ? kind : nil
    }

    private mutating func fresh(_ key: String, within period: TimeInterval, now: Date) -> Bool {
        if let date = last[key], now.timeIntervalSince(date) < period { return false }
        last[key] = now
        return true
    }
}
