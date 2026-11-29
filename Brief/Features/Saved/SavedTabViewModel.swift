//
//  SavedTabViewModel.swift
//  Brief
//
//  Observable view model powering the offline Saved library, full-text search,
//  status filtering, local thumbnail decoding, retries, and disk cleanup.
//

import Foundation
import Observation
import UIKit

@Observable
final class SavedTabViewModel {
    private let offlineStorage: OfflineStorageServiceProtocol

    var allSnapshots: [SavedArticleSnapshot] = []
    var searchText: String = ""
    var selectedFilter: SavedFilter = .all
    var totalDiskBytes: Int64 = 0
    var loadedThumbnails: [String: UIImage] = [:]
    var hasLoadedOnce: Bool = false

    private let thumbnailCache = NSCache<NSString, UIImage>()
    private var inFlightThumbnails: Set<String> = []
    private var observationTask: Task<Void, Never>?

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter
    }()

    init(offlineStorage: OfflineStorageServiceProtocol) {
        self.offlineStorage = offlineStorage
        self.thumbnailCache.countLimit = 80
        startObservingSavedSnapshots()
    }

    isolated deinit {
        observationTask?.cancel()
    }

    var filteredSnapshots: [SavedArticleSnapshot] {
        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return allSnapshots.filter { snapshot in
            let matchesFilter: Bool
            switch selectedFilter {
            case .all:
                matchesFilter = true
            case .readyOffline:
                matchesFilter = snapshot.article.offlineStatus == .ready
            case .pendingOrFailed:
                matchesFilter = snapshot.article.offlineStatus.isPendingOrFailed
            }

            guard matchesFilter else { return false }
            guard !trimmedQuery.isEmpty else { return true }

            return snapshot.article.title.localizedCaseInsensitiveContains(trimmedQuery)
                || snapshot.article.domainLabel.localizedCaseInsensitiveContains(trimmedQuery)
                || snapshot.article.author.localizedCaseInsensitiveContains(trimmedQuery)
                || snapshot.excerpt.localizedCaseInsensitiveContains(trimmedQuery)
                || snapshot.plainTextIndex.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    var formattedStorageUsage: String {
        Self.byteFormatter.string(fromByteCount: max(0, totalDiskBytes))
    }

    var hasRetryableArticles: Bool {
        allSnapshots.contains {
            $0.article.offlineStatus == .failed || $0.article.offlineStatus == .partial
        }
    }

    func count(for filter: SavedFilter) -> Int {
        switch filter {
        case .all:
            return allSnapshots.count
        case .readyOffline:
            return allSnapshots.count { $0.article.offlineStatus == .ready }
        case .pendingOrFailed:
            return allSnapshots.count { $0.article.offlineStatus.isPendingOrFailed }
        }
    }

    func loadIfNeeded() async {
        guard !hasLoadedOnce else {
            await refreshStorageUsage()
            return
        }
        let snapshots = await offlineStorage.currentSavedSnapshots()
        applySnapshots(snapshots)
        hasLoadedOnce = true
        await refreshStorageUsage()
    }

    func refreshStorageUsage() async {
        totalDiskBytes = await offlineStorage.storageUsageBytes()
    }

    func retryDownload(storyID: Int) async {
        await offlineStorage.retryDownload(storyID: storyID)
        await refreshStorageUsage()
    }

    func retryAllFailed() async {
        await offlineStorage.retryAllFailed()
        await refreshStorageUsage()
    }

    func deleteArticle(storyID: Int) async {
        await offlineStorage.removeSavedArticle(storyID: storyID)
        await refreshStorageUsage()
    }

    func clearCachedImages() async {
        thumbnailCache.removeAllObjects()
        loadedThumbnails.removeAll()
        await offlineStorage.clearCachedImages()
        await refreshStorageUsage()
    }

    func thumbnail(for relativePath: String?) -> UIImage? {
        guard let relativePath else { return nil }
        if let loaded = loadedThumbnails[relativePath] {
            return loaded
        }
        return thumbnailCache.object(forKey: relativePath as NSString)
    }

    func loadThumbnailIfNeeded(relativePath: String?) async {
        guard let relativePath, !relativePath.isEmpty else { return }

        if let cached = thumbnailCache.object(forKey: relativePath as NSString) {
            if loadedThumbnails[relativePath] == nil {
                loadedThumbnails[relativePath] = cached
            }
            return
        }

        guard !inFlightThumbnails.contains(relativePath) else { return }
        inFlightThumbnails.insert(relativePath)
        defer { inFlightThumbnails.remove(relativePath) }

        let fileURL = offlineStorage.resolveLocalImageURL(relativePath: relativePath)
        let decoded = await Self.decodeThumbnail(at: fileURL, targetDimension: 144)
        guard let decoded, !Task.isCancelled else { return }

        thumbnailCache.setObject(decoded, forKey: relativePath as NSString)
        loadedThumbnails[relativePath] = decoded
    }

    // MARK: - Internal Observation & Image Decoding

    private func startObservingSavedSnapshots() {
        let stream = offlineStorage.observeSavedSnapshots()
        observationTask = Task<Void, Never> { [weak self] in
            for await snapshotMap in stream {
                guard let self, !Task.isCancelled else { break }
                self.applySnapshots(snapshotMap)
                self.hasLoadedOnce = true
                await self.refreshStorageUsage()
            }
        }
    }

    private func applySnapshots(_ snapshotMap: [Int: SavedArticleSnapshot]) {
        allSnapshots = snapshotMap.values.sorted { lhs, rhs in
            if lhs.savedAt != rhs.savedAt {
                return lhs.savedAt > rhs.savedAt
            }
            return lhs.id > rhs.id
        }
    }

    @concurrent
    private nonisolated static func decodeThumbnail(at url: URL, targetDimension: CGFloat) async -> UIImage? {
        guard let image = UIImage(contentsOfFile: url.path) else {
            return nil
        }
        return await image.byPreparingThumbnail(ofSize: CGSize(width: targetDimension, height: targetDimension)) ?? image
    }
}
