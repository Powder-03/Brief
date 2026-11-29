//
//  MockHNService.swift
//  BriefTests
//
//  MainActor mock implementation of HNServiceProtocol for feed and reader tests.
//

import Foundation
@testable import Brief

final class MockHNService: HNServiceProtocol {
    var fetchFeedHandler: ((FeedQuery, FeedCursor) async throws -> FeedPage)?
    var fetchCommentsHandler: ((Int) async throws -> [ArticleComment])?

    private(set) var recordedFeedCalls: [(query: FeedQuery, cursor: FeedCursor)] = []
    private(set) var recordedCommentStoryIDs: [Int] = []

    func fetchFeed(query: FeedQuery, cursor: FeedCursor) async throws -> FeedPage {
        recordedFeedCalls.append((query, cursor))
        if let fetchFeedHandler {
            return try await fetchFeedHandler(query, cursor)
        }
        return FeedPage(articles: [], nextCursor: nil, hasMore: false)
    }

    func fetchComments(storyID: Int) async throws -> [ArticleComment] {
        recordedCommentStoryIDs.append(storyID)
        if let fetchCommentsHandler {
            return try await fetchCommentsHandler(storyID)
        }
        return []
    }
}
