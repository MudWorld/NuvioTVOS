import XCTest
@testable import NuvioTV

@MainActor
final class FriendsTests: XCTestCase {
    private let backend = "https://friends.example.test"

    private func configuration() -> ServerConfiguration {
        ServerConfiguration(
            backendURL: backend,
            publishableKey: "public-test-key",
            capabilities: ServerCapabilities(),
            discoveryURL: nil
        )
    }

    private func session() -> AuthSession {
        AuthSession(
            accessToken: "test-token",
            refreshToken: "unused",
            userId: "u1",
            email: nil,
            expiresAt: nil,
            backendIdentity: backend
        )
    }

    // MARK: - Lenient Decoding & last_watched

    func testLenientDecodingWithLastWatchedAndMissingFields() throws {
        let json = """
        {
          "me": { "user_id": "u1", "username": "jordan" },
          "friends": [
            {
              "user_id": "u2",
              "username": "tom",
              "name": "Tom",
              "status": "offline",
              "last_seen_ms": 1700000000000,
              "last_watched": {
                "media": {
                  "type": "series",
                  "meta_id": "tt0388629",
                  "meta_type": "series",
                  "title": "Conan",
                  "season": 1,
                  "episode": 4
                },
                "at": 1699999900000
              },
              "unread": 3,
              "unknown_future_field": true
            },
            {
              "user_id": "u3"
            }
          ]
        }
        """
        let snapshot = try JSONDecoder().decode(FriendsSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.me.userID, "u1")
        XCTAssertEqual(snapshot.me.visibility, FriendsVisibility.all.rawValue)
        XCTAssertTrue(snapshot.me.shareLibrary)
        XCTAssertEqual(snapshot.friends.count, 2)

        let tom = snapshot.friends[0]
        XCTAssertEqual(tom.status, .offline)
        XCTAssertEqual(tom.unread, 3)
        XCTAssertEqual(tom.lastWatched?.media.title, "Conan")
        XCTAssertEqual(tom.lastWatched?.media.season, 1)
        XCTAssertEqual(tom.lastWatched?.media.episode, 4)
        XCTAssertEqual(tom.lastWatched?.at, 1_699_999_900_000)

        let minimal = snapshot.friends[1]
        XCTAssertEqual(minimal.id, "u3")
        XCTAssertEqual(minimal.status, .offline)
        XCTAssertNil(minimal.lastWatched)
        XCTAssertFalse(minimal.canAsk)
    }

    // MARK: - FriendActivity.progress

    func testFriendActivityProgressPlayingPausedAndClamped() {
        let media = FriendMedia(type: "movie", metaID: "tt1", metaType: "movie", title: "Dune")

        let unknownDuration = FriendActivity(media: media, positionMs: 50_000, durationMs: 0, paused: false, at: 1_000)
        XCTAssertNil(unknownDuration.progress(serverNowMs: 2_000))

        let playing = FriendActivity(media: media, positionMs: 30_000, durationMs: 120_000, paused: false, at: 1_000_000)
        XCTAssertEqual(playing.progress(serverNowMs: 1_030_000) ?? -1, 0.5, accuracy: 0.0001)
        // Clamped to max 5 minutes forward drift.
        XCTAssertEqual(playing.progress(serverNowMs: 2_000_000) ?? -1, 1.0, accuracy: 0.0001)

        let paused = FriendActivity(media: media, positionMs: 30_000, durationMs: 120_000, paused: true, at: 1_000_000)
        XCTAssertEqual(paused.progress(serverNowMs: 1_030_000) ?? -1, 0.25, accuracy: 0.0001)
    }

    // MARK: - FriendsPreferences & QuietPeriods

    func testPreferencesAllowsMutedAndQuietWhileWatching() {
        var prefs = FriendsPreferences()
        prefs.mutedFriends.insert("muted-id")

        XCTAssertFalse(prefs.allows(.invite, friendID: "muted-id", watching: false))
        XCTAssertTrue(prefs.allows(.info, friendID: "muted-id", watching: true))

        XCTAssertFalse(prefs.allows(.message, friendID: "f1", watching: true))
        XCTAssertFalse(prefs.allows(.online, friendID: "f1", watching: true))
        XCTAssertFalse(prefs.allows(.watching, friendID: "f1", watching: true))
        XCTAssertFalse(prefs.allows(.recommendation, friendID: "f1", watching: true))
        XCTAssertTrue(prefs.allows(.invite, friendID: "f1", watching: true))
        XCTAssertTrue(prefs.allows(.ask, friendID: "f1", watching: true))

        prefs.quietWhileWatching = false
        XCTAssertTrue(prefs.allows(.message, friendID: "f1", watching: true))

        prefs.notifyMessages = false
        XCTAssertFalse(prefs.allows(.message, friendID: "f1", watching: false))
    }

