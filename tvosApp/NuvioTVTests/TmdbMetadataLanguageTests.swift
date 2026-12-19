import Foundation
import XCTest
@testable import NuvioTV

@MainActor
final class TmdbMetadataLanguageTests: XCTestCase {
    private func withDefaults(_ operation: (UserDefaults) -> Void) {
        let suite = "tmdb-language-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        operation(store)
    }

    func testFreshSettingsFollowAppInsteadOfDeviceLanguage() {
        withDefaults { store in
            store.set("en", forKey: SettingsKey.language)
            XCTAssertTrue(TmdbMetadataLanguage.followsApp(in: store))
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store, systemLanguage: "es"), "en")
            store.set("es", forKey: SettingsKey.language)
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store, systemLanguage: "en"), "es")
        }
    }

    func testLegacySavedEnglishRemainsManual() {
        withDefaults { store in
            store.set("en", forKey: SettingsKey.tmdbLanguage)
            store.set("es", forKey: SettingsKey.language)
            XCTAssertFalse(TmdbMetadataLanguage.followsApp(in: store))
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store), "en")
            XCTAssertNil(store.object(forKey: SettingsKey.tmdbFollowAppLanguage))
        }
    }

    func testManualOverrideStaysSelectedUntilAutomaticIsChosenAgain() {
        withDefaults { store in
            store.set("es", forKey: SettingsKey.language)
            TmdbMetadataLanguage.selectManual("fr-FR", in: store)
            store.set("de", forKey: SettingsKey.language)
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store), "fr-FR")
            TmdbMetadataLanguage.selectAutomatic(in: store)
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store), "de")
            store.set("es", forKey: SettingsKey.language)
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store), "es")
            XCTAssertEqual(store.string(forKey: SettingsKey.tmdbLanguage), "fr-FR")
        }
    }

    func testExplicitSystemUsesSupportedDeviceLocaleAndFallback() {
        withDefaults { store in
            store.set("", forKey: SettingsKey.language)
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store, systemLanguage: "fr-CA"), "fr")
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store, systemLanguage: "zh-TW"), "zh-TW")
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store, systemLanguage: "zz-ZZ"), "en")
        }
    }

    func testLanguageAliasesAndLatinAmericanSpanish() {
        withDefaults { store in
            store.set("es-419", forKey: SettingsKey.language)
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store), "es-MX")
            store.set("in", forKey: SettingsKey.language)
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store), "id")
            TmdbMetadataLanguage.selectManual(" pt_br ", in: store)
            XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: store), "pt-BR")
        }
    }

    func testIndependentStoresDoNotShareTheMode() {
        withDefaults { first in
            withDefaults { second in
                first.set("es", forKey: SettingsKey.language)
                second.set("es", forKey: SettingsKey.language)
                TmdbMetadataLanguage.selectManual("en", in: first)
                XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: first), "en")
                XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: second), "es")
                XCTAssertTrue(SettingsKey.deviceLocal.contains(SettingsKey.tmdbFollowAppLanguage))
                XCTAssertTrue(SettingsKey.all.contains(SettingsKey.tmdbFollowAppLanguage))
            }
        }
    }

    func testAutomaticLanguageIsCapturedForAnInFlightOperation() async {
        let suite = "tmdb-auto-context-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        store.set("en", forKey: SettingsKey.language)
        await TmdbDetailsService.withRequestContext(defaults: store) {
            store.set("es", forKey: SettingsKey.language)
            await Task.yield()
            XCTAssertEqual(TmdbDetailsService.preferredLanguage, "en")
        }
        await TmdbDetailsService.withRequestContext(defaults: store) {
            XCTAssertEqual(TmdbDetailsService.preferredLanguage, "es")
        }
    }

    func testLanguageChangeInvalidatesFullMetadataAndRejectsOldResponse() {
        withLiveSettings { store in
            let repository = CinemetaCatalogRepository()
            let oldContext = CinemetaCatalogRepository.metadataCacheContext
            let oldSignature = repository.homeCatalogInputSignature
            let english = NuvioMeta(id: "tt1234567", name: "English", type: "movie")
            repository.cacheMetadata(english, context: oldContext)
            XCTAssertTrue(repository.isCachedFullMetadata(id: english.id))

            store.set("es", forKey: SettingsKey.language)
            XCTAssertNil(repository.cachedMetadata(for: english.id))
            XCTAssertFalse(repository.isCachedFullMetadata(id: english.id))
            XCTAssertNotEqual(repository.homeCatalogInputSignature, oldSignature)
            repository.cacheMetadata(english, context: oldContext)
            XCTAssertNil(repository.cachedMetadata(for: english.id))

            let spanish = NuvioMeta(id: english.id, name: "Español", type: "movie")
            repository.cacheMetadata(spanish)
            repository.cacheMetadata(english, context: oldContext)
            XCTAssertEqual(repository.cachedMetadata(for: english.id)?.name, "Español")
        }
    }

    func testChangingAppLanguageWithManualOverrideKeepsMetadataCache() {
        withLiveSettings { store in
            TmdbMetadataLanguage.selectManual("en", in: store)
            let repository = CinemetaCatalogRepository()
            let meta = NuvioMeta(id: "tt1234567", name: "English", type: "movie")
            repository.cacheMetadata(meta)
            let context = CinemetaCatalogRepository.metadataCacheContext
            store.set("es", forKey: SettingsKey.language)
            XCTAssertEqual(CinemetaCatalogRepository.metadataCacheContext, context)
            XCTAssertEqual(repository.cachedMetadata(for: meta.id)?.name, "English")
        }
    }

    func testOldRequestSnapshotCannotWriteIntoNewLanguageContext() async {
        let suite = "tmdb-old-language-\(UUID().uuidString)"
        let snapshotStore = UserDefaults(suiteName: suite)!
        defer { snapshotStore.removePersistentDomain(forName: suite) }
        snapshotStore.set("en", forKey: SettingsKey.language)
        await TmdbDetailsService.withRequestContext(defaults: snapshotStore) {
            withLiveSettings { store in
                store.set("es", forKey: SettingsKey.language)
                let repository = CinemetaCatalogRepository()
                repository.cacheMetadata(
                    NuvioMeta(id: "tt1234567", name: "Old English response", type: "movie"),
                    context: CinemetaCatalogRepository.metadataCacheContext
                )
                XCTAssertNil(repository.cachedMetadata(for: "tt1234567"))
            }
        }
    }

    func testStartupAppliesDeviceLanguageWithoutProfileSwitchAndKeepsSyncedTmdbLanguage() throws {
        let standard = UserDefaults.standard
        let savedStandardKeys = [
            SettingsKey.language,
            SettingsKey.sourceLanguageMode,
            "AppleLanguages",
            "AppleLocale",
            "nuvio.lastActiveProfileId"
        ]
        let previousStandard = savedStandardKeys.map { ($0, standard.object(forKey: $0)) }
        let previousProfileID = ProfileSettings.activeProfileID
        let previousProfileIsPrimary = ProfileSettings.isPrimaryProfileStore(ProfileSettings.current)
        let previousContinueWatchingID = ContinueWatchingStore.activeProfileId
        let previousLibraryID = LibraryStore.activeProfileId
        let previousWatchedID = WatchedStore.activeProfileId
        let previousCollectionsID = CollectionsStore.activeProfileId

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tmdb-startup-lang-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        var createdProfileIDs: [String] = []

        defer {
            ProfileSettings.eraseAll(profileIds: createdProfileIDs)
            for (key, value) in previousStandard {
                if let value { standard.set(value, forKey: key) }
                else { standard.removeObject(forKey: key) }
            }
            if let previousProfileID {
                ProfileSettings.setActiveProfile(previousProfileID, isPrimary: previousProfileIsPrimary)
            } else {
                ProfileSettings.clearActiveProfile()
            }
            ContinueWatchingStore.setActiveProfile(previousContinueWatchingID)
            LibraryStore.setActiveProfile(previousLibraryID)
            WatchedStore.setActiveProfile(previousWatchedID)
            CollectionsStore.setActiveProfile(previousCollectionsID)
            AppLocaleManager.shared.reloadFromProfileStore()
            CinemetaCatalogRepository.clearMetadataCache()
            try? FileManager.default.removeItem(at: tempDir)
        }

        // Case 1: German device-local language, profile has synced tmdbLanguage="en"
        // and no tmdbFollowAppLanguage -> cold start via ProfileViewModel.init() (no profile switch)
        // must resolve "de" locally while keeping synced tmdbLanguage="en" intact.
        let germanProfileID = "startup-de-\(UUID().uuidString)"
        createdProfileIDs.append(germanProfileID)
        let germanDir = tempDir.appendingPathComponent("de", isDirectory: true)
        try FileManager.default.createDirectory(at: germanDir, withIntermediateDirectories: true)
        let germanManager = try ProfileManager(baseDir: germanDir.path)
        try germanManager.replaceProfiles([
            Profile(id: germanProfileID, name: "German Launch", isPinProtected: false, isAdmin: true, avatarId: "")
        ])
        ProfileSettings.seedNewProfile(germanProfileID)
        let germanStore = ProfileSettings.store(for: germanProfileID)
        germanStore.set("en", forKey: SettingsKey.tmdbLanguage)
        germanStore.removeObject(forKey: SettingsKey.tmdbFollowAppLanguage)
        germanStore.removeObject(forKey: SettingsKey.language)

        standard.set("de", forKey: SettingsKey.language)
        standard.removeObject(forKey: SettingsKey.sourceLanguageMode)

        let germanVM = ProfileViewModel(profileManager: germanManager)
        XCTAssertEqual(germanVM.activeProfile?.id, germanProfileID)
        XCTAssertEqual(AppLocaleManager.shared.language, .german)
        XCTAssertTrue(TmdbMetadataLanguage.followsApp(in: ProfileSettings.current))
        XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: ProfileSettings.current), "de")
        XCTAssertEqual(TmdbDetailsService.preferredLanguage, "de")
        XCTAssertEqual(
            ProfileSettings.current.string(forKey: SettingsKey.tmdbLanguage),
            "en",
            "Device-local startup sync must not overwrite synced tmdbLanguage for other devices"
        )

        // Case 2: English device-local language, profile has synced tmdbLanguage="de"
        // and no tmdbFollowAppLanguage -> cold start via ProfileViewModel.init() (no profile switch)
        // must resolve "en" locally while keeping synced tmdbLanguage="de" intact.
        let englishProfileID = "startup-en-\(UUID().uuidString)"
        createdProfileIDs.append(englishProfileID)
        let englishDir = tempDir.appendingPathComponent("en", isDirectory: true)
        try FileManager.default.createDirectory(at: englishDir, withIntermediateDirectories: true)
        let englishManager = try ProfileManager(baseDir: englishDir.path)
        try englishManager.replaceProfiles([
            Profile(id: englishProfileID, name: "English Launch", isPinProtected: false, isAdmin: true, avatarId: "")
        ])
        ProfileSettings.seedNewProfile(englishProfileID)
        let englishStore = ProfileSettings.store(for: englishProfileID)
        englishStore.set("de", forKey: SettingsKey.tmdbLanguage)
        englishStore.removeObject(forKey: SettingsKey.tmdbFollowAppLanguage)
        englishStore.removeObject(forKey: SettingsKey.language)

        standard.set("en", forKey: SettingsKey.language)
        standard.removeObject(forKey: SettingsKey.sourceLanguageMode)

        let englishVM = ProfileViewModel(profileManager: englishManager)
        XCTAssertEqual(englishVM.activeProfile?.id, englishProfileID)
        XCTAssertEqual(AppLocaleManager.shared.language, .english)
        XCTAssertTrue(TmdbMetadataLanguage.followsApp(in: ProfileSettings.current))
        XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: ProfileSettings.current), "en")
        XCTAssertEqual(TmdbDetailsService.preferredLanguage, "en")
        XCTAssertEqual(
            ProfileSettings.current.string(forKey: SettingsKey.tmdbLanguage),
            "de",
            "Device-local startup sync must not overwrite synced tmdbLanguage for other devices"
        )

        // Case 3: English app language in profile store + fixed manual "de" (legacy WatchParty default),
        // without UserDefaults.standard language key -> cold start without profile switch resolves "en".
        let legacyEnProfileID = "startup-legacy-en-\(UUID().uuidString)"
        createdProfileIDs.append(legacyEnProfileID)
        let legacyEnDir = tempDir.appendingPathComponent("legacy-en", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyEnDir, withIntermediateDirectories: true)
        let legacyEnManager = try ProfileManager(baseDir: legacyEnDir.path)
        try legacyEnManager.replaceProfiles([
            Profile(id: legacyEnProfileID, name: "Legacy EN", isPinProtected: false, isAdmin: true, avatarId: "")
        ])
        ProfileSettings.seedNewProfile(legacyEnProfileID)
        let legacyEnStore = ProfileSettings.store(for: legacyEnProfileID)
        legacyEnStore.set("en", forKey: SettingsKey.language)
        TmdbMetadataLanguage.selectManual("de", in: legacyEnStore)

        standard.removeObject(forKey: SettingsKey.language)
        standard.removeObject(forKey: SettingsKey.sourceLanguageMode)

        let legacyEnVM = ProfileViewModel(profileManager: legacyEnManager)
        XCTAssertEqual(legacyEnVM.activeProfile?.id, legacyEnProfileID)
        XCTAssertEqual(AppLocaleManager.shared.language, .english)
        XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: ProfileSettings.current), "en")
        XCTAssertEqual(TmdbDetailsService.preferredLanguage, "en")
        XCTAssertEqual(ProfileSettings.current.string(forKey: SettingsKey.tmdbLanguage), "de")

        // Case 4: System app language on a German Apple TV OS with synced tmdbLanguage="en"
        // and missing tmdbFollowAppLanguage -> follows German locally without touching tmdbLanguage.
        let systemDeProfileID = "startup-system-de-\(UUID().uuidString)"
        createdProfileIDs.append(systemDeProfileID)
        ProfileSettings.seedNewProfile(systemDeProfileID)
        ProfileSettings.setActiveProfile(systemDeProfileID, isPrimary: true)
        let systemDeStore = ProfileSettings.current
        systemDeStore.set("en", forKey: SettingsKey.tmdbLanguage)
        systemDeStore.removeObject(forKey: SettingsKey.tmdbFollowAppLanguage)
        systemDeStore.removeObject(forKey: SettingsKey.language)

        standard.removeObject(forKey: SettingsKey.language)
        standard.removeObject(forKey: SettingsKey.sourceLanguageMode)

        AppLocaleManager.shared.reloadFromProfileStore(systemLanguage: "de-DE")
        XCTAssertTrue(TmdbMetadataLanguage.followsApp(in: systemDeStore))
        XCTAssertEqual(TmdbMetadataLanguage.resolvedLanguage(in: systemDeStore, systemLanguage: "de-DE"), "de")
        XCTAssertEqual(systemDeStore.string(forKey: SettingsKey.tmdbLanguage), "en")

        // Device-local keys stay on this Apple TV and never overwrite synced devices.
        XCTAssertTrue(SettingsKey.deviceLocal.contains(SettingsKey.language))
        XCTAssertTrue(SettingsKey.deviceLocal.contains(SettingsKey.tmdbFollowAppLanguage))
    }

    private func withLiveSettings(_ operation: (UserDefaults) -> Void) {
        let store = ProfileSettings.current
        let keys = [SettingsKey.language, SettingsKey.tmdbLanguage, SettingsKey.tmdbFollowAppLanguage]
        let previous = keys.map { ($0, store.object(forKey: $0)) }
        defer {
            for (key, value) in previous {
                if let value { store.set(value, forKey: key) }
                else { store.removeObject(forKey: key) }
            }
            CinemetaCatalogRepository.clearMetadataCache()
        }
        CinemetaCatalogRepository.clearMetadataCache()
        store.set("en", forKey: SettingsKey.language)
        TmdbMetadataLanguage.selectAutomatic(in: store)
        operation(store)
    }
}
