import SwiftUI

@MainActor
struct FriendNoticeOverlay: View {
    @ObservedObject var store = FriendsStore.shared
    @FocusState private var focusedAction: String?

    var body: some View {
        if let notice = store.currentNotice {
            VStack {
                HStack {
                    Spacer()
                    noticeCard(notice)
                }
                .padding(.top, 44)
                .padding(.trailing, 52)
                Spacer()
            }
            .transition(.move(edge: .top).combined(with: .opacity))
            .allowsHitTesting(notice.isActionable)
            .onChange(of: notice.id, initial: true) { _, _ in
                if notice.isActionable {
                    DispatchQueue.main.async {
                        focusedAction = "accept"
                    }
                } else {
                    focusedAction = nil
                }
            }
            .onExitCommand {
                if notice.isActionable {
                    if let invite = notice.invite {
                        Task { await store.declineInvite(invite) }
                    } else {
                        store.dismissCurrentNotice()
                    }
                }
            }
        }
    }

    private func noticeCard(_ notice: FriendNotice) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                FriendAvatarView(
                    name: notice.title,
                    avatarURL: notice.avatarURL,
                    avatarColor: notice.avatarColor,
                    size: 52
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(notice.title)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(notice.message)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                        .lineLimit(2)
                }
            }

            if let invite = notice.invite {
                HStack(spacing: 12) {
                    noticeButton(
                        title: invite.isAsk
                            ? L10n.string("friends_accept", fallback: "Accept")
                            : L10n.string("friends_join", fallback: "Join"),
                        focusKey: "accept",
                        prominent: true
                    ) {
                        Task { await store.acceptInvite(invite) }
                    }

                    noticeButton(
                        title: L10n.string("friends_decline", fallback: "Decline"),
                        focusKey: "decline",
                        prominent: false
                    ) {
                        Task { await store.declineInvite(invite) }
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: 560, alignment: .leading)
        .loginGlassPanel()
        .focusSection()
    }

    private func noticeButton(
        title: String,
        focusKey: String,
        prominent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isFocused = focusedAction == focusKey
        return Button(action: action) {
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(
                    isFocused ? Color.white : (prominent ? AppFocusOutline.color.opacity(0.35) : Color.white.opacity(0.14)),
                    in: Capsule()
                )
        }
        .buttonStyle(PosterCardButtonStyle())
        .focusEffectDisabledIfAvailable()
        .focused($focusedAction, equals: focusKey)
    }
}
