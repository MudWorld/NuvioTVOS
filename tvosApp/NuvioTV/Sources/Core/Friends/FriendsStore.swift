import Combine
import Foundation
import Realtime
import UIKit

struct FriendNotice: Identifiable, Equatable {
    let id: String
    let kind: FriendNoticeKind
    let friendID: String
    let title: String
    let message: String
    let avatarURL: String?
    let avatarColor: String?
    let initials: String
    let invite: FriendInvite?

    var isActionable: Bool { invite != nil }
}

struct PendingFriendJoin: Identifiable, Equatable {
    let id = UUID()
    let code: String
    let friendName: String
    let media: FriendMedia?
}

@MainActor
final class FriendsStore: ObservableObject {
    static let shared = FriendsStore()

    @Published private(set) var me: FriendsMe?
    @Published private(set) var friends: [Friend] = []
    @Published private(set) var incoming: [FriendPerson] = []
    @Published private(set) var outgoing: [FriendPerson] = []
    @Published private(set) var invites: [FriendInvite] = []
    @Published private(set) var messagesByFriend: [String: [FriendMessage]] = [:]
    @Published private(set) var hasMoreMessagesByFriend: [String: Bool] = [:]
    @Published private(set) var sharedByFriend: [String: [SharedTitle]] = [:]
    @Published private(set) var profileByFriend: [String: FriendProfile] = [:]
    @Published private(set) var home = FriendsHome()
    @Published var preferences: FriendsPreferences = FriendsPreferences.load() {
        didSet {
            if preferences != oldValue {
                preferences.save()
                if preferences.enabledOnTv != oldValue.enabledOnTv {
                    evaluateEnvironment()
                }
            }
        }
    }
    @Published private(set) var currentNotice: FriendNotice?
    @Published private(set) var pendingJoin: PendingFriendJoin?
    @Published private(set) var isLoading = false
    /// Signed into a WatchParty full account on Profile 1 (eligible for activity reporting & settings).
    @Published private(set) var isAccountEligible = false
    /// True when `isAccountEligible` AND `preferences.enabledOnTv` is turned on for this Apple TV.
    @Published private(set) var isAvailable = false
    @Published private(set) var isSignedIn = false
    @Published private(set) var isMainProfile = false
    @Published private(set) var isRealtimeConnected = false
    @Published var activeFriendChatID: String?
    @Published private(set) var serverTimeOffsetMs: Int64 = 0

    /// Registered by ContentView so an accepted "ask" invite can start a Watch Party for
    /// whatever is currently playing on this Apple TV and return the created `party_id`.
    var startWatchPartyForCurrentPlayback: (@MainActor () async -> String?)?

    var badgeCount: Int {
        guard isAvailable else { return 0 }
        return FriendsRules.badge(friends: friends, incoming: incoming.count, invites: invites.count)
    }

    var serverNowMs: Int64 {
        Int64(Date().timeIntervalSince1970 * 1000) + serverTimeOffsetMs
    }

    var isWatchingLocally: Bool {
        currentPlayback != nil
    }

    var hasActiveWatchParty: Bool {
        watchPartyOwner?.service?.session?.party != nil
    }

    private struct PlaybackSnapshot: Equatable {
        let media: FriendMedia
        let positionMs: Int64
        let durationMs: Int64
        let paused: Bool
    }

    private weak var authManager: AuthManager?
    private weak var profileViewModel: ProfileViewModel?
    private weak var watchPartyOwner: WatchPartyAppOwner?
    private var api: FriendsAPI?
    private var subscriptions: Set<AnyCancellable> = []
    private var didAttach = false

    private var activeUserID: String?
    private var uiLoadedUserID: String?
    private var realtimeClient: RealtimeClientV2?
    private var realtimeChannel: RealtimeChannelV2?
    private var realtimeObservers: [Task<Void, Never>] = []
    private var realtimeReconnectTask: Task<Void, Never>?
    private var realtimeAttempt = 0
    private var realtimeGeneration = UUID()

    private var quietPeriods = FriendsQuietPeriods()
    private var noticeQueue: [FriendNotice] = []
    private var noticeDismissTask: Task<Void, Never>?
    private var pendingAskIDs: Set<String> = []
    private var currentPlayback: PlaybackSnapshot?
    private var activityTimer: Timer?
    private var lastActivityReportAt: Date = .distantPast
    private var lastHomeRefreshAt: Date = .distantPast

    private static let homeCachePrefix = "watchparty.friends.homeCache.v1."
    private static let realtimeEvents = [
        "status", "message", "read", "read_here", "request",
        "friend_added", "friend_removed", "invite", "invite_closed",
        "declined", "shared",
    ]

    private init() {}

    // MARK: - Lifecycle