    func testPreferencesPersistenceRoundTrip() throws {
        let suiteName = "FriendsPreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var prefs = FriendsPreferences()
        XCTAssertFalse(prefs.enabledOnTv)
        prefs.enabledOnTv = true
        prefs.notifyOnline = false
        prefs.quietWhileWatching = false
        prefs.mutedFriends = ["u9"]
        prefs.save(to: defaults)

        let loaded = FriendsPreferences.load(from: defaults)
        XCTAssertEqual(loaded, prefs)
        XCTAssertTrue(loaded.enabledOnTv)
    }

    func testPreferencesLenientDecodeDefaultsEnabledOnTvToFalse() throws {
        let legacyJSON = """
        {
          "notifyMessages": false,
          "notifyOnline": true,
          "notifyWatching": true,
          "notifyInvites": true,
          "notifyRecommendations": false,
          "quietWhileWatching": false,
          "mutedFriends": ["f-muted"]
        }
        """
        let decoded = try JSONDecoder().decode(FriendsPreferences.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.enabledOnTv)
        XCTAssertFalse(decoded.notifyMessages)
        XCTAssertTrue(decoded.notifyOnline)
        XCTAssertFalse(decoded.notifyRecommendations)
        XCTAssertFalse(decoded.quietWhileWatching)
        XCTAssertEqual(decoded.mutedFriends, ["f-muted"])
    }

    func testQuietPeriodsCooldowns() {
        var quiet = FriendsQuietPeriods()
        let start = Date(timeIntervalSince1970: 10_000)
        let offline = Friend(person: FriendPerson(userID: "f1", name: "Tom"), status: .offline)
        let online = Friend(person: FriendPerson(userID: "f1", name: "Tom"), status: .online)
        let watchingA = Friend(
            person: FriendPerson(userID: "f1", name: "Tom"),
            status: .watching,
            activity: FriendActivity(media: FriendMedia(type: "movie", metaID: "tt1", metaType: "movie", title: "Dune"))
        )
        let watchingB = Friend(
            person: FriendPerson(userID: "f1", name: "Tom"),
            status: .watching,
            activity: FriendActivity(media: FriendMedia(type: "movie", metaID: "tt2", metaType: "movie", title: "Arrival"))
        )

        XCTAssertEqual(quiet.announcement(from: offline, to: online, now: start), .online)
        XCTAssertNil(quiet.announcement(from: offline, to: online, now: start.addingTimeInterval(60)))
        XCTAssertEqual(quiet.announcement(from: offline, to: online, now: start.addingTimeInterval(FriendsQuietPeriods.online + 1)), .online)

        XCTAssertEqual(quiet.announcement(from: online, to: watchingA, now: start.addingTimeInterval(700)), .watching)
        XCTAssertNil(quiet.announcement(from: online, to: watchingA, now: start.addingTimeInterval(800)))
        XCTAssertEqual(quiet.announcement(from: watchingA, to: watchingB, now: start.addingTimeInterval(810)), .watching)
    }

    // MARK: - FriendsRules & FriendsText

