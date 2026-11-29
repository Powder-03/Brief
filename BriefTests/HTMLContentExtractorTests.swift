//
//  HTMLContentExtractorTests.swift
//  BriefTests
//
//  Tests pure-Swift HTML extraction, noise stripping, relative image resolution,
//  code formatting, size limits, and sparse/self-post handling.
//

import Foundation
import XCTest
@testable import Brief

@MainActor
final class HTMLContentExtractorTests: XCTestCase {
    func testExtractsArticleStripsNoiseAndResolvesImagesAndCode() async throws {
        let html = """
        <!doctype html>
        <html>
          <head>
            <title>Site Chrome Title</title>
            <meta property="og:title" content="Understanding Swift Actors">
            <meta property="og:image" content="/assets/hero.png">
            <meta name="author" content="Jane Dev">
          </head>
          <body>
            <nav><a href="/">Home</a><a href="/about">About</a></nav>
            <aside>Subscribe to our newsletter!</aside>
            <article>
              <h1>Understanding Swift Actors</h1>
              <p>Actors protect mutable state across concurrent tasks in Swift. They isolate access cleanly without manual locks or boilerplate code across background threads.</p>
              <blockquote>Isolation prevents data races at compile time, making concurrent architectures dramatically safer to maintain over time.</blockquote>
              <pre><code>actor Counter {
            var value = 0
        }</code></pre>
              <ol>
                <li>First rule</li>
                <li>Second rule</li>
              </ol>
              <figure>
                <img src="diagrams/flow.png" alt="Actor flow">
                <figcaption>Message isolation diagram</figcaption>
              </figure>
              <img src="https://tracker.example.com/pixel.png" width="1" height="1">
            </article>
            <footer>Copyright 2026</footer>
            <script>console.log("should not appear");</script>
          </body>
        </html>
        """

        let result = try await HTMLContentExtractor.extract(
            htmlData: Data(html.utf8),
            responseEncodingName: "utf-8",
            sourceURL: URL(string: "https://blog.example.com/posts/actors")!,
            fallbackTitle: "Fallback",
            fallbackAuthor: "Fallback Author"
        )

        XCTAssertEqual(result.content.title, "Understanding Swift Actors")
        XCTAssertEqual(result.content.author, "Jane Dev")
        XCTAssertEqual(
            result.content.heroImageRemoteURL?.absoluteString,
            "https://blog.example.com/assets/hero.png"
        )
        XCTAssertFalse(result.content.isSparseOrBlocked)
        XCTAssertFalse(result.content.plainTextIndex.contains("should not appear"))
        XCTAssertFalse(result.content.plainTextIndex.contains("Subscribe to our newsletter"))
        XCTAssertFalse(result.content.plainTextIndex.contains("Copyright 2026"))

        let hasCodeBlock = result.content.blocks.contains { block in
            if case .codeBlock(_, let code) = block {
                return code.contains("actor Counter") && code.contains("    var value = 0")
            }
            return false
        }
        XCTAssertTrue(hasCodeBlock)

        let inlineURLs = result.inlineImageURLs.map(\.absoluteString)
        XCTAssertTrue(inlineURLs.contains("https://blog.example.com/assets/hero.png"))
        XCTAssertTrue(inlineURLs.contains("https://blog.example.com/posts/diagrams/flow.png"))
        XCTAssertFalse(inlineURLs.contains("https://tracker.example.com/pixel.png"))
    }

    func testFlagsSparseJavaScriptShellAsPartial() async throws {
        let spaHTML = """
        <html><body><div id="root"></div><noscript>Please enable JavaScript.</noscript></body></html>
        """

        let result = try await HTMLContentExtractor.extract(
            htmlData: Data(spaHTML.utf8),
            responseEncodingName: nil,
            sourceURL: URL(string: "https://spa.example.com")!,
            fallbackTitle: "SPA Story",
            fallbackAuthor: "author"
        )

        XCTAssertTrue(result.content.isSparseOrBlocked)
    }

    func testRejectsOversizedHTMLPayload() async {
        let oversized = Data(repeating: 0x41, count: AppConfig.maxHTMLBytes + 1)
        do {
            _ = try await HTMLContentExtractor.extract(
                htmlData: oversized,
                responseEncodingName: "utf-8",
                sourceURL: URL(string: "https://example.com")!,
                fallbackTitle: "Huge",
                fallbackAuthor: "author"
            )
            XCTFail("Expected extractionError for oversized payload")
        } catch let error as APIError {
            guard case .extractionError = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testExtractsSelfPostHTML() async {
        let content = await HTMLContentExtractor.extractSelfPost(
            storyTextHTML: "Looking for advice on offline storage.<p>Second paragraph &amp; details.",
            title: "Ask HN: Storage",
            canonicalURL: URL(string: "https://news.ycombinator.com/item?id=123")!,
            author: "asker"
        )

        XCTAssertFalse(content.isSparseOrBlocked)
        XCTAssertEqual(content.blocks.count, 2)
        XCTAssertTrue(content.plainTextIndex.contains("Second paragraph & details."))
    }
}
