//
//  AppEnvironment.swift
//  Brief
//
//  Central dependency container wiring services, persistence, and view models.
//

import Foundation
import Observation
import SwiftData

@Observable
final class AppEnvironment {
    let networkMonitor: NetworkMonitor
    let apiClient: APIClient
    let hnService: HNService
    let modelContainer: ModelContainer
    let offlineStorageService: OfflineStorageService

    var storageWarningMessage: String?

    let feedViewModel: FeedTabViewModel
    let savedViewModel: SavedTabViewModel

    private var recoveryTask: Task<Void, Never>?
    private var connectivityTask: Task<Void, Never>?

    init(
        networkMonitor: NetworkMonitor = NetworkMonitor(),
        apiClient: APIClient = APIClient(),
        hnService: HNService? = nil,
        inMemoryPersistence: Bool = false,
        startBackgroundSync: Bool = true
    ) {
        let resolvedHNService = hnService ?? HNService(apiClient: apiClient)
        let containerResult = BriefModelContainerFactory.makeContainer(inMemory: inMemoryPersistence)
        let worker = OfflinePersistenceWorker(modelContainer: containerResult.container)
        let fileStore = OfflineFileStore(
            baseDirectoryURL: inMemoryPersistence
                ? URL.temporaryDirectory.appendingPathComponent("BriefPreviewAssets", isDirectory: true)
                : nil
        )
        let storageService = OfflineStorageService(
            apiClient: apiClient,
            hnService: resolvedHNService,
            networkMonitor: networkMonitor,
            fileStore: fileStore,
            worker: worker
        )

        self.networkMonitor = networkMonitor
        self.apiClient = apiClient
        self.hnService = resolvedHNService
        self.modelContainer = containerResult.container
        self.storageWarningMessage = containerResult.warningMessage
        self.offlineStorageService = storageService
        self.feedViewModel = FeedTabViewModel(
            hnService: resolvedHNService,
            offlineStorage: storageService,
            networkMonitor: networkMonitor
        )
        self.savedViewModel = SavedTabViewModel(offlineStorage: storageService)

        if startBackgroundSync {
            self.recoveryTask = Task<Void, Never> { [weak storageService] in
                await storageService?.recoverInterruptedDownloads()
            }

            self.connectivityTask = Task<Void, Never> { [weak networkMonitor, weak storageService] in
                guard let networkMonitor else { return }
                for await status in networkMonitor.statusUpdates() {
                    guard !Task.isCancelled else { break }
                    if status == .online {
                        await storageService?.processQueuedDownloads()
                    }
                }
            }
        }
    }

    isolated deinit {
        recoveryTask?.cancel()
        connectivityTask?.cancel()
    }

    func makeReaderViewModel(article: Article) -> ArticleReaderViewModel {
        ArticleReaderViewModel(
            article: article,
            apiClient: apiClient,
            hnService: hnService,
            offlineStorage: offlineStorageService,
            networkMonitor: networkMonitor
        )
    }
}
