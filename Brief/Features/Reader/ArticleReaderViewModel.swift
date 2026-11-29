//
//  ArticleReaderViewModel.swift
//  Brief
//
//  Observable view model driving offline/online article extraction, cached image
//  decoding, nested HN comments, live bookmark sync, and UserDefaults typography.
//

import Foundation
import Observation
import UIKit

@Observable
final class ArticleReaderViewModel {
    enum ReaderTab: String, CaseIterable, Identifiable {
        case article = "Article"
        case comments = "Comments"

        var id: String { rawValue }
    }

    enum ContentLoadState: Equatable {
        case loading
        case loaded(OfflineArticleContent)
        case partial(OfflineArticleContent?, String)
        case queuedOffline
        case downloading
        case failed(String)
        case unavailableOffline
    }

    enum CommentsLoadState: Equatable {
        case loading
        case loaded([ArticleComment], isFromCache: Bool, cachedAt: Date?)
        case empty(isOffline: Bool)
        case failed(String)
    }

    private let apiClient: APIClientProtocol
    private let hnService: HNServiceProtocol
    private let offlineStorage: OfflineStorageServiceProtocol
    private let networkMonitor: NetworkMonitorProtocol
    private let userDefaults: UserDefaults

    var article: Article
    var selectedReaderTab: ReaderTab = .article
    var contentState: ContentLoadState = .loading
    var commentsState: CommentsLoadState = .loading
    var isOnline: Bool
    var loadedImages: [String: UIImage] = [:]

    var readerFontSize: ReaderFontSize {
        didSet {
            userDefaults.set(readerFontSize.rawValue, forKey: AppConfig.readerFontSizeDefaultsKey)
        }
    }

    private var latestSnapshot: SavedArticleSnapshot?
    private var hasLoadedOnce: Bool = false
    private var inFlightImagePaths: Set<String> = []
    private var snapshotObservationTask: Task<Void, Never>?
    private var connectivityObservationTask: Task<Void, Never>?

    init(
        article: Article,
        apiClient: APIClientProtocol,
        hnService: HNServiceProtocol,
        offlineStorage: OfflineStorageServiceProtocol,
        networkMonitor: NetworkMonitorProtocol,
        userDefaults: UserDefaults = .standard
    ) {
        self.article = article
        self.apiClient = apiClient
        self.hnService = hnService
        self.offlineStorage = offlineStorage
        self.networkMonitor = networkMonitor
        self.userDefaults = userDefaults
        self.isOnline = networkMonitor.currentStatus.isConnected

        let storedRaw = userDefaults.string(forKey: AppConfig.readerFontSizeDefaultsKey)
        self.readerFontSize = storedRaw.flatMap(ReaderFontSize.init(rawValue:)) ?? .standard

        startObservingState()
    }

    isolated deinit {
        snapshotObservationTask?.cancel()
        connectivityObservationTask?.cancel()
    }

    var canOpenOriginalOnline: Bool {
        isOnline && article.url != nil
    }

    func loadIfNeeded() async {
        guard !hasLoadedOnce else { return }
        hasLoadedOnce = true
        await reload()
    }

    func reload() async {
        let snapshots = await offlineStorage.currentSavedSnapshots()
        let snapshot = snapshots[article.id]
        applySnapshotMetadata(snapshot)

        async let contentTask: Void = loadContent(using: snapshot)
        async let commentsTask: Void = loadComments()
        _ = await (contentTask, commentsTask)
    }

    func toggleBookmark() async {
        if article.isSaved {
            await offlineStorage.removeSavedArticle(storyID: article.id)
        } else {
            await offlineStorage.saveArticle(article)
        }
    }

    func retryOfflineDownload() async {
        if article.isSaved {
            await offlineStorage.retryDownload(storyID: article.id)
        } else {
            await offlineStorage.saveArticle(article)
        }
    }

    func localImage(for relativePath: String) -> UIImage? {
        loadedImages[relativePath]
    }

    func loadLocalImageIfNeeded(relativePath: String) async {
        guard !relativePath.isEmpty,
              loadedImages[relativePath] == nil,
              !inFlightImagePaths.contains(relativePath) else {
            return
        }

        inFlightImagePaths.insert(relativePath)
        defer { inFlightImagePaths.remove(relativePath) }

        let fileURL = offlineStorage.resolveLocalImageURL(relativePath: relativePath)
        let image = await Self.decodeLocalImage(at: fileURL)
        guard let image, !Task.isCancelled else { return }
        loadedImages[relativePath] = image
    }

    // MARK: - Content & Comment Loading

    private func loadContent(using snapshot: SavedArticleSnapshot?) async {
        if let snapshot {
            switch snapshot.article.offlineStatus {
            case .ready:
                if let savedContent = await offlineStorage.loadOfflineContent(storyID: article.id) {
                    contentState = .loaded(savedContent)
                    return
                }
                if isOnline {
                    await extractEphemeralOnlineContent()
                } else {
                    contentState = .failed("Saved content is unavailable offline.")
                }

            case .partial:
                let savedContent = await offlineStorage.loadOfflineContent(storyID: article.id)
                let note = snapshot.lastErrorMessage ?? "Only partial text was extracted for offline reading."
                contentState = .partial(savedContent, note)

            case .queued:
                contentState = isOnline ? .downloading : .queuedOffline

            case .downloading:
                contentState = .downloading

            case .failed:
                if article.kind == .selfPost || article.url == nil {
                    let selfPostContent = await HTMLContentExtractor.extractSelfPost(
                        storyTextHTML: article.storyTextHTML ?? "",
                        title: article.title,
                        canonicalURL: article.canonicalDiscussionURL,
                        author: article.author
                    )
                    contentState = .loaded(selfPostContent)
                } else {
                    contentState = .failed(snapshot.lastErrorMessage ?? "Offline download failed.")
                }

            case .none:
                await loadUnsavedContent()
            }
        } else {
            await loadUnsavedContent()
        }
    }

