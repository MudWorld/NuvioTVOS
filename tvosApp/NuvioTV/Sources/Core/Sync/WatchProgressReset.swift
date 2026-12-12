import Foundation

/// WatchParty: one place that clears playback progress.
///
/// Used by the Continue Watching card menu ("Remove"), the details page
/// ("Reset progress") and the episode context menu. Watched marks are left
/// alone on purpose — this only forgets resume points.
@MainActor
enum WatchProgressReset {
    /// The app's sync manager, registered by `ContentView` on appear, so
    /// screens without direct access can still retire rows on the account.
    static weak var syncManager: NuvioSyncManager?

    /// Drops a card from Continue Watching for good.
    ///
    /// Local progress is deleted outright and retired on the account, since a
    /// pull would otherwise restore what the user just removed. Trakt/Simkl rows
    /// are owned by the provider and are rebuilt on every refresh, so the
    /// removal is also recorded on this device — that record is what makes the
    /// card stay gone until the title is watched again.
    static func removeFromContinueWatching(_ item: ContinueWatchingItem) {
        print("[ContinueWatching][Home] removeFromContinueWatching called: metaId=\(item.meta.id), S\(item.season.map(String.init) ?? "nil")E\(item.episode.map(String.init) ?? "nil")")
        var keysToDelete = Set<String>()
        keysToDelete.insert(item.meta.id)
        let itemProgressKey = WatchProgressLedger.progressKey(
            contentId: item.meta.id,
            season: item.episodeNumbers?.season,
            episode: item.episodeNumbers?.episode
        )
        keysToDelete.insert(itemProgressKey)

        let ledgerKeys = WatchProgressLedger.records()
            .filter { $0.contentId == item.meta.id }
            .map(\.progressKey)
        for key in ledgerKeys {
            keysToDelete.insert(key)
        }

        ContinueWatchingDismissStore.dismiss(item)
        ContinueWatchingDismissStore.dismiss(contentId: item.meta.id)

        _ = WatchProgressLedger.removeContent(id: item.meta.id)
        ContinueWatchingStore.remove(metaId: item.meta.id)
        TraktProgressService.forgetLocalPlayback(meta: item.meta)
        // Simkl owns its paused rows, so the local dismiss only hides the card
        // on this device. Retire the row on the account as well; it no-ops
        // unless Simkl is the selected progress source.
        Task { await SimklProgressService.removePlayback(for: item) }
        Task { @MainActor in await MdbListProgressService.removePlayback(for: item) }
        Task { @MainActor in await WeTrakrProgressService.removePlayback(for: item) }

        deleteRemote(keys: Array(keysToDelete))
    }

    /// "Reset progress" on the details page: forgets every resume point of the
    /// title (movie or whole series).
    static func resetTitle(meta: NuvioMeta) {
        if let item = ContinueWatchingStore.item(for: meta) ?? ContinueWatchingStore.item(for: meta.id) {
            removeFromContinueWatching(item)
            if item.meta.id == meta.id { return }
        }
        var keysToDelete = Set<String>([meta.id])
        for record in WatchProgressLedger.records() where record.contentId == meta.id {
            keysToDelete.insert(record.progressKey)
        }
        _ = WatchProgressLedger.removeContent(id: meta.id)
        ContinueWatchingStore.remove(metaId: meta.id)
        TraktProgressService.forgetLocalPlayback(meta: meta)
        deleteRemote(keys: Array(keysToDelete))
    }

    /// Episode context menu: forgets the resume point of one episode only.
    static func resetEpisode(meta: NuvioMeta, season: Int, episode: Int) {
        let key = WatchProgressLedger.progressKey(contentId: meta.id, season: season, episode: episode)
        if let item = ContinueWatchingStore.item(for: meta) ?? ContinueWatchingStore.item(for: meta.id),
           let numbers = item.episodeNumbers,
           numbers.season == season, numbers.episode == episode,
           !item.isUpNextEntry {
            ContinueWatchingDismissStore.dismiss(item)
            ContinueWatchingStore.remove(metaId: item.meta.id, retainingLedger: true)
            Task { await SimklProgressService.removePlayback(for: item) }
            Task { @MainActor in await MdbListProgressService.removePlayback(for: item) }
            Task { @MainActor in await WeTrakrProgressService.removePlayback(for: item) }
        }
        _ = WatchProgressLedger.remove(keys: [key])
        TraktProgressService.forgetLocalPlayback(meta: meta, season: season, episode: episode, notify: true)
        deleteRemote(keys: [key])
    }

    private static func deleteRemote(keys: [String]) {
        guard !keys.isEmpty, let manager = syncManager else { return }
        Task { await manager.deleteRemoteWatchProgress(keys: keys) }
    }
}
