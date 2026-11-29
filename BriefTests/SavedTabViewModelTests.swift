//
//  SavedTabViewModelTests.swift
//  BriefTests
//
//  Tests SavedTabViewModel offline full-text search, status filtering, thumbnail loading,
//  and storage cleanup.
//

import Foundation
import XCTest
@testable import Brief

@MainActor
final class SavedTabViewModelTests: XCTestCase {
    private var tempDirectory: URL!
    private var storage: MockOfflineStorageService!
    private var viewModel: SavedTabViewModel!

    override func setUp() async throws {
        try await super.setUp()
        tempDirectory = URL.temporaryDirectory.appendingPathComponent("BriefSavedVM-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        storage = MockOfflineStorageService()
        storage.baseDirectoryURL = tempDirectory
        viewModel = SavedTabViewModel(offlineStorage: storage)
    }

    override func tearDown() async throws {
        viewModel = nil
        try? FileManager.default.removeItem(at: tempDirectory)
        try await super.tearDown()
    }

    func testFilteringFullTextSearchAndStorageActions() async throws {
        let readyArticle = Article(
            id: 1,
            title: "Systems Guide",
            url: URL(string: "https://example.com/1"),
            domainLabel: "example.com",
            author: "alice",
            points: 100,
            commentCount: 20,
            createdAt: .now,
            kind: .externalLink,
            isSaved: true,
            offlineStatus: .ready
        )
        let failedArticle = Article(
            id: 2,
            title: "Paywalled Post",
            url: URL(string: "https://example.com/2"),
            domainLabel: "example.com",
            author: "bob",
            points: 50,
            commentCount: 4,
            createdAt: .now,
            kind: .externalLink,
            isSaved: true,
            offlineStatus: .failed
        )

        storage.diskUsage = 2048
        storage.pushSnapshots([
            1: SavedArticleSnapshot(
                article: readyArticle,
                savedAt: .now,
                estimatedReadingMinutes: 4,
                byteSize: 2048,
                excerpt: "Short intro",
                plainTextIndex: "Systems Guide deep explanation of ring buffers and lockless queues"
            ),
            2: SavedArticleSnapshot(
                article: failedArticle,
                savedAt: .now.addingTimeInterval(-60),
                estimatedReadingMinutes: 1,
                byteSize: 0,
                excerpt: "Paywalled Post",
                plainTextIndex: "Paywalled Post",
                lastErrorMessage: "HTTP 403"
            )
        ])

        await viewModel.loadIfNeeded()
        XCTAssertEqual(viewModel.allSnapshots.count, 2)
        XCTAssertTrue(viewModel.hasRetryableArticles)
        XCTAssertEqual(viewModel.count(for: .readyOffline), 1)
        XCTAssertEqual(viewModel.count(for: .pendingOrFailed), 1)

        // Deep body search matches plainTextIndex even though word is absent from title/excerpt.
        viewModel.searchText = "lockless"
        XCTAssertEqual(viewModel.filteredSnapshots.map(\.id), [1])

        viewModel.searchText = ""
        viewModel.selectedFilter = .pendingOrFailed
        XCTAssertEqual(viewModel.filteredSnapshots.map(\.id), [2])

        await viewModel.retryAllFailed()
        XCTAssertTrue(storage.didRetryAllFailed)

        await viewModel.clearCachedImages()
        XCTAssertTrue(storage.didClearCachedImages)
        XCTAssertEqual(viewModel.totalDiskBytes, 0)

        await viewModel.deleteArticle(storyID: 2)
        XCTAssertEqual(storage.removedStoryIDs, [2])
    }

    func testLoadsLocalThumbnailOffMainActor() async throws {
        let pngData = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2NkAAAAASUVORK5CYII=")!
        let relativePath = "10/hero.png"
        let folder = tempDirectory.appendingPathComponent("10", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try pngData.write(to: folder.appendingPathComponent("hero.png"))

        await viewModel.loadThumbnailIfNeeded(relativePath: relativePath)
        XCTAssertNotNil(viewModel.thumbnail(for: relativePath))
    }
}
