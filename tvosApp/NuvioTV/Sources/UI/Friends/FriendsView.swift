import SwiftUI

struct FriendAvatarView: View {
    let name: String
    let avatarURL: String?
    let avatarColor: String?
    var size: CGFloat = 68

    var body: some View {
        Group {
            if let raw = avatarURL?.trimmingCharacters(in: .whitespacesAndNewlines),
               raw.hasPrefix("https://"),
               let url = URL(string: raw) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        fallbackCircle
                    }
                }
            } else {
                fallbackCircle
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1.5))
    }

    private var fallbackCircle: some View {
        let initial = name.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "?"
        return Text(initial)
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Self.color(from: avatarColor), in: Circle())
    }

    static func color(from hexString: String?) -> Color {
        guard let hexString,
              hexString.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil,
              let hex = UInt64(String(hexString.dropFirst()), radix: 16) else {
            return Color(red: 0.20, green: 0.36, blue: 0.56)
        }
        return Color(
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255
        )
    }
}

@MainActor
struct FriendsView: View {
    @ObservedObject var store = FriendsStore.shared
    let onOpenProfile: () -> Void
    var onOpenTitle: ((String, String) -> Void)? = nil

    @State private var selectedFriendID: String?
    @State private var showingAddFriend = false
    @State private var showingSettings = false
    @FocusState private var focusedKey: String?
    @AppStorage(SettingsKey.amoled) private var amoled = false
    @AppStorage(SettingsKey.bodyColor) private var bodyColor = SettingsBackground.charcoal.rawValue

