//
//  OfflineStorageServiceTests.swift
//  BriefTests
//
//  Tests SwiftData composite feed caching, pruning safety, crash recovery,
//  offline bookmark queuing, bounded image persistence, and unsave cleanup.
//

import Foundation
import SwiftData
import XCTest
@testable import Brief

@MainActor
final class OfflineStorageServiceTests: XCTestCase {
    private var tempDirectory: URL!
    private var fileStore: OfflineFileStore!
    private var modelContainer: ModelContainer!
    private var worker: OfflinePersistenceWorker!
    private var apiClient: MockAPIClient!
    private var hnService: MockHNService!
    private var networkMonitor: MockNetworkMonitor!
    private var storage: OfflineStorageService!

    override func setUp() async throws {
        try await super.setUp()
        tempDirectory = URL.temporaryDirectory.appendingPathComponent(
            "BriefStorageTests-\(UUID().uuidString)",
            isDirectory: true
        )
        fileStore = OfflineFileStore(baseDirectoryURL: tempDirectory)
        modelContainer = BriefModelContainerFactory.makeContainer(inMemory: true).container
        worker = OfflinePersistenceWorker(modelContainer: modelContainer)
        apiClient = MockAPIClient()
        hnService = MockHNService()
        networkMonitor = MockNetworkMonitor(initialStatus: .online)
        storage = OfflineStorageService(
            apiClient: apiClient,
            hnService: hnService,
            networkMonitor: networkMonitor,
            fileStore: fileStore,
            worker: worker
        )
    }

    override func tearDown() async throws {
        storage = nil
        try? await fileStore.clearAll()
        try? FileManager.default.removeItem(at: tempDirectory)
        try await super.tearDown()
    }

    func testTabScopedFeedCachingPreservesOrderAndNeverTouchesSavedArticles() async throws {
        let story1 = makeArticle(id: 1, title: "Top Story 1")
        let story2 = makeArticle(id: 2, title: "Shared Story")

        await storage.cacheFeedPage(feedKey: FeedTab.top.rawValue, articles: [story1, story2], startingRank: 0, replaceExisting: true)
        await storage.cacheFeedPage(feedKey: FeedTab.latest.rawValue, articles: [story2], startingRank: 0, replaceExisting: true)

        await storage.saveArticle(makeArticle(id: 99, title: "Saved Self Post", kind: .selfPost, url: nil))

        let topCached = await storage.loadCachedFeed(feedKey: FeedTab.top.rawValue, searchText: "")
        let latestCached = await storage.loadCachedFeed(feedKey: FeedTab.latest.rawValue, searchText: "shared")
        let saved = await storage.currentSavedSnapshots()

        XCTAssertEqual(topCached.articles.map(\.id), [1, 2])
        XCTAssertTrue(topCached.isFromCache)
        XCTAssertEqual(latestCached.articles.map(\.id), [2])
        XCTAssertNotNil(saved[99])
    }

    func testOfflineBookmarkQueuesThenAutoDownloadsWithImagesAndCommentsWhenOnline() async throws {
        networkMonitor.setStatus(.offline)
        let article = makeArticle(id: 777, title: "Deep Systems Article", url: URL(string: "https://news.example.com/systems")!)

        let longBody = Array(repeating: "Swift concurrency enforces strict data-race isolation across actors and tasks.", count: 6)
            .joined(separator: " ")
        let html = """
        <html>
          <head><meta property="og:image" content="https://news.example.com/hero.png"></head>
          <body><article><p>\(longBody)</p></article></body>
        </html>
        """
        let pngData = makeOneByOnePNGData()

        apiClient.fetchDataHandler = { url, _ in
            if url.absoluteString.hasSuffix(".png") {
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
                return (pngData, response)
            }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html; charset=utf-8"])!
            return (Data(html.utf8), response)
        }
        hnService.fetchCommentsHandler = { storyID in
            [ArticleComment(id: 1, author: "tester", plainText: "Great post!", createdAt: .now, depth: 0, isDeleted: false, childCount: 0)]
        }

        await storage.saveArticle(article)
        let queuedSnapshots = await storage.currentSavedSnapshots()
        XCTAssertEqual(queuedSnapshots[777]?.article.offlineStatus, .queued)

        networkMonitor.setStatus(.online)
        await storage.processQueuedDownloads()
        try await waitForStatus(.ready, storyID: 777)

        let content = await storage.loadOfflineContent(storyID: 777)
        XCTAssertNotNil(content)
        XCTAssertNotNil(content?.heroImageRelativePath)
        let localURL = storage.resolveLocalImageURL(relativePath: content!.heroImageRelativePath!)
        XCTAssertTrue(FileManager.default.fileExists(atPath: localURL.path))

        let usage = await storage.storageUsageBytes()
        XCTAssertGreaterThan(usage, 0)

        let cachedComments = await storage.loadCachedComments(storyID: 777)
        XCTAssertEqual(cachedComments?.0.count, 1)

        await storage.removeSavedArticle(storyID: 777)
        let afterDeleteUsage = await storage.storageUsageBytes()
        XCTAssertEqual(afterDeleteUsage, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: localURL.path))
    }

    func testRecoverInterruptedDownloadsResetsDownloadingToQueued() async throws {
        networkMonitor.setStatus(.offline)
        let article = makeArticle(id: 301, title: "Interrupted Article")
        _ = try await worker.upsertSavedArticle(article, status: .downloading)

        await storage.recoverInterruptedDownloads()
        let snapshots = await storage.currentSavedSnapshots()
        XCTAssertEqual(snapshots[301]?.article.offlineStatus, .queued)
    }

    func testNonHTMLResponseDegradesToPartial() async throws {
        let article = makeArticle(id: 404, title: "PDF Paper", url: URL(string: "https://example.com/paper.pdf")!)
        apiClient.fetchDataHandler = { url, _ in
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/pdf"])!
            return (Data("%PDF-1.4".utf8), response)
        }

        await storage.saveArticle(article)
        try await waitForStatus(.partial, storyID: 404)

        let snapshots = await storage.currentSavedSnapshots()
        XCTAssertEqual(snapshots[404]?.article.offlineStatus, .partial)
    }

    // MARK: - Helpers

    private func waitForStatus(_ target: OfflineStatus, storyID: Int) async throws {
        for await snapshotMap in storage.observeSavedSnapshots() {
            if snapshotMap[storyID]?.article.offlineStatus == target {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func makeArticle(
        id: Int,
        title: String,
        kind: ArticleKind = .externalLink,
        url: URL? = URL(string: "https://example.com/article")
    ) -> Article {
        Article(
            id: id,
            title: title,
            url: url,
            domainLabel: kind == .selfPost ? "HN Post" : "example.com",
            author: "author",
            points: 42,
            commentCount: 5,
            createdAt: .now,
            storyTextHTML: kind == .selfPost ? "Self post body" : nil,
            kind: kind
        )
    }

    private func makeOneByOnePNGData() -> Data {
        Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2NkAAAAASUVORK5CYII=")!
    }
}
