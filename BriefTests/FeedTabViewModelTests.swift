//
//  FeedTabViewModelTests.swift
//  BriefTests
//
//  Tests FeedTabViewModel infinite scroll prefetch, deduplication, timestamp tie stepping,
//  cancellation/generation tokens, offline fallback, and non-destructive footer retry.
//

import Foundation
import XCTest
@testable import Brief

@MainActor
final class FeedTabViewModelTests: XCTestCase {
    private var hnService: MockHNService!
    private var storage: MockOfflineStorageService!
    private var networkMonitor: MockNetworkMonitor!
    private var viewModel: FeedTabViewModel!

    override func setUp() {
        super.setUp()
        hnService = MockHNService()
        storage = MockOfflineStorageService()
        networkMonitor = MockNetworkMonitor(initialStatus: .online)
        viewModel = FeedTabViewModel(
            hnService: hnService,
            offlineStorage: storage,
            networkMonitor: networkMonitor
        )
    }

    override func tearDown() {
        viewModel = nil
        super.tearDown()
    }

    func testPrefetchThresholdDeduplicationAndInlineFooterRetryPreserveItems() async throws {
        let page0 = (1...10).map { makeArticle(id: $0, title: "Story \($0)") }
        let page1 = [makeArticle(id: 10, title: "Duplicate 10"), makeArticle(id: 11, title: "Story 11")]
        var failNextPageOnce = true

        hnService.fetchFeedHandler = { _, cursor in
            switch cursor {
            case .initial:
                return FeedPage(articles: page0, nextCursor: .frontPage(page: 1), hasMore: true)
            case .frontPage(1):
                if failNextPageOnce {
                    failNextPageOnce = false
                    throw APIError.networkError("Temporary drop")
                }
                return FeedPage(articles: page1, nextCursor: nil, hasMore: false)
            default:
                return FeedPage(articles: [], nextCursor: nil, hasMore: false)
            }
        }

        await viewModel.loadIfNeeded()
        XCTAssertEqual(viewModel.articles.count, 10)
        XCTAssertEqual(storage.cachedFeedKeysWritten, ["top"])

        // Item at index 0 should NOT prefetch.
        viewModel.loadNextPageIfNeeded(currentArticleID: 1)
        XCTAssertEqual(viewModel.paginationState, .idle)

        // Item within last 5 rows triggers next page load (fails first time).
        viewModel.loadNextPageIfNeeded(currentArticleID: 7)
        try await waitUntil { self.viewModel.paginationState != .loadingNextPage }

        XCTAssertEqual(viewModel.articles.count, 10)
        if case .failedPage = viewModel.paginationState {
            // Expected
        } else {
            XCTFail("Expected failedPage state")
        }

        // Inline footer retry succeeds and deduplicates Story 10.
        viewModel.retryNextPage()
        try await waitUntil { self.viewModel.paginationState == .exhausted }

        XCTAssertEqual(viewModel.articles.map(\.id), Array(1...11))
    }

    func testChronologicalTimestampTieStepsBackOneSecond() async throws {
        hnService.fetchFeedHandler = { _, cursor in
            switch cursor {
            case .initial:
                return FeedPage(
                    articles: [self.makeArticle(id: 1, title: "First")],
                    nextCursor: .beforeTimestamp(1000),
                    hasMore: true
                )
            case .beforeTimestamp(1000):
                return FeedPage(
                    articles: [self.makeArticle(id: 1, title: "Same Second Duplicate")],
                    nextCursor: .beforeTimestamp(1000),
                    hasMore: true
                )
            case .beforeTimestamp(999):
                return FeedPage(
                    articles: [self.makeArticle(id: 2, title: "Older Story")],
                    nextCursor: nil,
                    hasMore: false
                )
            default:
                return FeedPage(articles: [], nextCursor: nil, hasMore: false)
            }
        }

        viewModel.selectTab(.latest)
        try await waitUntil { self.viewModel.paginationState == .idle }

        viewModel.loadNextPageIfNeeded(currentArticleID: 1)
        try await waitUntil { self.viewModel.paginationState == .exhausted }

        XCTAssertEqual(viewModel.articles.map(\.id), [1, 2])
    }

    func testRapidTabSwitchCancelsStaleResponseAndSearchDoesNotPolluteCache() async throws {
        hnService.fetchFeedHandler = { query, _ in
            if query.tab == .top {
                try await Task.sleep(for: .milliseconds(120))
                return FeedPage(articles: [self.makeArticle(id: 1, title: "Stale Top")], nextCursor: nil, hasMore: false)
            }
            return FeedPage(articles: [self.makeArticle(id: 20, title: "Ask HN Fresh")], nextCursor: nil, hasMore: false)
        }

        let loadTask = Task {
            await viewModel.loadIfNeeded()
        }
        try await Task.sleep(for: .milliseconds(20))
        viewModel.selectTab(.askHN)
        await loadTask.value
        try await waitUntil { self.viewModel.paginationState != .loadingInitial }

        XCTAssertEqual(viewModel.articles.map(\.id), [20])

        // Searching online should NOT write to cachedFeedKeysWritten.
        storage.cachedFeeds.removeAll()
        let beforeSearchWrites = storage.cachedFeedKeysWritten.count
        viewModel.updateSearchText("swift")
        try await Task.sleep(for: .milliseconds(AppConfig.searchDebounceMilliseconds + 80))
        try await waitUntil { self.viewModel.paginationState != .loadingInitial }

        XCTAssertEqual(storage.cachedFeedKeysWritten.count, beforeSearchWrites)
    }

    func testOfflineFallbackLoadsCachedTabAndSearchesLocally() async throws {
        let cachedItems = [
            makeArticle(id: 51, title: "Rust Async Runtime"),
            makeArticle(id: 52, title: "SwiftData Concurrency")
        ]
        await storage.cacheFeedPage(feedKey: FeedTab.top.rawValue, articles: cachedItems, startingRank: 0, replaceExisting: true)
        networkMonitor.setStatus(.offline)

        await viewModel.loadIfNeeded()
        XCTAssertTrue(viewModel.isShowingCachedData)
        XCTAssertEqual(viewModel.articles.map(\.id), [51, 52])

        viewModel.updateSearchText("swiftdata")
        try await Task.sleep(for: .milliseconds(AppConfig.searchDebounceMilliseconds + 80))
        try await waitUntil { self.viewModel.paginationState != .loadingInitial }

        XCTAssertEqual(viewModel.articles.map(\.id), [52])
    }

    // MARK: - Helpers

    private func waitUntil(condition: @escaping () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for condition")
    }

    private func makeArticle(id: Int, title: String) -> Article {
        Article(
            id: id,
            title: title,
            url: URL(string: "https://example.com/\(id)"),
            domainLabel: "example.com",
            author: "user",
            points: 10,
            commentCount: 2,
            createdAt: .now,
            kind: .externalLink
        )
    }
}
