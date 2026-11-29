//
//  ArticleDecodingAndMappingTests.swift
//  BriefTests
//
//  Tests HN Algolia DTO decoding, entity conversion, pagination cursors, and HTTP error mapping.
//

import Foundation
import XCTest
@testable import Brief

@MainActor
final class ArticleDecodingAndMappingTests: XCTestCase {
    func testSearchResponseDecodesCodingKeysMapsSelfPostsAndInvalidHits() async throws {
        let json = """
        {
          "hits": [
            {
              "objectID": "401001",
              "title": "Swift 6.2 &amp; Concurrency &#x27;Guide&#x27;",
              "url": "https://www.swift.org/blog/concurrency",
              "author": "alice",
              "points": 142,
              "num_comments": 38,
              "created_at_i": 1732500000,
              "_tags": ["story", "front_page"]
            },
            {
              "objectID": "401002",
              "story_title": "Ask HN: Offline readers?",
              "url": null,
              "story_url": null,
              "author": null,
              "points": null,
              "num_comments": 12,
              "created_at_i": 1732490000,
              "story_text": "What do you use?<p>Share thoughts.",
              "_tags": ["story", "ask_hn"]
            },
            {
              "objectID": "not-an-int",
              "title": "Should be discarded"
            },
            {
              "objectID": "401003",
              "title": "   "
            }
          ],
          "nbHits": 60,
          "page": 0,
          "nbPages": 2,
          "hitsPerPage": 30
        }
        """.data(using: .utf8)!

        let mockSession = MockURLSession()
        await mockSession.enqueue(.success(json, statusCode: 200))
        let client = APIClient(session: mockSession)
        let fixedNow = Date(timeIntervalSince1970: 1_732_600_000)
        let service = HNService(apiClient: client, nowProvider: { fixedNow })

        let page = try await service.fetchFeed(query: FeedQuery(tab: .top), cursor: .initial)

        XCTAssertEqual(page.articles.count, 2)
        XCTAssertEqual(page.articles[0].id, 401001)
        XCTAssertEqual(page.articles[0].title, "Swift 6.2 & Concurrency 'Guide'")
        XCTAssertEqual(page.articles[0].domainLabel, "swift.org")
        XCTAssertEqual(page.articles[0].kind, .externalLink)
        XCTAssertEqual(page.articles[0].points, 142)
        XCTAssertEqual(page.articles[0].commentCount, 38)

        XCTAssertEqual(page.articles[1].id, 401002)
        XCTAssertEqual(page.articles[1].title, "Ask HN: Offline readers?")
        XCTAssertEqual(page.articles[1].kind, .selfPost)
        XCTAssertEqual(page.articles[1].domainLabel, "HN Post")
        XCTAssertEqual(page.articles[1].author, "unknown")
        XCTAssertEqual(page.articles[1].points, 0)
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.nextCursor, .frontPage(page: 1))
    }

    func testTopFeedTransitionsFromFrontPageToRecentPopularArchive() async throws {
        let json = """
        {
          "hits": [
            {
              "objectID": "5001",
              "title": "Front Page Tail",
              "url": "https://example.com/tail",
              "author": "bob",
              "points": 50,
              "num_comments": 5,
              "created_at_i": 1732500000
            }
          ],
          "nbHits": 30,
          "page": 0,
          "nbPages": 1,
          "hitsPerPage": 30
        }
        """.data(using: .utf8)!

        let mockSession = MockURLSession()
        await mockSession.enqueue(.success(json, statusCode: 200))
        let fixedNow = Date(timeIntervalSince1970: 1_732_600_000)
        let service = HNService(apiClient: APIClient(session: mockSession), nowProvider: { fixedNow })

        let page = try await service.fetchFeed(query: FeedQuery(tab: .top), cursor: .frontPage(page: 0))
        let expectedCutoff = Int(fixedNow.timeIntervalSince1970) - (AppConfig.topPopularWindowDays * 86_400)

        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.nextCursor, .popularArchive(page: 0, minTimestamp: expectedCutoff))

        let archiveEndpoint = Endpoint.feed(
            query: FeedQuery(tab: .top),
            cursor: .popularArchive(page: 1, minTimestamp: expectedCutoff),
            now: fixedNow
        )
        let request = try archiveEndpoint.makeURLRequest()
        let urlString = request.url?.absoluteString ?? ""
        XCTAssertTrue(urlString.contains("points%3E%3D20,created_at_i%3E\(expectedCutoff)") || urlString.contains("points>=20,created_at_i>\(expectedCutoff)"))
    }

    func testSearchPaginationClampsAtAlgolia1000HitCeiling() async throws {
        let json = """
        {
          "hits": [
            {
              "objectID": "6001",
              "title": "Search Result",
              "url": "https://example.com/search",
              "author": "carol",
              "points": 10,
              "num_comments": 1,
              "created_at_i": 1732500000
            }
          ],
          "nbHits": 50000,
          "page": 33,
          "nbPages": 1000,
          "hitsPerPage": 30
        }
        """.data(using: .utf8)!

        let mockSession = MockURLSession()
        await mockSession.enqueue(.success(json, statusCode: 200))
        let service = HNService(apiClient: APIClient(session: mockSession))

        let page = try await service.fetchFeed(
            query: FeedQuery(tab: .top, searchText: "swift"),
            cursor: .searchPage(33)
        )

        XCTAssertFalse(page.hasMore)
        XCTAssertNil(page.nextCursor)
    }

    func testItemCommentsFlattenDeletedAndNestedReplies() async throws {
        let json = """
        {
          "id": 900,
          "title": "Root Story",
          "children": [
            {
              "id": 901,
              "created_at_i": 1732500100,
              "author": null,
              "text": null,
              "children": []
            },
            {
              "id": 902,
              "created_at_i": 1732500200,
              "author": null,
              "text": null,
              "children": [
                {
                  "id": 903,
                  "created_at_i": 1732500300,
                  "author": "dave",
                  "text": "Good catch &amp; thanks!<p>Second paragraph.",
                  "children": []
                }
              ]
            }
          ]
        }
        """.data(using: .utf8)!

        let mockSession = MockURLSession()
        await mockSession.enqueue(.success(json, statusCode: 200))
        let service = HNService(apiClient: APIClient(session: mockSession))

        let comments = try await service.fetchComments(storyID: 900)

        XCTAssertEqual(comments.count, 2)
        XCTAssertEqual(comments[0].id, 902)
        XCTAssertTrue(comments[0].isDeleted)
        XCTAssertEqual(comments[0].author, "[deleted]")
        XCTAssertEqual(comments[0].depth, 0)

        XCTAssertEqual(comments[1].id, 903)
        XCTAssertFalse(comments[1].isDeleted)
        XCTAssertEqual(comments[1].author, "dave")
        XCTAssertEqual(comments[1].depth, 1)
        XCTAssertEqual(comments[1].plainText, "Good catch & thanks!\n\nSecond paragraph.")
    }

    func testAPIClientHandles429UpgradeHTTPAndATS() async throws {
        let mockSession = MockURLSession()
        await mockSession.enqueue(.success(Data(), statusCode: 429, headers: ["Retry-After": "45"]))
        await mockSession.enqueue(.success(Data("ok".utf8), statusCode: 200))
        await mockSession.enqueue(.failure(URLError(.appTransportSecurityRequiresSecureConnection)))

        let client = APIClient(session: mockSession)

        do {
            let _: HNSearchResponse = try await client.request(.item(id: 1))
            XCTFail("Expected rateLimited error")
        } catch let error as APIError {
            XCTAssertEqual(error, .rateLimited(retryAfterSeconds: 45))
        }

        let (data, _) = try await client.fetchData(from: URL(string: "http://example.com/post")!, maxBytes: 1024)
        XCTAssertEqual(String(data: data, encoding: .utf8), "ok")
        let upgradedURL = await mockSession.lastRequestURL()
        XCTAssertEqual(upgradedURL?.scheme, "https")

        do {
            _ = try await client.fetchData(from: URL(string: "https://example.com/fail")!, maxBytes: nil)
            XCTFail("Expected extractionError on ATS failure")
        } catch let error as APIError {
            guard case .extractionError = error else {
                return XCTFail("Expected extractionError, got \(error)")
            }
        }
    }
}