    private var selectedFriend: Friend? {
        guard let selectedFriendID else { return nil }
        return store.friends.first(where: { $0.id == selectedFriendID })
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 30) {
                headerRow

                if !store.isSignedIn {
                    gateCard(
                        title: L10n.string("friends_gate_signin_title", fallback: "Sign in to see friends"),
                        subtitle: L10n.string("friends_gate_signin_subtitle", fallback: "Connect your WatchParty account to add friends, chat, and watch together."),
                        buttonTitle: L10n.string("action_sign_in", fallback: "Sign In")
                    )
                } else if !store.isMainProfile {
                    gateCard(
                        title: L10n.string("friends_gate_profile1_title", fallback: "Available on main profile only"),
                        subtitle: L10n.string("friends_gate_profile1_subtitle", fallback: "Friends are only active on Profile 1 so other profiles in your household remain private."),
                        buttonTitle: L10n.string("friends_switch_profile", fallback: "Switch Profile")
                    )
                } else {
                    if !store.invites.isEmpty {
                        invitesSection
                    }
                    if !store.incoming.isEmpty {
                        incomingRequestsSection
                    }
                    friendsListSection
                    if !store.outgoing.isEmpty {
                        outgoingRequestsSection
                    }
                }
            }
            .padding(.horizontal, 49)
            .padding(.top, 56)
            .padding(.bottom, 64)
        }
        .background(Color.nuvioBackground(amoled: amoled, body: bodyColor).ignoresSafeArea())
        .onAppear {
            if store.isAvailable {
                Task { await store.refreshState() }
            }
            if focusedKey == nil {
                focusedKey = store.isAvailable ? "add-friend" : "gate-action"
            }
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { selectedFriend != nil },
                set: { if !$0 { selectedFriendID = nil } }
            )
        ) {
            if let friend = selectedFriend {
                FriendDetailView(
                    friend: friend,
                    onOpenTitle: { metaID, type in
                        selectedFriendID = nil
                        onOpenTitle?(metaID, type)
                    },
                    onDismiss: {
                        selectedFriendID = nil
                    }
                )
            }
        }
        .sheet(isPresented: $showingAddFriend) {
            AddFriendSheet(onDismiss: { showingAddFriend = false })
        }
        .sheet(isPresented: $showingSettings) {
            FriendsSettingsView(onDismiss: { showingSettings = false })
        }
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.string("friends_tab_title", fallback: "Friends"))
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                if let me = store.me, !me.username.isEmpty, store.isAvailable {
                    Text("@\(me.username) · \(visibilityLabel(me.visibility))")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                }
            }

            Spacer()

            if store.isAvailable {
                HStack(spacing: 16) {
                    toolbarButton(
                        title: L10n.string("friends_add_button", fallback: "Add Friend"),
                        systemImage: "person.badge.plus",
                        focusKey: "add-friend"
                    ) {
                        showingAddFriend = true
                    }

                    toolbarButton(
                        title: L10n.string("friends_settings_title", fallback: "Settings"),
                        systemImage: "gearshape.fill",
                        focusKey: "friends-settings"
                    ) {
                        showingSettings = true
                    }

                    toolbarButton(
                        title: L10n.string("friends_refresh", fallback: "Refresh"),
                        systemImage: "arrow.clockwise",
                        focusKey: "friends-refresh"
                    ) {
                        Task { await store.refreshState() }
                    }
                }
            }
        }
    }

    private func toolbarButton(
        title: String,
        systemImage: String,
        focusKey: String,
        action: @escaping () -> Void
    ) -> some View {
        let isFocused = focusedKey == focusKey
        return Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .background(
                    isFocused ? Color.white : Color.white.opacity(0.12),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(isFocused ? AppFocusOutline.color : Color.white.opacity(0.14), lineWidth: isFocused ? 3 : 1)
                )
        }
        .buttonStyle(PosterCardButtonStyle())
        .focusEffectDisabledIfAvailable()
        .focused($focusedKey, equals: focusKey)
    }

    private func gateCard(title: String, subtitle: String, buttonTitle: String) -> some View {
        let isFocused = focusedKey == "gate-action"
        return VStack(alignment: .leading, spacing: 20) {
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.system(size: 21))
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onOpenProfile) {
                Text(buttonTitle)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(isFocused ? .black : .white)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 14)
                    .background(isFocused ? Color.white : Color.white.opacity(0.16), in: Capsule())
            }
            .buttonStyle(PosterCardButtonStyle())
            .focusEffectDisabledIfAvailable()
            .focused($focusedKey, equals: "gate-action")
        }
        .padding(32)
        .frame(maxWidth: 780, alignment: .leading)
        .modifier(LiquidGlassSurface(cornerRadius: 28))
    }

    // MARK: - Open Invites

    private var invitesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("friends_invites_section", fallback: "Open Invitations"))
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            ForEach(store.invites) { invite in
                HStack(spacing: 20) {
                    FriendAvatarView(
                        name: invite.from.name,
                        avatarURL: invite.from.avatarURL,
                        avatarColor: invite.from.avatarColor,
                        size: 62
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(invite.from.name)
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(.white)
                        let mediaTitle = invite.media.map(FriendsText.label) ?? ""
                        Text(
                            invite.isAsk
                                ? L10n.format("friends_notice_ask", fallback: "wants to watch %1$s with you", mediaTitle)
                                : L10n.format("friends_notice_invite", fallback: "invited you to watch %1$s", mediaTitle)
                        )
                        .font(.system(size: 19))
                        .foregroundStyle(.white.opacity(0.78))
                    }

                    Spacer()

                    pillActionButton(
                        title: invite.isAsk
                            ? L10n.string("friends_accept", fallback: "Accept")
                            : L10n.string("friends_join", fallback: "Join"),
                        focusKey: "invite-accept-\(invite.id)",
                        prominent: true
                    ) {
                        Task { await store.acceptInvite(invite) }
                    }

                    pillActionButton(
                        title: L10n.string("friends_decline", fallback: "Decline"),
                        focusKey: "invite-decline-\(invite.id)",
                        prominent: false
                    ) {
                        Task { await store.declineInvite(invite) }
                    }
                }
                .padding(22)
                .modifier(LiquidGlassSurface(cornerRadius: 24, prominent: true))
            }
        }
    }

    // MARK: - Incoming Requests

    private var incomingRequestsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("friends_incoming_requests", fallback: "Friend Requests"))
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            ForEach(store.incoming) { person in
                HStack(spacing: 18) {
                    FriendAvatarView(
                        name: person.name,
                        avatarURL: person.avatarURL,
                        avatarColor: person.avatarColor,
                        size: 58
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(person.name)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                        if !person.username.isEmpty {
                            Text("@\(person.username)")
                                .font(.system(size: 17))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                    }
                    Spacer()
                    pillActionButton(
                        title: L10n.string("friends_accept", fallback: "Accept"),
                        focusKey: "req-accept-\(person.userID)",
                        prominent: true
                    ) {
                        Task { await store.respondToRequest(userID: person.userID, accept: true) }
                    }
                    pillActionButton(
                        title: L10n.string("friends_decline", fallback: "Decline"),
                        focusKey: "req-decline-\(person.userID)",
                        prominent: false
                    ) {
                        Task { await store.respondToRequest(userID: person.userID, accept: false) }
                    }
                }
                .padding(20)
                .modifier(LiquidGlassSurface(cornerRadius: 22))
            }
        }
    }

    // MARK: - Friends List

    private var friendsListSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L10n.format("friends_count_header", fallback: "Friends (%1$d)", store.friends.count))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                if store.isLoading {
                    ProgressView()
                        .tint(.white)
                        .padding(.leading, 8)
                }
            }

            if store.friends.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.string("friends_empty_title", fallback: "No friends yet"))
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.white)
                    Text(L10n.string("friends_empty_subtitle", fallback: "Add friends by their WatchParty username to see what they are watching, chat, and share recommendations."))
                        .font(.system(size: 19))
                        .foregroundStyle(.white.opacity(0.68))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(LiquidGlassSurface(cornerRadius: 24))
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 22), GridItem(.flexible(), spacing: 22)],
                    spacing: 22
                ) {
                    ForEach(store.friends) { friend in
                        friendCard(friend)
                    }
                }
            }
        }
    }

    private func friendCard(_ friend: Friend) -> some View {
        let focusID = "friend-\(friend.id)"
        let isFocused = focusedKey == focusID
        let nowMs = store.serverNowMs
        let statusLine = FriendsText.status(friend, nowMs: nowMs)
        let progress = friend.activity?.progress(serverNowMs: nowMs)

        return Button {
            selectedFriendID = friend.id
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    ZStack(alignment: .bottomTrailing) {
                        FriendAvatarView(
                            name: friend.name,
                            avatarURL: friend.person.avatarURL,
                            avatarColor: friend.person.avatarColor,
                            size: 68
                        )
                        Circle()
                            .fill(statusColor(friend.status))
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.85), lineWidth: 2.5))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(friend.name)
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)

                            if friend.unread > 0 {
                                Text("\(friend.unread)")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 3)
                                    .background(AppFocusOutline.color, in: Capsule())
                            }
                        }

                        if !friend.person.username.isEmpty {
                            Text("@\(friend.person.username)")
                                .font(.system(size: 17))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                        }

                        Text(statusLine)
                            .font(.system(size: 19, weight: friend.status == .watching ? .semibold : .regular))
                            .foregroundStyle(friend.status == .watching ? Color.green.opacity(0.95) : .white.opacity(0.75))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                }

                if let progress {
                    ProgressView(value: progress)
                        .tint(Color.green.opacity(0.9))
                }

                if let party = friend.party, !party.isEmpty {
                    Label(
                        L10n.format("friends_party_with", fallback: "In Watch Party with %1$s", party.joined(separator: ", ")),
                        systemImage: "person.2.fill"
                    )
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
                } else if friend.activity == nil, let last = friend.lastWatched {
                    Text(FriendsText.lastWatched(last))
                        .font(.system(size: 17))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
            .modifier(LiquidGlassSurface(cornerRadius: 24))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        isFocused ? AppFocusOutline.color : Color.white.opacity(0.08),
                        lineWidth: isFocused ? AppFocusOutline.width : 1
                    )
            )
            .scaleEffect(isFocused ? 1.025 : 1)
            .animation(.easeOut(duration: 0.14), value: isFocused)
        }
        .buttonStyle(PosterCardButtonStyle())
        .focusEffectDisabledIfAvailable()
        .focused($focusedKey, equals: focusID)
    }

    // MARK: - Outgoing Requests

    private var outgoingRequestsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("friends_outgoing_requests", fallback: "Sent Requests"))
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))

            ForEach(store.outgoing) { person in
                HStack(spacing: 16) {
                    FriendAvatarView(
                        name: person.name,
                        avatarURL: person.avatarURL,
                        avatarColor: person.avatarColor,
                        size: 50
                    )
                    Text(person.name)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                    if !person.username.isEmpty {
                        Text("@\(person.username)")
                            .font(.system(size: 17))
                            .foregroundStyle(.white.opacity(0.58))
                    }
                    Spacer()
                    pillActionButton(
                        title: L10n.string("friends_withdraw", fallback: "Withdraw"),
                        focusKey: "req-withdraw-\(person.userID)",
                        prominent: false
                    ) {
                        Task { await store.removeFriendOrRequest(userID: person.userID) }
                    }
                }
                .padding(18)
                .modifier(LiquidGlassSurface(cornerRadius: 20))
            }
        }
    }

    private func pillActionButton(
        title: String,
        focusKey: String,
        prominent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isFocused = focusedKey == focusKey
        return Button(action: action) {
            Text(title)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, 20)
                .padding(.vertical, 11)
                .background(
                    isFocused ? Color.white : (prominent ? AppFocusOutline.color.opacity(0.32) : Color.white.opacity(0.14)),
                    in: Capsule()
                )
        }
        .buttonStyle(PosterCardButtonStyle())
        .focusEffectDisabledIfAvailable()
        .focused($focusedKey, equals: focusKey)
    }

    private func statusColor(_ status: FriendStatus) -> Color {
        switch status {
        case .watching: return .green
        case .online: return Color(red: 0.25, green: 0.85, blue: 0.50)
        case .offline: return .gray
        }
    }

    private func visibilityLabel(_ raw: String) -> String {
        switch FriendsVisibility(rawValue: raw) ?? .all {
        case .all: return L10n.string("friends_visibility_all", fallback: "Visible to all")
        case .online: return L10n.string("friends_visibility_online", fallback: "Online status only")
        case .hidden: return L10n.string("friends_visibility_hidden", fallback: "Hidden")
        }
    }
}