    func testFriendsRulesSortingMergingAndBadge() {
        let a = Friend(person: FriendPerson(userID: "1", name: "Anna"), status: .online, unread: 2)
        let b = Friend(person: FriendPerson(userID: "2", name: "Berta"), status: .watching, unread: 1)
        let c = Friend(person: FriendPerson(userID: "3", name: "Chris"), status: .offline, lastSeenMs: 200)
        let d = Friend(person: FriendPerson(userID: "4", name: "Dora"), status: .offline, lastSeenMs: 500)

        let sorted = FriendsRules.sorted([a, c, d, b])
        XCTAssertEqual(sorted.map(\.id), ["2", "1", "4", "3"])
        XCTAssertEqual(FriendsRules.badge(friends: sorted, incoming: 2, invites: 1), 6)

        let local = FriendMessage(serverID: 0, sender: "u1", target: "u2", body: "Hi", clientID: "c1", sentAt: 100, mine: true, pending: true)
        let confirmed = FriendMessage(serverID: 42, sender: "u1", target: "u2", body: "Hi", clientID: "c1", sentAt: 101, mine: true)
        let merged = FriendsRules.merge([local], [confirmed])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].serverID, 42)
        XCTAssertFalse(merged[0].pending)
    }

    func testFriendsTextFormattingAndErrors() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_700_100_000)
        let earlier = now.addingTimeInterval(-3 * 86_400)
        let future = now.addingTimeInterval(60)

        XCTAssertEqual(FriendsText.day(of: now, now: now, calendar: cal), .today)
        XCTAssertEqual(FriendsText.day(of: future, now: now, calendar: cal), .today)
        XCTAssertEqual(FriendsText.day(of: now.addingTimeInterval(-86_400), now: now, calendar: cal), .yesterday)
        XCTAssertEqual(FriendsText.day(of: earlier, now: now, calendar: cal), .earlier)

        let movie = FriendMedia(type: "movie", metaID: "tt1", metaType: "movie", title: "Dune")
        XCTAssertEqual(FriendsText.label(movie), "Dune")

        let ep = FriendMedia(type: "series", metaID: "tt2", metaType: "series", title: "Dark", season: 1, episode: 2)
        XCTAssertTrue(FriendsText.label(ep).hasPrefix("Dark · S1 "))

        XCTAssertEqual(FriendsError(code: "not_found"), .notFound)
        XCTAssertEqual(FriendsError(code: "self"), .isSelf)
        XCTAssertEqual(FriendsError(code: "already_friends"), .alreadyFriends)
        XCTAssertEqual(FriendsError(code: "too_many"), .tooMany)
        XCTAssertEqual(FriendsError(code: "rate_limited"), .rateLimited)
        XCTAssertEqual(FriendsError(code: "not_friends"), .notFriends)
        XCTAssertEqual(FriendsError(code: "not_watching"), .notWatching)
        XCTAssertEqual(FriendsError(code: "cannot_answer"), .cannotAnswer)
        XCTAssertEqual(FriendsError(code: "not_member"), .notMember)
        XCTAssertEqual(FriendsError(code: "other_unknown"), .network)
        XCTAssertNil(FriendsError(code: nil))
    }

    // MARK: - FriendsAPI RPC Contracts

    func testFriendsAPIRPCPathsAndPayloads() async throws {
        var requests: [URLRequest] = []
        let api = FriendsAPI(
            configurationProvider: { self.configuration() },
            sessionProvider: { self.session() },
            transport: { request in
                requests.append(request)
                let body: String
                switch request.url!.lastPathComponent {
                case "friends_state":
                    body = #"{"me":{"user_id":"u1","username":"jordan"},"friends":[],"incoming":[],"outgoing":[],"invites":[]}"#
                case "friends_settings":
                    body = #"{"visibility":"online","share_library":false}"#
                case "friends_messages":
                    body = #"{"messages":[],"more":false}"#
                case "friends_shared_list":
                    body = #"{"items":[]}"#
                case "friends_home":
                    body = #"{"recommended":[],"watchlists":[]}"#
                case "friends_profile":
                    body = #"{"together":{"minutes":0,"titles":[],"counted":false},"for_both":[],"for_both_ready":true}"#
                case "friends_recommend", "friends_shared_add":
                    body = #"{"ok":true,"count":1}"#
                default:
                    body = #"{"ok":true}"#
                }
                return (
                    Data(body.utf8),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                )
            }
        )

        let media = FriendMedia(type: "movie", metaID: "tt1", metaType: "movie", title: "Dune")
        _ = try await api.state(avatarURL: "https://example.com/a.png")
        _ = try await api.request(username: "tom")
        _ = try await api.respond(userID: "u2", accept: true)
        _ = try await api.remove(userID: "u2")
        _ = try await api.settings(visibility: .online, shareLibrary: false)
        _ = try await api.activity(deviceID: "atv", profileID: 1, media: media, positionMs: 1000, durationMs: 5000, paused: false)
        _ = try await api.send(userID: "u2", body: "Hallo", clientID: "c1")
        _ = try await api.messages(userID: "u2", before: 50)
        _ = try await api.read(userID: "u2")
        _ = try await api.recommend(userIDs: ["u2"], media: media, note: "Super!")
        _ = try await api.recommendDismiss(metaID: "tt1")
        _ = try await api.sharedList(userID: "u2")
        _ = try await api.sharedAdd(userIDs: ["u2"], media: media)
        _ = try await api.sharedRemove(userID: "u2", metaID: "tt1")
        _ = try await api.home()
        _ = try await api.askJoin(userID: "u2")
        _ = try await api.invite(userID: "u2", partyID: "p1", answers: "ask1")
        _ = try await api.inviteDone(id: "inv1", declined: true)
        _ = try await api.profile(userID: "u2")

        XCTAssertEqual(requests.map { $0.url!.lastPathComponent }, [
            "friends_state",
            "friends_request",
            "friends_respond",
            "friends_remove",
            "friends_settings",
            "friends_activity",
            "friends_send",
            "friends_messages",
            "friends_read",
            "friends_recommend",
            "friends_recommend_dismiss",
            "friends_shared_list",
            "friends_shared_add",
            "friends_shared_remove",
            "friends_home",
            "friends_ask_join",
            "friends_invite",
            "friends_invite_done",
            "friends_profile",
        ])
    }
}
