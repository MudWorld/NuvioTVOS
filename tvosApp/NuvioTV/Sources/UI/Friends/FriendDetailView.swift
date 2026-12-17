import SwiftUI

@MainActor
struct FriendDetailView: View {
    let friend: Friend
    var onOpenTitle: ((String, String) -> Void)? = nil
    let onDismiss: () -> Void

    @ObservedObject private var store = FriendsStore.shared
    @State private var draft = ""
    @State private var isSending = false
    @State private var isLoadingOlder = false
    @State private var statusBanner: String?
    @State private var confirmingRemove = false
    @FocusState private var focusedControl: String?
    @AppStorage(SettingsKey.amoled) private var amoled = false
    @AppStorage(SettingsKey.bodyColor) private var bodyColor = SettingsBackground.charcoal.rawValue

    private var currentFriend: Friend {
        store.friends.first(where: { $0.id == friend.id }) ?? friend
    }

    private var messages: [FriendMessage] {
        store.messagesByFriend[friend.id] ?? []
    }

    private var sharedItems: [SharedTitle] {
        store.sharedByFriend[friend.id] ?? []
    }

    private var profile: FriendProfile? {
        store.profileByFriend[friend.id]
    }

    private var isMuted: Bool {
        store.preferences.mutedFriends.contains(friend.id)
    }

    private var hasMoreMessages: Bool {
        store.hasMoreMessagesByFriend[friend.id] == true
    }

    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            leftColumn
                .frame(maxWidth: .infinity, alignment: .topLeading)

