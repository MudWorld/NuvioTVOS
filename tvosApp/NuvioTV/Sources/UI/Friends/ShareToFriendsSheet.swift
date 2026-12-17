import SwiftUI

@MainActor
struct ShareToFriendsSheet: View {
    enum Mode: Hashable {
        case recommend
        case sharedWatchlist
    }

    let meta: NuvioMeta
    let onDismiss: () -> Void

    @ObservedObject private var store = FriendsStore.shared
    @State private var mode: Mode = .recommend
    @State private var selectedIDs: Set<String> = []
    @State private var note = ""
    @State private var isSending = false
    @State private var errorMessage: String?
    @FocusState private var focusedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.string("friends_share_button", fallback: "Send to Friends"))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(meta.name)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                Spacer()
                pillButton(
                    title: L10n.string("action_close", fallback: "Close"),
                    focusKey: "close",
                    selected: false
                ) {
                    onDismiss()
                }
            }

            if store.friends.isEmpty {
                Text(L10n.string("friends_empty_title", fallback: "No friends yet"))
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            } else {
                HStack(spacing: 14) {
                    pillButton(
                        title: L10n.string("friends_share_recommend", fallback: "Recommend"),
                        focusKey: "mode-recommend",
                        selected: mode == .recommend
                    ) {
                        mode = .recommend
                    }
                    pillButton(
                        title: L10n.string("friends_share_watchlist", fallback: "Shared Watchlist"),
                        focusKey: "mode-shared",
                        selected: mode == .sharedWatchlist
                    ) {
                        mode = .sharedWatchlist
                    }
                }

                if mode == .recommend {
                    TextField(
                        L10n.string("friends_share_note_placeholder", fallback: "Optional note…"),
                        text: $note
                    )
                    .focused($focusedID, equals: "note")
                }

                ScrollView(.vertical) {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
                        spacing: 14
                    ) {
                        ForEach(store.friends) { friend in
                            friendToggleCard(friend)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 320)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.red)
                }

                Button {
                    submit()
                } label: {
                    Text(isSending
                        ? L10n.string("friends_sending", fallback: "Sending…")
                        : L10n.format("friends_share_send_count", fallback: "Send (%1$d)", selectedIDs.count))
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(focusedID == "submit" ? .black : .white)
                        .padding(.horizontal, 30)
                        .padding(.vertical, 14)
                        .background(
                            focusedID == "submit" ? Color.white : AppFocusOutline.color.opacity(0.35),
                            in: Capsule()
                        )
                }
                .buttonStyle(PosterCardButtonStyle())
                .focusEffectDisabledIfAvailable()
                .focused($focusedID, equals: "submit")
                .disabled(selectedIDs.isEmpty || isSending)
            }
        }
        .padding(44)
        .frame(maxWidth: 880, alignment: .leading)
        .loginGlassPanel()
        .onAppear {
            if let first = store.friends.first {
                focusedID = "friend-\(first.id)"
            } else {
                focusedID = "close"
            }
        }
        .onExitCommand(perform: onDismiss)
    }

    private func friendToggleCard(_ friend: Friend) -> some View {
        let key = "friend-\(friend.id)"
        let isFocused = focusedID == key
        let isSelected = selectedIDs.contains(friend.id)
        return Button {
            if isSelected {
                selectedIDs.remove(friend.id)
            } else {
                selectedIDs.insert(friend.id)
            }
        } label: {
            HStack(spacing: 14) {
                FriendAvatarView(
                    name: friend.name,
                    avatarURL: friend.person.avatarURL,
                    avatarColor: friend.person.avatarColor,
                    size: 48
                )
                Text(friend.name)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isFocused ? .black : .white)
                    .lineLimit(1)
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(isFocused ? .black : (isSelected ? AppFocusOutline.color : .white.opacity(0.45)))
            }
            .padding(16)
            .background(
                isFocused ? Color.white : (isSelected ? AppFocusOutline.color.opacity(0.24) : Color.white.opacity(0.1)),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
        .buttonStyle(PosterCardButtonStyle())
        .focusEffectDisabledIfAvailable()
        .focused($focusedID, equals: key)
    }

    private func pillButton(title: String, focusKey: String, selected: Bool, action: @escaping () -> Void) -> some View {
        let isFocused = focusedID == focusKey
        return Button(action: action) {
            Text(title)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(
                    isFocused ? Color.white : (selected ? AppFocusOutline.color.opacity(0.32) : Color.white.opacity(0.12)),
                    in: Capsule()
                )
        }
        .buttonStyle(PosterCardButtonStyle())
        .focusEffectDisabledIfAvailable()
        .focused($focusedID, equals: focusKey)
    }

    private func submit() {
        let ids = Array(selectedIDs)
        guard !ids.isEmpty, !isSending else { return }
        isSending = true
        errorMessage = nil
        Task {
            let error: FriendsError?
            switch mode {
            case .recommend:
                error = await store.recommend(to: ids, meta: meta, note: note)
            case .sharedWatchlist:
                error = await store.addToSharedList(userIDs: ids, meta: meta)
            }
            isSending = false
            if let error {
                errorMessage = error.message
            } else {
                onDismiss()
            }
        }
    }
}
