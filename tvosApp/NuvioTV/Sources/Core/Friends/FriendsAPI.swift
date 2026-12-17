import Foundation

struct FriendsSettingsResult: Decodable, Equatable {
    let visibility: String
    let shareLibrary: Bool

    enum CodingKeys: String, CodingKey {
        case visibility
        case shareLibrary = "share_library"
    }

    init(visibility: String = FriendsVisibility.all.rawValue, shareLibrary: Bool = true) {
        self.visibility = visibility
        self.shareLibrary = shareLibrary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        visibility = (try? c.decodeIfPresent(String.self, forKey: .visibility)) ?? FriendsVisibility.all.rawValue
        shareLibrary = (try? c.decodeIfPresent(Bool.self, forKey: .shareLibrary)) ?? true
    }
}

struct FriendsBatchResult: Decodable, Equatable {
    let ok: Bool
    let count: Int
    let error: String?

    enum CodingKeys: String, CodingKey { case ok, count, error }

    init(ok: Bool = false, count: Int = 0, error: String? = nil) {
        self.ok = ok
        self.count = count
        self.error = error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        error = try? c.decodeIfPresent(String.self, forKey: .error)
    }
}

@MainActor
final class FriendsAPI {
    typealias ConfigurationProvider = @MainActor () -> ServerConfiguration
    typealias SessionProvider = @MainActor () async -> AuthSession?
    typealias Transport = @MainActor (URLRequest) async throws -> (Data, URLResponse)

    private let configurationProvider: ConfigurationProvider
    private let sessionProvider: SessionProvider
    private let transport: Transport

    init(
        configurationProvider: @escaping ConfigurationProvider = { AuthConfig.currentConfiguration },
        sessionProvider: @escaping SessionProvider,
        transport: @escaping Transport = { request in try await URLSession.shared.data(for: request) }
    ) {
        self.configurationProvider = configurationProvider
        self.sessionProvider = sessionProvider
        self.transport = transport
    }

    func state(avatarURL: String? = nil) async throws -> FriendsSnapshot {
        var params: [String: Any] = [:]
        if let avatarURL, avatarURL.hasPrefix("https://") {
            params["p_avatar_url"] = String(avatarURL.prefix(512))
        }
        return try await call("friends_state", params: params)
    }

    func request(username: String) async throws -> FriendsResult {
        try await call("friends_request", params: ["p_username": username])
    }

    func respond(userID: String, accept: Bool) async throws -> FriendsResult {
        try await call("friends_respond", params: ["p_user_id": userID, "p_accept": accept])
    }

    func remove(userID: String) async throws -> FriendsResult {
        try await call("friends_remove", params: ["p_user_id": userID])
    }

    func settings(visibility: FriendsVisibility? = nil, shareLibrary: Bool? = nil) async throws -> FriendsSettingsResult {
        var params: [String: Any] = [:]
        if let visibility { params["p_visibility"] = visibility.rawValue }
        if let shareLibrary { params["p_share_library"] = shareLibrary }
        return try await call("friends_settings", params: params)
    }

    func activity(
        deviceID: String,
        profileID: Int?,
        media: FriendMedia?,
        positionMs: Int64? = nil,
        durationMs: Int64? = nil,
        paused: Bool? = nil
    ) async throws -> FriendsResult {
        var params: [String: Any] = ["p_device_id": deviceID]
        if let profileID { params["p_profile_id"] = profileID }
        if let media {
            params["p_media"] = media.json
            params["p_position_ms"] = max(0, positionMs ?? 0)
            params["p_duration_ms"] = max(0, durationMs ?? 0)
            params["p_paused"] = paused ?? false
        }
        return try await call("friends_activity", params: params)
    }

    func send(userID: String, body: String, clientID: String? = nil) async throws -> FriendsResult {
        var params: [String: Any] = ["p_user_id": userID, "p_body": body]
        if let clientID, !clientID.isEmpty { params["p_client_id"] = clientID }
        return try await call("friends_send", params: params)
    }

    func messages(userID: String, before: Int64? = nil) async throws -> FriendMessages {
        var params: [String: Any] = ["p_user_id": userID]
        if let before { params["p_before"] = before }
        return try await call("friends_messages", params: params)
    }

    func read(userID: String) async throws -> FriendsResult {
        try await call("friends_read", params: ["p_user_id": userID])
    }

    func recommend(userIDs: [String], media: FriendMedia, note: String? = nil) async throws -> FriendsBatchResult {
        var params: [String: Any] = [
            "p_user_ids": userIDs,
            "p_media": media.json,
        ]
        if let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            params["p_note"] = String(trimmed.prefix(200))
        }
        return try await call("friends_recommend", params: params)
    }

    func recommendDismiss(metaID: String) async throws -> FriendsResult {
        try await call("friends_recommend_dismiss", params: ["p_meta_id": metaID])
    }

    func sharedList(userID: String) async throws -> SharedTitles {
        try await call("friends_shared_list", params: ["p_user_id": userID])
    }

    func sharedAdd(userIDs: [String], media: FriendMedia) async throws -> FriendsBatchResult {
        try await call("friends_shared_add", params: [
            "p_user_ids": userIDs,
            "p_media": media.json,
        ])
    }

    func sharedRemove(userID: String, metaID: String) async throws -> FriendsResult {
        try await call("friends_shared_remove", params: [
            "p_user_id": userID,
            "p_meta_id": metaID,
        ])
    }

    func home() async throws -> FriendsHome {
        try await call("friends_home", params: [:])
    }

    func askJoin(userID: String) async throws -> FriendsResult {
        try await call("friends_ask_join", params: ["p_user_id": userID])
    }

    func invite(userID: String, partyID: String, answers: String? = nil) async throws -> FriendsResult {
        var params: [String: Any] = [
            "p_user_id": userID,
            "p_party_id": partyID,
        ]
        if let answers, !answers.isEmpty { params["p_answers"] = answers }
        return try await call("friends_invite", params: params)
    }

    func inviteDone(id: String, declined: Bool = false) async throws -> FriendsResult {
        try await call("friends_invite_done", params: [
            "p_id": id,
            "p_declined": declined,
        ])
    }

    func profile(userID: String) async throws -> FriendProfile {
        try await call("friends_profile", params: ["p_user_id": userID])
    }

    // MARK: - Transport

    private func endpoint(_ function: String, configuration: ServerConfiguration) throws -> URL {
        guard !configuration.publishableKey.isEmpty,
              var components = URLComponents(string: configuration.normalizedBackendURL),
              let scheme = components.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else {
            throw FriendsError.network
        }
        components.scheme = scheme
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .split(separator: "/").map(String.init).reduce("") { $0 + "/" + $1 }
            + "/rest/v1/rpc/" + function
        guard let url = components.url else { throw FriendsError.network }
        return url
    }

    private func call<Response: Decodable>(_ function: String, params: [String: Any]) async throws -> Response {
        let configuration = configurationProvider()
        let url = try endpoint(function, configuration: configuration)
        guard let session = await sessionProvider(), !session.accessToken.isEmpty else {
            throw FriendsError.network
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: params)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw FriendsError.network
        }

        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw FriendsError.network
        }
        let body = data.isEmpty ? Data("{}".utf8) : data
        do {
            return try JSONDecoder().decode(Response.self, from: body)
        } catch {
            throw FriendsError.network
        }
    }
}
