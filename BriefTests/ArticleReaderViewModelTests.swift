//
//  ArticleReaderViewModelTests.swift
//  BriefTests
//
//  Tests the (Saved/Unsaved) x (Online/Offline) Reader matrix, Safari gating,
//  and UserDefaults typography persistence.
//

import Foundation
import XCTest
@testable import Brief

@MainActor
final class ArticleReaderViewModelTests: XCTestCase {
    private var suiteName: String!
    private var userDefaults: UserDefaults!
    private var apiClient: MockAPIClient!
    private var hnService: MockHNService!
    private var storage: MockOfflineStorageService!
    private var networkMonitor: MockNetworkMonitor!

    override func setUp() {
        super.setUp()
        suiteName = "BriefReaderTests-\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)!
        apiClient = MockAPIClient()
        hnService = MockHNService()
        storage = MockOfflineStorageService()
        networkMonitor = MockNetworkMonitor(initialStatus: .online)
    }

    override func tearDown() {
        userDefaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testSavedReadyArticleReadsCompletelyOfflineAndGatesSafari() async {
        networkMonitor.setStatus(.offline)
        let article = makeArticle(id: 101, title: "Saved Offline Story", kind: .externalLink)
        let savedContent = OfflineArticleContent(
            title: "Saved Offline Story",
            author: "alice",
            sourceURL: article.url!,
            heroImageAssetID: nil,
            heroImageRemoteURL: nil,
            heroImageRelativePath: nil,
            blocks: [.paragraph(id: "p-0", text: "Persisted offline prose.")],
            plainTextIndex: "Persisted offline prose.",
            excerpt: "Persisted offline prose.",
            estimatedReadingMinutes: 2,
            isSparseOrBlocked: false,
            extractedAt: .now
        )
        storage.offlineContents[101] = savedContent
        storage.cachedComments[101] = (
            [ArticleComment(id: 1, author: "bob", plainText: "Cached comment", createdAt: .now, depth: 0, isDeleted: false, childCount: 0)],
            .now
        )
        var savedCopy = article
        savedCopy.isSaved = true
        savedCopy.offlineStatus = .ready
        storage.snapshots[101] = SavedArticleSnapshot(
            article: savedCopy,
            savedAt: .now,
            estimatedReadingMinutes: 2,
            byteSize: 512,
            excerpt: "Persisted offline prose.",
            plainTextIndex: "Persisted offline prose."
        )

        let vm = makeViewModel(for: article)
        await vm.loadIfNeeded()

        XCTAssertFalse(vm.canOpenOriginalOnline)
        XCTAssertTrue(apiClient.fetchedURLs.isEmpty)
        XCTAssertTrue(hnService.recordedCommentStoryIDs.isEmpty)
        XCTAssertEqual(vm.contentState, .loaded(savedContent))
        if case .loaded(let comments, let isFromCache, _) = vm.commentsState {
            XCTAssertTrue(isFromCache)
            XCTAssertEqual(comments.count, 1)
        } else {
            XCTFail("Expected cached comments")
        }
    }

    func testUnsavedExternalArticleOfflineRecoversWhenNetworkReturns() async throws {
        networkMonitor.setStatus(.offline)
        let article = makeArticle(id: 202, title: "Unsaved Link", kind: .externalLink)
        let body = Array(repeating: "Readable engineering prose downloaded automatically upon reconnect.", count: 5)
            .joined(separator: " ")
        apiClient.fetchDataHandler = { url, _ in
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"])!
            return (Data("<html><body><article><p>\(body)</p></article></body></html>".utf8), response)
        }

        let vm = makeViewModel(for: article)
        await vm.loadIfNeeded()
        XCTAssertEqual(vm.contentState, .unavailableOffline)
        XCTAssertFalse(vm.canOpenOriginalOnline)

        networkMonitor.setStatus(.online)
        for _ in 0..<60 {
            if case .loaded = vm.contentState { break }
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertTrue(vm.canOpenOriginalOnline)
        if case .loaded(let content) = vm.contentState {
            XCTAssertTrue(content.plainTextIndex.contains("Readable engineering prose"))
        } else {
            XCTFail("Expected content to load after coming online")
        }
    }

    func testUnsavedSelfPostReadsOfflineAndFontSizePersists() async {
        networkMonitor.setStatus(.offline)
        let article = makeArticle(
            id: 303,
            title: "Ask HN: Offline?",
            kind: .selfPost,
            url: nil,
            storyTextHTML: "First line<p>Second paragraph."
        )

        let vm1 = makeViewModel(for: article)
        await vm1.loadIfNeeded()

        if case .loaded(let content) = vm1.contentState {
            XCTAssertEqual(content.blocks.count, 2)
        } else {
            XCTFail("Expected self-post to render offline")
        }

        vm1.readerFontSize = .large
        let vm2 = makeViewModel(for: article)
        XCTAssertEqual(vm2.readerFontSize, .large)
    }

    // MARK: - Helpers

    private func makeViewModel(for article: Article) -> ArticleReaderViewModel {
        ArticleReaderViewModel(
            article: article,
            apiClient: apiClient,
            hnService: hnService,
            offlineStorage: storage,
            networkMonitor: networkMonitor,
            userDefaults: userDefaults
        )
    }

    private func makeArticle(
        id: Int,
        title: String,
        kind: ArticleKind,
        url: URL? = URL(string: "https://example.com/post"),
        storyTextHTML: String? = nil
    ) -> Article {
        Article(
            id: id,
            title: title,
            url: url,
            domainLabel: kind == .selfPost ? "HN Post" : "example.com",
            author: "alice",
            points: 50,
            commentCount: 3,
            createdAt: .now,
            storyTextHTML: storyTextHTML,
            kind: kind
        )
    }
}