    func attach(
        authManager: AuthManager,
        profileViewModel: ProfileViewModel,
        watchPartyOwner: WatchPartyAppOwner
    ) {
        self.authManager = authManager
        self.profileViewModel = profileViewModel
        self.watchPartyOwner = watchPartyOwner
        if api == nil {
            api = FriendsAPI(sessionProvider: { [weak authManager] in
                await authManager?.validSessionForSync()
            })
        }
        guard !didAttach else {
            evaluateEnvironment()
            return
        }
        didAttach = true

        Publishers.CombineLatest3(
            authManager.$authState,
            authManager.$sessionNeedsReauthentication,
            profileViewModel.$activeProfile
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _ in
            self?.evaluateEnvironment()
        }
        .store(in: &subscriptions)

        authManager.contextWillChange
            .merge(with: profileViewModel.contextWillChange)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleContextWillChange()
                }
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isAvailable else { return }
                Task { @MainActor in
                    await self.refreshState()
                    await self.refreshHomeIfStale(force: false)
                    self.ensureRealtimeConnected()
                }
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.disconnectRealtime()
            }
            .store(in: &subscriptions)

        evaluateEnvironment()
    }

    static func remoteProfileIndex(for profile: Profile?) -> Int? {
        guard let profile, profile.id != "guest" else { return nil }
        if let numeric = Int(profile.id), (1...6).contains(numeric) {
            return numeric
        }
        let stored = UserDefaults.standard.integer(forKey: "nuvio.tv.sync.profileIndex." + profile.id)
        if (1...6).contains(stored) {
            return stored
        }
        return profile.isAdmin ? 1 : nil
    }

    private var activeProfileRemoteID: Int? {
        Self.remoteProfileIndex(for: profileViewModel?.activeProfile)
    }

    private func handleContextWillChange() {
        clearRemotePlaybackActivityIfNeeded()
        resetSessionState()
    }

    private func evaluateEnvironment() {
        guard WatchPartyConfiguration.isEnabled,
              let authManager,
              AuthConfig.isConfigured else {
            isSignedIn = false
            isMainProfile = false
            isAccountEligible = false
            isAvailable = false
            resetSessionState()
            return
        }

        let userID: String?
        if case let .fullAccount(id, _) = authManager.authState,
           !id.isEmpty,
           !authManager.sessionNeedsReauthentication {
            userID = id
        } else {
            userID = nil
        }

        let profileIndex = activeProfileRemoteID
        isSignedIn = userID != nil
        isMainProfile = profileIndex == 1
        let eligible = (userID != nil) && (profileIndex == 1)
        isAccountEligible = eligible
        let available = eligible && preferences.enabledOnTv
        isAvailable = available

        guard eligible, let userID else {
            if activeUserID != nil {
                clearRemotePlaybackActivityIfNeeded()
                resetSessionState()
            }
            return
        }

        if activeUserID != userID {
            resetSessionState()
            activeUserID = userID
        }

        guard available else {
            resetUIState()
            return
        }

        if uiLoadedUserID != userID {
            uiLoadedUserID = userID
            loadCachedHome(for: userID)
            Task { @MainActor in
                await refreshState()
                await refreshHomeIfStale(force: true)
                ensureRealtimeConnected()
            }
        } else {
            ensureRealtimeConnected()
        }
    }

    private func resetSessionState() {
        activityTimer?.invalidate()
        activityTimer = nil
        currentPlayback = nil
        lastActivityReportAt = .distantPast
        activeUserID = nil
        resetUIState()
    }

    private func resetUIState() {
        disconnectRealtime()
        uiLoadedUserID = nil
        me = nil
        friends = []
        incoming = []
        outgoing = []
        invites = []
        messagesByFriend = [:]
        hasMoreMessagesByFriend = [:]
        sharedByFriend = [:]
        profileByFriend = [:]
        home = FriendsHome()
        pendingAskIDs = []
        pendingJoin = nil
        currentNotice = nil
        noticeQueue = []
        noticeDismissTask?.cancel()
        noticeDismissTask = nil
        quietPeriods = FriendsQuietPeriods()
        activeFriendChatID = nil
        lastHomeRefreshAt = .distantPast
    }

    // MARK: - State & Home

    func refreshState() async {
        guard isAvailable, let api else { return }
        let expectedUserID = activeUserID
        isLoading = true
        defer { isLoading = false }
        let avatarURL = currentMainProfileAvatarURL()
        do {
            let snapshot = try await api.state(avatarURL: avatarURL)
            guard activeUserID == expectedUserID, isAvailable else { return }
            apply(snapshot: snapshot)
        } catch {
            // Keep existing cached state if a transient refresh fails.
        }
    }

    func refreshHomeIfStale(force: Bool = false) async {
        guard isAvailable, let api else { return }
        if !force, Date().timeIntervalSince(lastHomeRefreshAt) < 60 { return }
        let expectedUserID = activeUserID
        do {
            let fetched = try await api.home()
            guard activeUserID == expectedUserID, isAvailable else { return }
            home = fetched
            lastHomeRefreshAt = Date()
            if let expectedUserID {
                saveCachedHome(fetched, for: expectedUserID)
            }
        } catch {
            // Leave current/cached rows intact.
        }
    }

    private func apply(snapshot: FriendsSnapshot) {
        me = snapshot.me
        if let serverTime = snapshot.serverTimeMs {
            serverTimeOffsetMs = serverTime - Int64(Date().timeIntervalSince1970 * 1000)
        }
        friends = FriendsRules.sorted(snapshot.friends)
        incoming = snapshot.incoming
        outgoing = snapshot.outgoing
        invites = snapshot.invites
    }

    private func currentMainProfileAvatarURL() -> String? {
        guard let profile = profileViewModel?.activeProfile else { return nil }
        guard let raw = AvatarCatalogStore.shared.imageURL(for: profile.avatarId)?.absoluteString else { return nil }
        return raw.hasPrefix("https://") ? raw : nil
    }

    // MARK: - Requests & Friendship

    func sendFriendRequest(username: String) async -> FriendsError? {
        guard isAvailable, let api else { return .network }
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .notFound }
        do {
            let result = try await api.request(username: trimmed)
            if let err = FriendsError(code: result.error) { return err }
            await refreshState()
            if result.friends {
                enqueueInfoNotice(
                    friendID: "",
                    title: L10n.string("friends_request_accepted_title", fallback: "New friend"),
                    message: L10n.format("friends_request_now_friends", fallback: "You and %1$s are now friends.", trimmed)
                )
            }
            return nil
        } catch let error as FriendsError {
            return error
        } catch {
            return .network
        }
    }

    func respondToRequest(userID: String, accept: Bool) async -> FriendsError? {
        guard isAvailable, let api else { return .network }
        do {
            let result = try await api.respond(userID: userID, accept: accept)
            if let err = FriendsError(code: result.error) { return err }
            incoming.removeAll { $0.userID == userID }
            await refreshState()
            await refreshHomeIfStale(force: true)
            return nil
        } catch let error as FriendsError {
            return error
        } catch {
            return .network
        }
    }

    func removeFriendOrRequest(userID: String) async -> FriendsError? {
        guard isAvailable, let api else { return .network }
        do {
            let result = try await api.remove(userID: userID)
            if let err = FriendsError(code: result.error) { return err }
            friends.removeAll { $0.id == userID }
            outgoing.removeAll { $0.userID == userID }
            messagesByFriend.removeValue(forKey: userID)
            sharedByFriend.removeValue(forKey: userID)
            profileByFriend.removeValue(forKey: userID)
            await refreshHomeIfStale(force: true)
            return nil
        } catch let error as FriendsError {
            return error
        } catch {
            return .network
        }
    }

    // MARK: - Settings

    func refreshServerProfileForSettings() async {
        guard isAccountEligible, let api else { return }
        let expectedUserID = activeUserID
        do {
            let snapshot = try await api.state(avatarURL: currentMainProfileAvatarURL())
            guard activeUserID == expectedUserID, isAccountEligible else { return }
            if isAvailable {
                apply(snapshot: snapshot)
            } else {
                me = snapshot.me
            }
        } catch {
            // Keep prior visibility state if a transient fetch fails.
        }
    }

    func updateServerSettings(visibility: FriendsVisibility? = nil, shareLibrary: Bool? = nil) async -> Bool {
        guard isAccountEligible, let api else { return false }
        do {
            let updated = try await api.settings(visibility: visibility, shareLibrary: shareLibrary)
            if var current = me {
                current.visibility = updated.visibility
                current.shareLibrary = updated.shareLibrary
                me = current
            }
            return true
        } catch {
            return false
        }
    }

    func toggleMute(friendID: String) {
        if preferences.mutedFriends.contains(friendID) {
            preferences.mutedFriends.remove(friendID)
        } else {
            preferences.mutedFriends.insert(friendID)
        }
    }

    // MARK: - Chat

    func loadMessages(friendID: String, loadOlder: Bool = false) async -> FriendsError? {
        guard isAvailable, let api else { return .network }
        let before: Int64? = loadOlder
            ? messagesByFriend[friendID]?.first(where: { $0.serverID > 0 })?.serverID
            : nil
        if loadOlder && before == nil { return nil }
        do {
            let response = try await api.messages(userID: friendID, before: before)
            if let err = FriendsError(code: response.error) { return err }
            let existing = messagesByFriend[friendID] ?? []
            messagesByFriend[friendID] = FriendsRules.merge(existing, response.messages)
            hasMoreMessagesByFriend[friendID] = response.more
            if !loadOlder {
                await markRead(friendID: friendID)
            }
            return nil
        } catch let error as FriendsError {
            return error
        } catch {
            return .network
        }
    }

    func sendMessage(to friendID: String, body: String) async -> FriendsError? {
        guard isAvailable, let api else { return .network }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let clientID = UUID().uuidString
        let nowMs = serverNowMs
        let optimistic = FriendMessage(
            serverID: 0,
            sender: activeUserID ?? "",
            target: friendID,
            kind: "text",
            body: String(trimmed.prefix(1000)),
            media: nil,
            clientID: clientID,
            sentAt: nowMs,
            read: false,
            mine: true,
            pending: true,
            failed: false
        )
        messagesByFriend[friendID] = FriendsRules.merge(messagesByFriend[friendID] ?? [], [optimistic])

        do {
            let result = try await api.send(userID: friendID, body: String(trimmed.prefix(1000)), clientID: clientID)
            if let err = FriendsError(code: result.error) {
                markMessageFailed(friendID: friendID, clientID: clientID)
                return err
            }
            if let confirmed = result.message {
                messagesByFriend[friendID] = FriendsRules.merge(messagesByFriend[friendID] ?? [], [confirmed])
            }
            return nil
        } catch let error as FriendsError {
            markMessageFailed(friendID: friendID, clientID: clientID)
            return error
        } catch {
            markMessageFailed(friendID: friendID, clientID: clientID)
            return .network
        }
    }

    private func markMessageFailed(friendID: String, clientID: String) {
        guard var list = messagesByFriend[friendID],
              let index = list.firstIndex(where: { $0.clientID == clientID }) else { return }
        list[index].pending = false
        list[index].failed = true
        messagesByFriend[friendID] = list
    }

    func markRead(friendID: String) async {
        guard isAvailable, let api else { return }
        if let index = friends.firstIndex(where: { $0.id == friendID }), friends[index].unread > 0 {
            friends[index].unread = 0
        }
        _ = try? await api.read(userID: friendID)
    }

    // MARK: - Recommendations & Shared Watchlist

    func recommend(to userIDs: [String], meta: NuvioMeta, note: String?) async -> FriendsError? {
        guard isAvailable, let api, !userIDs.isEmpty else { return .notFriends }
        let media = FriendMedia(meta: meta)
        do {
            let result = try await api.recommend(userIDs: userIDs, media: media, note: note)
            if let err = FriendsError(code: result.error) { return err }
            return nil
        } catch let error as FriendsError {
            return error
        } catch {
            return .network
        }
    }

    func dismissRecommendation(metaID: String) async {
        guard isAvailable, let api else { return }
        home.recommended.removeAll { $0.media.metaID == metaID }
        if let userID = activeUserID {
            saveCachedHome(home, for: userID)
        }
        _ = try? await api.recommendDismiss(metaID: metaID)
    }

    func loadSharedList(friendID: String) async {
        guard isAvailable, let api else { return }
        do {
            let result = try await api.sharedList(userID: friendID)
            sharedByFriend[friendID] = result.items
        } catch {
            // Keep existing list on transient error.
        }
    }

    func addToSharedList(userIDs: [String], meta: NuvioMeta) async -> FriendsError? {
        guard isAvailable, let api, !userIDs.isEmpty else { return .notFriends }
        let media = FriendMedia(meta: meta)
        do {
            let result = try await api.sharedAdd(userIDs: userIDs, media: media)
            if let err = FriendsError(code: result.error) { return err }
            for uid in userIDs {
                await loadSharedList(friendID: uid)
            }
            return nil
        } catch let error as FriendsError {
            return error
        } catch {
            return .network
        }
    }

    func removeFromSharedList(friendID: String, metaID: String) async {
        guard isAvailable, let api else { return }
        sharedByFriend[friendID]?.removeAll { $0.media.metaID == metaID }
        _ = try? await api.sharedRemove(userID: friendID, metaID: metaID)
    }

    func loadProfile(friendID: String) async {
        guard isAvailable, let api else { return }
        do {
            let loaded = try await api.profile(userID: friendID)
            profileByFriend[friendID] = loaded
        } catch {
            // Keep prior profile if available.
        }
    }

    // MARK: - Watch Party Invites & Ask to Join

    func askToJoin(friendID: String) async -> FriendsError? {
        guard isAvailable, let api else { return .network }
        do {
            let result = try await api.askJoin(userID: friendID)
            if let err = FriendsError(code: result.error) { return err }
            if let id = result.id, !id.isEmpty {
                pendingAskIDs.insert(id)
            }
            let friendName = friends.first(where: { $0.id == friendID })?.name ?? L10n.string("friends_someone", fallback: "Friend")
            enqueueInfoNotice(
                friendID: friendID,
                title: L10n.string("friends_ask_sent_title", fallback: "Request sent"),
                message: L10n.format("friends_ask_sent_body", fallback: "Asked %1$s if you can watch along.", friendName)
            )
            return nil
        } catch let error as FriendsError {
            return error
        } catch {
            return .network
        }
    }

    func inviteToActiveParty(friendID: String, answersAskID: String? = nil) async -> FriendsError? {
        guard isAvailable, let api else { return .network }
        var partyID = watchPartyOwner?.service?.session?.party?.id
        if partyID == nil, let startParty = startWatchPartyForCurrentPlayback {
            partyID = await startParty()
        }
        guard let partyID, !partyID.isEmpty else { return .notMember }
        do {
            let result = try await api.invite(userID: friendID, partyID: partyID, answers: answersAskID)
            if let err = FriendsError(code: result.error) { return err }
            return nil
        } catch let error as FriendsError {
            return error
        } catch {
            return .network
        }
    }

    func acceptInvite(_ invite: FriendInvite) async -> FriendsError? {
        guard isAvailable, let api else { return .network }
        removeInviteAndNotice(id: invite.id)

        if invite.isAsk {
            let err = await inviteToActiveParty(friendID: invite.from.userID, answersAskID: invite.id)
            if let err {
                enqueueInfoNotice(
                    friendID: invite.from.userID,
                    title: L10n.string("friends_invite_failed_title", fallback: "Could not start Watch Party"),
                    message: err.message
                )
            } else {
                _ = try? await api.inviteDone(id: invite.id, declined: false)
                enqueueInfoNotice(
                    friendID: invite.from.userID,
                    title: L10n.string("friends_invite_sent_title", fallback: "Invitation sent"),
                    message: L10n.format("friends_invite_sent_body", fallback: "%1$s was invited to your Watch Party.", invite.from.name)
                )
            }
            return err
        }

        _ = try? await api.inviteDone(id: invite.id, declined: false)
        guard let code = invite.code, !code.isEmpty else { return .notMember }
        pendingJoin = PendingFriendJoin(code: code, friendName: invite.from.name, media: invite.media)
        return nil
    }

    func declineInvite(_ invite: FriendInvite) async {
        removeInviteAndNotice(id: invite.id)
        guard isAvailable, let api else { return }
        _ = try? await api.inviteDone(id: invite.id, declined: true)
    }

    func clearPendingJoin() {
        pendingJoin = nil
    }

    private func removeInviteAndNotice(id: String) {
        invites.removeAll { $0.id == id }
        if currentNotice?.invite?.id == id {
            dismissCurrentNotice()
        }
        noticeQueue.removeAll { $0.invite?.id == id }
    }

    // MARK: - Playback Activity Reporting

    func reportPlayback(
        meta: NuvioMeta,
        episode: NuvioVideo?,
        season: Int?,
        episodeNumber: Int?,
        positionSeconds: Double,
        durationSeconds: Double,
        paused: Bool
    ) {
        guard isAccountEligible else { return }
        let kind = meta.isSeries ? "series" : "movie"
        let resolvedSeason = season ?? episode?.season
        let resolvedEpisode = episodeNumber ?? episode?.episode
        let media = FriendMedia(
            type: kind,
            metaID: meta.streamId,
            metaType: kind,
            title: meta.name,
            episodeTitle: meta.isSeries ? episode?.title : nil,
            poster: meta.posterUrl.flatMap { $0.hasPrefix("https://") ? $0 : nil },
            background: meta.backgroundUrl.flatMap { $0.hasPrefix("https://") ? $0 : nil },
            releaseInfo: meta.releaseInfo ?? meta.year.map(String.init),
            description: meta.description,
            season: meta.isSeries ? resolvedSeason : nil,
            episode: meta.isSeries ? resolvedEpisode : nil
        )
        let posMs = Int64(max(0, positionSeconds.isFinite ? positionSeconds * 1000 : 0))
        let durMs = Int64(max(0, durationSeconds.isFinite ? durationSeconds * 1000 : 0))
        let next = PlaybackSnapshot(media: media, positionMs: posMs, durationMs: durMs, paused: paused)

        let changedMediaOrState = currentPlayback?.media.key != next.media.key
            || currentPlayback?.paused != next.paused
            || abs((currentPlayback?.positionMs ?? 0) - next.positionMs) >= 15_000
        currentPlayback = next
        ensureActivityTimer()

        if changedMediaOrState || Date().timeIntervalSince(lastActivityReportAt) >= 55 {
            sendCurrentActivity()
        }
    }

    func stopPlayback() {
        let hadPlayback = currentPlayback != nil
        currentPlayback = nil
        activityTimer?.invalidate()
        activityTimer = nil
        guard hadPlayback else { return }
        clearRemotePlaybackActivityIfNeeded()
    }

    private func ensureActivityTimer() {
        guard activityTimer == nil else { return }
        activityTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sendCurrentActivity()
            }
        }
    }

    private func sendCurrentActivity() {
        guard isAccountEligible, let api, let playback = currentPlayback else { return }
        lastActivityReportAt = Date()
        let deviceID = SyncClientIdentity.current()
        let profileID = activeProfileRemoteID
        Task { @MainActor in
            _ = try? await api.activity(
                deviceID: deviceID,
                profileID: profileID,
                media: playback.media,
                positionMs: playback.positionMs,
                durationMs: playback.durationMs,
                paused: playback.paused
            )
        }
    }

    private func clearRemotePlaybackActivityIfNeeded() {
        guard let api, activeUserID != nil else { return }
        let deviceID = SyncClientIdentity.current()
        let profileID = activeProfileRemoteID
        Task { @MainActor in
            _ = try? await api.activity(deviceID: deviceID, profileID: profileID, media: nil)
        }
    }

    // MARK: - Realtime

    private func ensureRealtimeConnected() {
        guard isAvailable, let userID = activeUserID else { return }
        guard realtimeClient == nil else { return }
        connectRealtime(userID: userID)
    }

    private func connectRealtime(userID: String) {
        disconnectRealtime()
        let configuration = AuthConfig.currentConfiguration
        guard let url = try? WatchPartyChannelContract.realtimeURL(configuration: configuration),
              let authManager else { return }

        let generation = UUID()
        realtimeGeneration = generation
        let options = RealtimeClientOptions(
            headers: ["apikey": configuration.publishableKey],
            maxRetryAttempts: 1,
            vsn: .v1,
            accessToken: { [weak authManager] in
                let session = await authManager?.validSessionForSync()
                return session?.accessToken
            },
            handleAppLifecycle: false
        )
        let client = RealtimeClientV2(url: url, options: options)
        let channel = client.channel("friends:\(userID)") {
            $0.isPrivate = true
            $0.broadcast.receiveOwnBroadcasts = false
            $0.broadcast.acknowledgeBroadcasts = false
        }
        realtimeClient = client
        realtimeChannel = channel

        for event in Self.realtimeEvents {
            let stream = channel.broadcastStream(event: event)
            realtimeObservers.append(Task { [weak self] in
                for await object in stream {
                    guard let self, self.realtimeGeneration == generation, !Task.isCancelled else { return }
                    let rawPayload = object["payload"] ?? .object(object)
                    guard let data = try? JSONEncoder().encode(rawPayload) else { continue }
                    self.handleRealtimeEvent(name: event, data: data)
                }
            })
        }

        let clientStatuses = client.statusChange
        realtimeObservers.append(Task { [weak self] in
            var connectedOnce = false
            for await status in clientStatuses {
                guard let self, self.realtimeGeneration == generation, !Task.isCancelled else { return }
                if status == .connected {
                    connectedOnce = true
                } else if connectedOnce {
                    self.isRealtimeConnected = false
                    self.scheduleRealtimeReconnect()
                    return
                }
            }
        })

        let channelStatuses = channel.statusChange
        realtimeObservers.append(Task { [weak self] in
            var subscribedOnce = false
            for await status in channelStatuses {
                guard let self, self.realtimeGeneration == generation, !Task.isCancelled else { return }
                if status == .subscribed {
                    subscribedOnce = true
                    self.isRealtimeConnected = true
                    self.realtimeAttempt = 0
                } else if subscribedOnce {
                    self.isRealtimeConnected = false
                    self.scheduleRealtimeReconnect()
                    return
                }
            }
        })

        realtimeObservers.append(Task { [weak self] in
            do {
                try await channel.subscribeWithError()
                guard let self, self.realtimeGeneration == generation, !Task.isCancelled else { return }
                self.isRealtimeConnected = true
                self.realtimeAttempt = 0
                await self.refreshState()
            } catch {
                guard let self, self.realtimeGeneration == generation, !Task.isCancelled else { return }
                self.isRealtimeConnected = false
                self.scheduleRealtimeReconnect()
            }
        })
    }

    private func disconnectRealtime() {
        realtimeGeneration = UUID()
        realtimeReconnectTask?.cancel()
        realtimeReconnectTask = nil
        realtimeObservers.forEach { $0.cancel() }
        realtimeObservers.removeAll()
        realtimeClient?.disconnect()
        realtimeChannel = nil
        realtimeClient = nil
        isRealtimeConnected = false
    }

    private func scheduleRealtimeReconnect() {
        guard isAvailable, let userID = activeUserID, realtimeReconnectTask == nil else { return }
        disconnectRealtime()
        let delays: [UInt64] = [2, 5, 10, 20, 30]
        let seconds = delays[min(realtimeAttempt, delays.count - 1)]
        realtimeAttempt += 1
        realtimeReconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard let self, !Task.isCancelled, self.isAvailable, self.activeUserID == userID else { return }
            self.realtimeReconnectTask = nil
            self.connectRealtime(userID: userID)
        }
    }

    private func handleRealtimeEvent(name: String, data: Data) {
        let decoder = JSONDecoder()
        switch name {
        case "status":
            guard let event = try? decoder.decode(FriendStatusEvent.self, from: data) else { return }
            if let serverTime = event.serverTimeMs {
                serverTimeOffsetMs = serverTime - Int64(Date().timeIntervalSince1970 * 1000)
            }
            if let idx = friends.firstIndex(where: { $0.id == event.state.id }) {
                let before = friends[idx]
                var updated = event.state
                updated.unread = before.unread
                friends[idx] = updated
                friends = FriendsRules.sorted(friends)
                if let noticeKind = quietPeriods.announcement(from: before, to: updated, now: Date()) {
                    let message: String
                    if noticeKind == .watching, let media = updated.activity?.media {
                        message = L10n.format("friends_notice_watching", fallback: "is now watching %1$s", FriendsText.label(media))
                    } else {
                        message = L10n.string("friends_notice_online", fallback: "is now online")
                    }
                    enqueueNotice(
                        kind: noticeKind,
                        friend: updated.person,
                        title: updated.name,
                        message: message
                    )
                }
            }

        case "message":
            guard let msg = try? decoder.decode(FriendMessage.self, from: data) else { return }
            let fid = msg.friendID
            messagesByFriend[fid] = FriendsRules.merge(messagesByFriend[fid] ?? [], [msg])
            guard !msg.mine else { return }
            if activeFriendChatID == fid {
                Task { @MainActor in await markRead(friendID: fid) }
                return
            }
            if let idx = friends.firstIndex(where: { $0.id == fid }) {
                friends[idx].unread += 1
            }
            let sender = friends.first(where: { $0.id == fid })?.person
                ?? FriendPerson(userID: fid, username: "", name: L10n.string("friends_someone", fallback: "Friend"))
            if msg.kind == FriendMessage.recommendKind, let media = msg.media {
                Task { @MainActor in await refreshHomeIfStale(force: true) }
                let notePart = msg.body.isEmpty ? "" : " — \"\(msg.body)\""
                enqueueNotice(
                    kind: .recommendation,
                    friend: sender,
                    title: sender.name,
                    message: L10n.format("friends_notice_recommended", fallback: "recommended %1$s%2$s", media.title, notePart)
                )
            } else {
                enqueueNotice(
                    kind: .message,
                    friend: sender,
                    title: sender.name,
                    message: msg.body
                )
            }

        case "read":
            guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let uid = payload["user_id"] as? String,
                  var list = messagesByFriend[uid] else { return }
            for idx in list.indices where list[idx].mine {
                list[idx].read = true
            }
            messagesByFriend[uid] = list

        case "read_here":
            guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let uid = payload["user_id"] as? String else { return }
            if let idx = friends.firstIndex(where: { $0.id == uid }) {
                friends[idx].unread = 0
            }

        case "request":
            guard let person = try? decoder.decode(FriendPerson.self, from: data) else { return }
            if !incoming.contains(where: { $0.userID == person.userID }) {
                incoming.append(person)
            }
            enqueueNotice(
                kind: .request,
                friend: person,
                title: person.name,
                message: L10n.string("friends_notice_request", fallback: "sent you a friend request")
            )

        case "friend_added":
            guard let person = try? decoder.decode(FriendPerson.self, from: data) else { return }
            incoming.removeAll { $0.userID == person.userID }
            outgoing.removeAll { $0.userID == person.userID }
            if !friends.contains(where: { $0.id == person.userID }) {
                friends = FriendsRules.sorted(friends + [Friend(person: person, status: .online)])
            }
            enqueueInfoNotice(
                friendID: person.userID,
                title: person.name,
                message: L10n.string("friends_notice_added", fallback: "accepted your friend request")
            )
            Task { @MainActor in
                await refreshState()
                await refreshHomeIfStale(force: true)
            }

        case "friend_removed":
            guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let uid = payload["user_id"] as? String else { return }
            friends.removeAll { $0.id == uid }
            messagesByFriend.removeValue(forKey: uid)
            sharedByFriend.removeValue(forKey: uid)
            profileByFriend.removeValue(forKey: uid)
            Task { @MainActor in await refreshHomeIfStale(force: true) }

        case "invite":
            guard let invite = try? decoder.decode(FriendInvite.self, from: data), !invite.id.isEmpty else { return }
            if !invite.isAsk,
               let answers = invite.answers,
               pendingAskIDs.contains(answers),
               let code = invite.code, !code.isEmpty {
                pendingAskIDs.remove(answers)
                Task { @MainActor in
                    _ = try? await api?.inviteDone(id: invite.id, declined: false)
                }
                enqueueInfoNotice(
                    friendID: invite.from.userID,
                    title: invite.from.name,
                    message: L10n.string("friends_notice_ask_accepted", fallback: "said yes — joining Watch Party…")
                )
                pendingJoin = PendingFriendJoin(code: code, friendName: invite.from.name, media: invite.media)
                return
            }
            invites.removeAll { $0.id == invite.id }
            invites.append(invite)
            let mediaTitle = invite.media.map(FriendsText.label) ?? ""
            let msg = invite.isAsk
                ? L10n.format("friends_notice_ask", fallback: "wants to watch %1$s with you", mediaTitle)
                : L10n.format("friends_notice_invite", fallback: "invited you to watch %1$s", mediaTitle)
            enqueueNotice(
                kind: invite.isAsk ? .ask : .invite,
                friend: invite.from,
                title: invite.from.name,
                message: msg,
                invite: invite
            )

        case "invite_closed":
            guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = payload["id"] as? String else { return }
            removeInviteAndNotice(id: id)

        case "declined":
            guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let uid = payload["user_id"] as? String else { return }
            if let id = payload["id"] as? String {
                pendingAskIDs.remove(id)
            }
            let name = friends.first(where: { $0.id == uid })?.name ?? L10n.string("friends_someone", fallback: "Friend")
            enqueueInfoNotice(
                friendID: uid,
                title: name,
                message: L10n.string("friends_notice_declined", fallback: "declined your request")
            )

        case "shared":
            guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let uid = payload["user_id"] as? String else { return }
            if sharedByFriend[uid] != nil {
                Task { @MainActor in await loadSharedList(friendID: uid) }
            }

        default:
            break
        }
    }

    // MARK: - Notices

    func dismissCurrentNotice() {
        noticeDismissTask?.cancel()
        noticeDismissTask = nil
        currentNotice = nil
        showNextNoticeIfQueued()
    }

    func enqueueInfoNotice(friendID: String, title: String, message: String) {
        let person = friends.first(where: { $0.id == friendID })?.person
            ?? FriendPerson(userID: friendID, username: "", name: title)
        enqueueNotice(kind: .info, friend: person, title: title, message: message)
    }

    private func enqueueNotice(
        kind: FriendNoticeKind,
        friend: FriendPerson,
        title: String,
        message: String,
        invite: FriendInvite? = nil
    ) {
        guard isAvailable,
              preferences.allows(kind, friendID: friend.userID, watching: isWatchingLocally) else { return }
        let initialsSource = (title.isEmpty ? friend.username : title).trimmingCharacters(in: .whitespacesAndNewlines)
        let initials = initialsSource.first.map { String($0).uppercased() } ?? "?"
        let notice = FriendNotice(
            id: invite?.id ?? UUID().uuidString,
            kind: kind,
            friendID: friend.userID,
            title: title,
            message: message,
            avatarURL: friend.avatarURL,
            avatarColor: friend.avatarColor,
            initials: initials,
            invite: invite
        )
        if currentNotice == nil {
            presentNotice(notice)
        } else {
            if notice.isActionable && currentNotice?.isActionable == false {
                presentNotice(notice)
            } else {
                noticeQueue.append(notice)
            }
        }
    }

    private func presentNotice(_ notice: FriendNotice) {
        noticeDismissTask?.cancel()
        currentNotice = notice
        let timeout: TimeInterval = notice.isActionable ? 25 : 5
        noticeDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard let self, !Task.isCancelled, self.currentNotice?.id == notice.id else { return }
            self.dismissCurrentNotice()
        }
    }

    private func showNextNoticeIfQueued() {
        guard currentNotice == nil, !noticeQueue.isEmpty else { return }
        let next = noticeQueue.removeFirst()
        presentNotice(next)
    }

    // MARK: - Home Cache

    private func loadCachedHome(for userID: String) {
        let key = Self.homeCachePrefix + userID
        guard let data = UserDefaults.standard.data(forKey: key),
              let cached = try? JSONDecoder().decode(FriendsHome.self, from: data) else { return }
        home = cached
    }

    private func saveCachedHome(_ value: FriendsHome, for userID: String) {
        let key = Self.homeCachePrefix + userID
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