            chatColumn
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 49)
        .padding(.top, 42)
        .padding(.bottom, 42)
        .background(Color.nuvioBackground(amoled: amoled, body: bodyColor).ignoresSafeArea())
        .onAppear {
            store.activeFriendChatID = friend.id
            focusedControl = currentFriend.activity != nil && currentFriend.canAsk ? "ask-join" : "chat-input"
            Task {
                _ = await store.loadMessages(friendID: friend.id, loadOlder: false)
                await store.loadSharedList(friendID: friend.id)
                await store.loadProfile(friendID: friend.id)
            }
        }
        .onDisappear {
            if store.activeFriendChatID == friend.id {
                store.activeFriendChatID = nil
            }
        }
        .onExitCommand(perform: onDismiss)
        .confirmationDialog(
            L10n.format("friends_remove_confirm_title", fallback: "Remove %1$s from friends?", currentFriend.name),
            isPresented: $confirmingRemove
        ) {
            Button(L10n.string("friends_remove_confirm", fallback: "Remove Friend"), role: .destructive) {
                Task {
                    _ = await store.removeFriendOrRequest(userID: friend.id)
                    onDismiss()
                }
            }
            Button(L10n.string("action_cancel", fallback: "Cancel"), role: .cancel) {}
        }
    }

    // MARK: - Left Column (Header, Actions, Together)

    private var leftColumn: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 24) {
                headerCard
                actionButtonsRow

                if let statusBanner {
                    Text(statusBanner)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                togetherSection
            }
        }
    }

    private var headerCard: some View {
        let nowMs = store.serverNowMs
        let progress = currentFriend.activity?.progress(serverNowMs: nowMs)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                FriendAvatarView(
                    name: currentFriend.name,
                    avatarURL: currentFriend.person.avatarURL,
                    avatarColor: currentFriend.person.avatarColor,
                    size: 82
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(currentFriend.name)
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    if !currentFriend.person.username.isEmpty {
                        Text("@\(currentFriend.person.username)")
                            .font(.system(size: 18))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Text(FriendsText.status(currentFriend, nowMs: nowMs))
                        .font(.system(size: 20, weight: currentFriend.status == .watching ? .semibold : .regular))
                        .foregroundStyle(currentFriend.status == .watching ? Color.green.opacity(0.95) : .white.opacity(0.78))
                }
                Spacer()
                actionPill(
                    title: L10n.string("action_go_back", fallback: "Back"),
                    systemImage: "chevron.left",
                    focusKey: "back"
                ) {
                    onDismiss()
                }
            }

            if let progress {
                ProgressView(value: progress)
                    .tint(Color.green.opacity(0.9))
            }

            if let party = currentFriend.party, !party.isEmpty {
                Label(
                    L10n.format("friends_party_with", fallback: "In Watch Party with %1$s", party.joined(separator: ", ")),
                    systemImage: "person.2.fill"
                )
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
            } else if currentFriend.activity == nil, let last = currentFriend.lastWatched {
                Text(FriendsText.lastWatched(last))
                    .font(.system(size: 18))
                    .foregroundStyle(.white.opacity(0.62))
            }
        }
        .padding(24)
        .modifier(LiquidGlassSurface(cornerRadius: 26))
    }

    private var actionButtonsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                if currentFriend.activity != nil && currentFriend.canAsk {
                    actionPill(
                        title: L10n.string("friends_watch_along", fallback: "Watch Along"),
                        systemImage: "play.tv",
                        focusKey: "ask-join",
                        prominent: true
                    ) {
                        Task {
                            if let error = await store.askToJoin(friendID: friend.id) {
                                statusBanner = error.message
                            } else {
                                statusBanner = L10n.format("friends_ask_sent_body", fallback: "Asked %1$s if you can watch along.", currentFriend.name)
                            }
                        }
                    }
                }

                if store.hasActiveWatchParty || store.isWatchingLocally {
                    actionPill(
                        title: L10n.string("friends_invite_party", fallback: "Invite"),
                        systemImage: "person.2.fill",
                        focusKey: "invite-party",
                        prominent: true
                    ) {
                        Task {
                            if let error = await store.inviteToActiveParty(friendID: friend.id) {
                                statusBanner = error.message
                            } else {
                                statusBanner = L10n.format("friends_invite_sent_body", fallback: "%1$s was invited to your Watch Party.", currentFriend.name)
                            }
                        }
                    }
                }

                actionPill(
                    title: isMuted
                        ? L10n.string("friends_unmute", fallback: "Unmute")
                        : L10n.string("friends_mute", fallback: "Mute"),
                    systemImage: isMuted ? "bell.slash" : "bell",
                    focusKey: "mute"
                ) {
                    store.toggleMute(friendID: friend.id)
                }

                actionPill(
                    title: L10n.string("friends_remove", fallback: "Remove"),
                    systemImage: "person.crop.circle.badge.minus",
                    focusKey: "remove"
                ) {
                    confirmingRemove = true
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var togetherSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(L10n.string("friends_together_section", fallback: "Together"))
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            // Shared watch time
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.string("friends_together_time", fallback: "Shared Watch Time"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)

                if let profile {
                    if profile.together.counted {
                        Text(FriendsText.watchTime(minutes: profile.together.minutes))
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                        if !profile.together.titles.isEmpty {
                            Text(profile.together.titles.map { "\($0.title) (\(FriendsText.watchTime(minutes: $0.minutes)))" }.joined(separator: " · "))
                                .font(.system(size: 17))
                                .foregroundStyle(.white.opacity(0.72))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text(L10n.string("friends_together_disabled", fallback: "Watch statistics are disabled on one side."))
                            .font(.system(size: 18))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                } else {
                    ProgressView().tint(.white)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(LiquidGlassSurface(cornerRadius: 22))

            // Shared watchlist
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.string("friends_shared_watchlist", fallback: "Shared Watchlist"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)

                if sharedItems.isEmpty {
                    Text(L10n.string("friends_shared_empty", fallback: "No titles on your shared watchlist yet."))
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.62))
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(sharedItems) { item in
                                mediaTile(item.media, focusKey: "shared-\(item.id)") {
                                    onOpenTitle?(item.media.metaID, item.media.contentType)
                                } trailingAction: {
                                    Task { await store.removeFromSharedList(friendID: friend.id, metaID: item.media.metaID) }
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(LiquidGlassSurface(cornerRadius: 22))

            // Suggestions for both
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.string("friends_for_both", fallback: "Suggestions for Both"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)

                if let profile {
                    if !profile.forBothReady {
                        HStack(spacing: 12) {
                            ProgressView().tint(.white)
                            Text(L10n.string("friends_for_both_loading", fallback: "Finding matches for both of you…"))
                                .font(.system(size: 18))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        .task(id: profile.forBothReady) {
                            try? await Task.sleep(nanoseconds: 2_500_000_000)
                            if !Task.isCancelled {
                                await store.loadProfile(friendID: friend.id)
                            }
                        }
                    } else if profile.forBoth.isEmpty {
                        Text(L10n.string("friends_for_both_empty", fallback: "No common suggestions available yet."))
                            .font(.system(size: 18))
                            .foregroundStyle(.white.opacity(0.62))
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 16) {
                                ForEach(profile.forBoth, id: \.metaID) { media in
                                    mediaTile(media, focusKey: "both-\(media.metaID)") {
                                        onOpenTitle?(media.metaID, media.contentType)
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                } else {
                    ProgressView().tint(.white)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(LiquidGlassSurface(cornerRadius: 22))
        }
    }

    @ViewBuilder
    private func mediaTile(
        _ media: FriendMedia,
        focusKey: String,
        onSelect: @escaping () -> Void,
        trailingAction: (() -> Void)? = nil
    ) -> some View {
        let isFocused = focusedControl == focusKey
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 8) {
                    if let raw = media.poster, let url = URL(string: raw) {
                        AsyncImage(url: url) { phase in
                            if case .success(let image) = phase {
                                image.resizable().scaledToFill()
                            } else {
                                Color.white.opacity(0.1)
                            }
                        }
                        .frame(width: 140, height: 210)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(0.1))
                            .frame(width: 140, height: 210)
                            .overlay(Image(systemName: "film").font(.system(size: 28)).foregroundStyle(.white.opacity(0.6)))
                    }

                    Text(media.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .frame(width: 140, alignment: .leading)
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(isFocused ? AppFocusOutline.color : Color.clear, lineWidth: isFocused ? 4 : 0)
                )
            }
            .buttonStyle(PosterCardButtonStyle())
            .focusEffectDisabledIfAvailable()
            .focused($focusedControl, equals: focusKey)

            if let trailingAction {
                Button(action: trailingAction) {
                    Label(L10n.string("action_remove", fallback: "Remove"), systemImage: "trash")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(focusedControl == "\(focusKey)-rm" ? .black : .white.opacity(0.75))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(focusedControl == "\(focusKey)-rm" ? Color.white : Color.white.opacity(0.1), in: Capsule())
                }
                .buttonStyle(PosterCardButtonStyle())
                .focusEffectDisabledIfAvailable()
                .focused($focusedControl, equals: "\(focusKey)-rm")
            }
        }
    }

    // MARK: - Right Column (Chat)

    private var chatColumn: some View {
        let nowMs = store.serverNowMs
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L10n.string("friends_chat_title", fallback: "Chat"))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Spacer()

                if hasMoreMessages {
                    actionPill(
                        title: isLoadingOlder
                            ? L10n.string("account_loading", fallback: "Loading…")
                            : L10n.string("friends_load_older", fallback: "Load Older"),
                        systemImage: "arrow.up.circle",
                        focusKey: "load-older"
                    ) {
                        guard !isLoadingOlder else { return }
                        isLoadingOlder = true
                        Task {
                            _ = await store.loadMessages(friendID: friend.id, loadOlder: true)
                            isLoadingOlder = false
                        }
                    }
                }

                if currentFriend.unread > 0 {
                    actionPill(
                        title: L10n.string("friends_mark_read", fallback: "Mark Read"),
                        systemImage: "checkmark.circle",
                        focusKey: "mark-read"
                    ) {
                        Task { await store.markRead(friendID: friend.id) }
                    }
                }
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty {
                            Text(L10n.string("friends_chat_empty", fallback: "No messages yet. Say hello!"))
                                .font(.system(size: 19))
                                .foregroundStyle(.white.opacity(0.55))
                                .padding(.vertical, 24)
                        } else {
                            ForEach(messages) { msg in
                                messageBubble(msg, nowMs: nowMs)
                                    .id(msg.id)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .onChange(of: messages.last?.id) { _, lastID in
                    guard let lastID else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 14) {
                TextField(L10n.string("friends_chat_placeholder", fallback: "Write a message…"), text: $draft)
                    .focused($focusedControl, equals: "chat-input")

                actionPill(
                    title: isSending
                        ? L10n.string("friends_sending", fallback: "Sending…")
                        : L10n.string("friends_send", fallback: "Send"),
                    systemImage: "paperplane.fill",
                    focusKey: "chat-send",
                    prominent: true
                ) {
                    sendDraft()
                }
                .disabled(isSending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(maxHeight: .infinity)
        .modifier(LiquidGlassSurface(cornerRadius: 28))
    }

    private func messageBubble(_ msg: FriendMessage, nowMs: Int64) -> some View {
        HStack {
            if msg.mine { Spacer(minLength: 48) }

            VStack(alignment: msg.mine ? .trailing : .leading, spacing: 6) {
                if msg.kind == FriendMessage.recommendKind, let media = msg.media {
                    Button {
                        onOpenTitle?(media.metaID, media.contentType)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.yellow)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.string("friends_recommendation_badge", fallback: "Recommendation"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.7))
                                Text(media.title)
                                    .font(.system(size: 19, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(12)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PosterCardButtonStyle())
                    .focusEffectDisabledIfAvailable()
                }

                if !msg.body.isEmpty {
                    Text(msg.body)
                        .font(.system(size: 20))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 6) {
                    Text(FriendsText.moment(msg.sentAt, nowMs: nowMs))
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.5))
                    if msg.mine {
                        if msg.failed {
                            Text(L10n.string("friends_message_failed", fallback: "Failed"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.red)
                        } else if msg.pending {
                            Text("…")
                                .font(.system(size: 14))
                                .foregroundStyle(.white.opacity(0.5))
                        } else {
                            Image(systemName: msg.read ? "checkmark.circle.fill" : "checkmark")
                                .font(.system(size: 13))
                                .foregroundStyle(msg.read ? AppFocusOutline.color : .white.opacity(0.5))
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(
                msg.mine ? AppFocusOutline.color.opacity(0.28) : Color.white.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )

            if !msg.mine { Spacer(minLength: 48) }
        }
    }

    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }
        draft = ""
        isSending = true
        Task {
            if let error = await store.sendMessage(to: friend.id, body: text) {
                statusBanner = error.message
            }
            isSending = false
        }
    }

    private func actionPill(
        title: String,
        systemImage: String,
        focusKey: String,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let isFocused = focusedControl == focusKey
        return Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(
                    isFocused ? Color.white : (prominent ? AppFocusOutline.color.opacity(0.32) : Color.white.opacity(0.14)),
                    in: Capsule()
                )
        }
        .buttonStyle(PosterCardButtonStyle())
        .focusEffectDisabledIfAvailable()
        .focused($focusedControl, equals: focusKey)
    }
}
