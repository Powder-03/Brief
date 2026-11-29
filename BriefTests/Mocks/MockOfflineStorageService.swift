//
//  MockOfflineStorageService.swift
//  BriefTests
//
//  MainActor mock implementation of OfflineStorageServiceProtocol with live stream support.
//

import Foundation
@testable import Brief

final class MockOfflineStorageService: OfflineStorageServiceProtocol {
    var cachedFeeds: [String: FeedPage] = [:]
    var snapshots: [Int: SavedArticleSnapshot] = [:]
    var offlineContents: [Int: OfflineArticleContent] = [:]
    var cachedComments: [Int: ([ArticleComment], Date)] = [:]
    var diskUsage: Int64 = 0
    var baseDirectoryURL: URL = URL.temporaryDirectory

    private(set) var cachedFeedKeysWritten: [String] = []
    private(set) var savedArticles: [Article] = []
    private(set) var removedStoryIDs: [Int] = []
    private(set) var retriedStoryIDs: [Int] = []
    private(set) var didRetryAllFailed = false
    private(set) var didClearCachedImages = false

    private var continuations: [UUID: AsyncStream<[Int: SavedArticleSnapshot]>.Continuation] = [:]

    func cacheFeedPage(
        feedKey: String,
        articles: [Article],
        startingRank: Int,
        replaceExisting: Bool
    ) async {
        cachedFeedKeysWritten.append(feedKey)
        if replaceExisting {
            cachedFeeds[feedKey] = FeedPage(
                articles: articles,
                nextCursor: nil,
                hasMore: false,
                isFromCache: true,
                cachedAt: .now
            )
        } else {
            let existing = cachedFeeds[feedKey]?.articles ?? []
            cachedFeeds[feedKey] = FeedPage(
                articles: existing + articles,
                nextCursor: nil,
                hasMore: false,
                isFromCache: true,
                cachedAt: .now
            )
        }
    }

    func loadCachedFeed(feedKey: String, searchText: String) async -> FeedPage {
        guard let page = cachedFeeds[feedKey] else {
            return FeedPage(articles: [], nextCursor: nil, hasMore: false, isFromCache: true)
        }
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return page }
        let filtered = page.articles.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.domainLabel.localizedCaseInsensitiveContains(trimmed)
        }
        return FeedPage(
            articles: filtered,
            nextCursor: nil,
            hasMore: false,
            isFromCache: true,
            cachedAt: page.cachedAt
        )
    }

    func saveArticle(_ article: Article) async {
        savedArticles.append(article)
        var saved = article
        saved.isSaved = true
        saved.offlineStatus = .ready
        snapshots[article.id] = SavedArticleSnapshot(
            article: saved,
            savedAt: .now,
            estimatedReadingMinutes: 3,
            byteSize: 1024,
            excerpt: article.title,
            plainTextIndex: article.title
        )
        broadcastSnapshots()
    }

    func removeSavedArticle(storyID: Int) async {
        removedStoryIDs.append(storyID)
        snapshots.removeValue(forKey: storyID)
        offlineContents.removeValue(forKey: storyID)
        broadcastSnapshots()
    }

    func retryDownload(storyID: Int) async {
        retriedStoryIDs.append(storyID)
    }

    func retryAllFailed() async {
        didRetryAllFailed = true
    }

    func recoverInterruptedDownloads() async {}
    func processQueuedDownloads() async {}

    func observeSavedSnapshots() -> AsyncStream<[Int: SavedArticleSnapshot]> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            continuations[id] = continuation
            continuation.yield(snapshots)
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.continuations.removeValue(forKey: id)
                }
            }
        }
    }

    func currentSavedSnapshots() async -> [Int: SavedArticleSnapshot] {
        snapshots
    }

    func loadOfflineContent(storyID: Int) async -> OfflineArticleContent? {
        offlineContents[storyID]
    }

    func saveComments(storyID: Int, comments: [ArticleComment]) async {
        cachedComments[storyID] = (comments, .now)
    }

    func loadCachedComments(storyID: Int) async -> ([ArticleComment], Date)? {
        cachedComments[storyID]
    }

    func resolveLocalImageURL(relativePath: String) -> URL {
        baseDirectoryURL.appendingPathComponent(relativePath)
    }

    func storageUsageBytes() async -> Int64 {
        diskUsage
    }

    func clearCachedImages() async {
        didClearCachedImages = true
        diskUsage = 0
        broadcastSnapshots()
    }

    func pushSnapshots(_ updated: [Int: SavedArticleSnapshot]) {
        snapshots = updated
        broadcastSnapshots()
    }

    private func broadcastSnapshots() {
        for continuation in continuations.values {
            continuation.yield(snapshots)
        }
    }
}