private struct AddFriendSheet: View {
    @ObservedObject private var store = FriendsStore.shared
    let onDismiss: () -> Void

    @State private var username = ""
    @State private var isSending = false
    @State private var feedback: String?
    @State private var isError = false
    @FocusState private var focusedField: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text(L10n.string("friends_add_title", fallback: "Add Friend"))
                .font(.system(size: 36, weight: .bold))
                .foregroundStyle(.white)

            Text(L10n.string("friends_add_hint", fallback: "Enter your friend's WatchParty username."))
                .font(.system(size: 21))
                .foregroundStyle(.white.opacity(0.75))

            TextField(L10n.string("account_username", fallback: "Username"), text: $username)
                .textContentType(.username)
                .autocorrectionDisabled()
                .focused($focusedField, equals: "username")

            if let feedback {
                Text(feedback)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isError ? .red : .green)
            }

            HStack(spacing: 18) {
                Button {
                    submit()
                } label: {
                    Text(isSending
                        ? L10n.string("friends_sending", fallback: "Sending…")
                        : L10n.string("friends_send_request", fallback: "Send Request"))
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(focusedField == "send" ? .black : .white)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 14)
                        .background(focusedField == "send" ? Color.white : Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(PosterCardButtonStyle())
                .focusEffectDisabledIfAvailable()
                .focused($focusedField, equals: "send")
                .disabled(isSending || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button(action: onDismiss) {
                    Text(L10n.string("action_close", fallback: "Close"))
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(focusedField == "close" ? .black : .white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 14)
                        .background(focusedField == "close" ? Color.white : Color.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(PosterCardButtonStyle())
                .focusEffectDisabledIfAvailable()
                .focused($focusedField, equals: "close")
            }
        }
        .padding(44)
        .frame(maxWidth: 740, alignment: .leading)
        .loginGlassPanel()
        .onAppear { focusedField = "username" }
        .onExitCommand(perform: onDismiss)
    }

    private func submit() {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else { return }
        isSending = true
        feedback = nil
        Task {
            let error = await store.sendFriendRequest(username: trimmed)
            isSending = false
            if let error {
                isError = true
                feedback = error.message
            } else {
                isError = false
                feedback = L10n.format("friends_request_sent", fallback: "Friend request sent to %1$s.", trimmed)
                username = ""
            }
        }
    }
}