    private func loadUnsavedContent() async {
        if article.kind == .selfPost || article.url == nil {
            let selfPostContent = await HTMLContentExtractor.extractSelfPost(
                storyTextHTML: article.storyTextHTML ?? "",
                title: article.title,
                canonicalURL: article.canonicalDiscussionURL,
                author: article.author
            )
            contentState = .loaded(selfPostContent)
            return
        }

        guard isOnline else {
            contentState = .unavailableOffline
            return
        }

        await extractEphemeralOnlineContent()
    }

    private func extractEphemeralOnlineContent() async {
        guard let externalURL = article.url else { return }

        if case .loaded = contentState {
            // Preserve already-rendered content on background refresh unless missing.
        } else {
            contentState = .loading
        }

        do {
            let (data, response) = try await apiClient.fetchData(
                from: externalURL,
                maxBytes: AppConfig.maxHTMLBytes
            )
            try Task.checkCancellation()

            if let contentType = response.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
               !Self.isSupportedHTMLContentType(contentType) {
                contentState = .partial(
                    nil,
                    "Original link is not an HTML article (\(contentType)). Open original in Safari."
                )
                return
            }

            let extracted = try await HTMLContentExtractor.extract(
                htmlData: data,
                responseEncodingName: response.textEncodingName,
                sourceURL: response.url ?? externalURL,
                fallbackTitle: article.title,
                fallbackAuthor: article.author
            )
            try Task.checkCancellation()

            if extracted.content.isSparseOrBlocked {
                contentState = .partial(
                    extracted.content,
                    "Limited readable text extracted. Open original in Safari for the full page."
                )
            } else {
                contentState = .loaded(extracted.content)
            }
        } catch is CancellationError {
            return
        } catch APIError.cancelled {
            return
        } catch {
            contentState = .failed(error.localizedDescription)
        }
    }

    private func loadComments() async {
        if isOnline {
            do {
                let comments = try await hnService.fetchComments(storyID: article.id)
                try Task.checkCancellation()

                if article.isSaved {
                    await offlineStorage.saveComments(storyID: article.id, comments: comments)
                }

                if comments.isEmpty {
                    commentsState = .empty(isOffline: false)
                } else {
                    commentsState = .loaded(comments, isFromCache: false, cachedAt: nil)
                }
                return
            } catch is CancellationError {
                return
            } catch APIError.cancelled {
                return
            } catch {
                if let (cached, cachedAt) = await offlineStorage.loadCachedComments(storyID: article.id),
                   !cached.isEmpty {
                    commentsState = .loaded(cached, isFromCache: true, cachedAt: cachedAt)
                } else {
                    commentsState = .failed(error.localizedDescription)
                }
                return
            }
        }

        if let (cached, cachedAt) = await offlineStorage.loadCachedComments(storyID: article.id),
           !cached.isEmpty {
            commentsState = .loaded(cached, isFromCache: true, cachedAt: cachedAt)
        } else {
            commentsState = .empty(isOffline: true)
        }
    }

    // MARK: - Live State Observation

    private func startObservingState() {
        let snapshotStream = offlineStorage.observeSavedSnapshots()
        snapshotObservationTask = Task<Void, Never> { [weak self] in
            for await snapshots in snapshotStream {
                guard let self, !Task.isCancelled else { break }
                let incoming = snapshots[self.article.id]
                let previousStatus = self.article.offlineStatus
                let wasSaved = self.article.isSaved
                self.applySnapshotMetadata(incoming)

                guard self.hasLoadedOnce else { continue }
                let newStatus = self.article.offlineStatus
                let statusChanged = (incoming != nil) != wasSaved || newStatus != previousStatus
                if statusChanged {
                    await self.loadContent(using: incoming)
                }
            }
        }

        let connectivityStream = networkMonitor.statusUpdates()
        connectivityObservationTask = Task<Void, Never> { [weak self] in
            for await status in connectivityStream {
                guard let self, !Task.isCancelled else { break }
                let connected = status.isConnected
                let changed = self.isOnline != connected
                self.isOnline = connected

                guard changed, self.hasLoadedOnce, connected else { continue }
                if case .unavailableOffline = self.contentState {
                    await self.loadContent(using: self.latestSnapshot)
                }
                if case .empty(isOffline: true) = self.commentsState {
                    await self.loadComments()
                }
            }
        }
    }

    private func applySnapshotMetadata(_ snapshot: SavedArticleSnapshot?) {
        latestSnapshot = snapshot
        if let snapshot {
            article.isSaved = true
            article.offlineStatus = snapshot.article.offlineStatus
        } else {
            article.isSaved = false
            article.offlineStatus = .none
        }
    }

    // MARK: - Helpers

    private static func isSupportedHTMLContentType(_ contentType: String) -> Bool {
        let base = contentType.split(separator: ";").first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if base.isEmpty { return true }
        return base == "text/html" || base == "application/xhtml+xml" || base == "text/plain"
    }

    @concurrent
    private nonisolated static func decodeLocalImage(at url: URL) async -> UIImage? {
        UIImage(contentsOfFile: url.path)
    }
}
