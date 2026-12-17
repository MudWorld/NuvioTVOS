import SwiftUI

@MainActor
struct FriendsSettingsView: View {
    @ObservedObject private var store = FriendsStore.shared
    let onDismiss: () -> Void

    @State private var isSavingServer = false
    @FocusState private var focusedID: String?

    private var currentVisibility: FriendsVisibility {
        FriendsVisibility(rawValue: store.me?.visibility ?? FriendsVisibility.all.rawValue) ?? .all
    }

    private var currentShareLibrary: Bool {
        store.me?.shareLibrary ?? true
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text(L10n.string("friends_settings_title", fallback: "Friends Settings"))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Button(action: onDismiss) {
                        Text(L10n.string("action_close", fallback: "Close"))
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(focusedID == "close" ? .black : .white)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(focusedID == "close" ? Color.white : Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(PosterCardButtonStyle())
                    .focusEffectDisabledIfAvailable()
                    .focused($focusedID, equals: "close")
                }

                deviceEnabledSection
                visibilitySection
                librarySection
                if store.preferences.enabledOnTv {
                    notificationsSection
                }
            }
            .padding(44)
        }
        .frame(maxWidth: 960)
        .loginGlassPanel()
        .onAppear {
            focusedID = "tv-enabled"
            Task { await store.refreshServerProfileForSettings() }
        }
        .onExitCommand(perform: onDismiss)
    }

    private var deviceEnabledSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            toggleRow(
                title: L10n.string("friends_tv_enabled_title", fallback: "Friends list on this TV"),
                subtitle: L10n.string(
                    "friends_tv_enabled_subtitle",
                    fallback: "When off, the Friends tab, Home rows, and notifications are hidden on this TV. Friends can still see what you are watching depending on your visibility setting."
                ),
                isOn: store.preferences.enabledOnTv,
                focusKey: "tv-enabled"
            ) {
                store.preferences.enabledOnTv.toggle()
            }
        }
        .padding(24)
        .modifier(LiquidGlassSurface(cornerRadius: 24))
    }

    private var visibilitySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("friends_visibility_header", fallback: "Visibility"))
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
            Text(L10n.string("friends_visibility_subtitle", fallback: "Choose what your friends see on their list."))
                .font(.system(size: 18))
                .foregroundStyle(.white.opacity(0.65))

            HStack(spacing: 14) {
                visibilityButton(.all, title: L10n.string("friends_visibility_all", fallback: "All (Online & Watching)"), focusKey: "vis-all")
                visibilityButton(.online, title: L10n.string("friends_visibility_online", fallback: "Online Only"), focusKey: "vis-online")
                visibilityButton(.hidden, title: L10n.string("friends_visibility_hidden", fallback: "Hidden (Offline)"), focusKey: "vis-hidden")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(LiquidGlassSurface(cornerRadius: 24))
    }

    private func visibilityButton(_ option: FriendsVisibility, title: String, focusKey: String) -> some View {
        let selected = currentVisibility == option
        let isFocused = focusedID == focusKey
        return Button {
            guard !isSavingServer else { return }
            isSavingServer = true
            Task {
                _ = await store.updateServerSettings(visibility: option)
                isSavingServer = false
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                Text(title)
                    .lineLimit(1)
            }
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(isFocused ? .black : .white)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(
                isFocused ? Color.white : (selected ? AppFocusOutline.color.opacity(0.32) : Color.white.opacity(0.10)),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(PosterCardButtonStyle())
        .focusEffectDisabledIfAvailable()
        .focused($focusedID, equals: focusKey)
    }

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            toggleRow(
                title: L10n.string("friends_share_library_title", fallback: "Share Watchlist with Friends"),
                subtitle: L10n.string("friends_share_library_subtitle", fallback: "Shows titles from your main profile watchlist on your friends' Home screen."),
                isOn: currentShareLibrary,
                focusKey: "share-library"
            ) {
                guard !isSavingServer else { return }
                isSavingServer = true
                Task {
                    _ = await store.updateServerSettings(shareLibrary: !currentShareLibrary)
                    isSavingServer = false
                }
            }
        }
        .padding(24)
        .modifier(LiquidGlassSurface(cornerRadius: 24))
    }

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("friends_notifications_header", fallback: "Notifications on this Apple TV"))
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)

            toggleRow(
                title: L10n.string("friends_notify_messages", fallback: "Messages"),
                subtitle: L10n.string("friends_notify_messages_sub", fallback: "Show banners for new chat messages"),
                isOn: store.preferences.notifyMessages,
                focusKey: "notif-msg"
            ) {
                store.preferences.notifyMessages.toggle()
            }

            toggleRow(
                title: L10n.string("friends_notify_online", fallback: "Friend Comes Online"),
                subtitle: L10n.string("friends_notify_online_sub", fallback: "Notify when a friend opens WatchParty"),
                isOn: store.preferences.notifyOnline,
                focusKey: "notif-online"
            ) {
                store.preferences.notifyOnline.toggle()
            }

            toggleRow(
                title: L10n.string("friends_notify_watching", fallback: "Friend Starts Watching"),
                subtitle: L10n.string("friends_notify_watching_sub", fallback: "Notify when a friend starts a movie or series"),
                isOn: store.preferences.notifyWatching,
                focusKey: "notif-watching"
            ) {
                store.preferences.notifyWatching.toggle()
            }

            toggleRow(
                title: L10n.string("friends_notify_invites", fallback: "Invitations & Watch-Along Requests"),
                subtitle: L10n.string("friends_notify_invites_sub", fallback: "Show Watch Party invites and friend requests"),
                isOn: store.preferences.notifyInvites,
                focusKey: "notif-invites"
            ) {
                store.preferences.notifyInvites.toggle()
            }

            toggleRow(
                title: L10n.string("friends_notify_recommendations", fallback: "Recommendations"),
                subtitle: L10n.string("friends_notify_recommendations_sub", fallback: "Notify when a friend recommends a title"),
                isOn: store.preferences.notifyRecommendations,
                focusKey: "notif-rec"
            ) {
                store.preferences.notifyRecommendations.toggle()
            }

            toggleRow(
                title: L10n.string("friends_quiet_watching", fallback: "Quiet While Watching"),
                subtitle: L10n.string("friends_quiet_watching_sub", fallback: "Only show invitations and watch-along requests during playback"),
                isOn: store.preferences.quietWhileWatching,
                focusKey: "notif-quiet"
            ) {
                store.preferences.quietWhileWatching.toggle()
            }
        }
        .padding(24)
        .modifier(LiquidGlassSurface(cornerRadius: 24))
    }

    private func toggleRow(
        title: String,
        subtitle: String,
        isOn: Bool,
        focusKey: String,
        action: @escaping () -> Void
    ) -> some View {
        let isFocused = focusedID == focusKey
        return Button(action: action) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(isFocused ? .black : .white)
                    Text(subtitle)
                        .font(.system(size: 17))
                        .foregroundStyle(isFocused ? Color.black.opacity(0.65) : .white.opacity(0.65))
                }
                Spacer()
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isOn ? AppFocusOutline.color : Color.white.opacity(0.24))
                    .frame(width: 54, height: 30)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle()
                            .fill(isOn && AppFocusOutline.color == .white ? Color.black : Color.white)
                            .frame(width: 22, height: 22)
                            .padding(4)
                    }
            }
            .padding(18)
            .background(
                isFocused ? Color.white : Color.white.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
        .buttonStyle(PosterCardButtonStyle())
        .focusEffectDisabledIfAvailable()
        .focused($focusedID, equals: focusKey)
    }
}
