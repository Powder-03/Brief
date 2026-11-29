//
//  MockURLSession.swift
//  BriefTests
//
//  Actor-isolated URLSessionProtocol stub for deterministic offline networking tests.
//

import Foundation
@testable import Brief

actor MockURLSession: URLSessionProtocol {
    enum StubResult: Sendable {
        case success(Data, statusCode: Int, headers: [String: String] = [:])
        case failure(Error)
    }

    private var handler: (@Sendable (URLRequest) async throws -> (Data, URLResponse))?
    private var queuedResults: [StubResult] = []
    private(set) var recordedRequests: [URLRequest] = []

    func enqueue(_ result: StubResult) {
        queuedResults.append(result)
    }

    func setHandler(_ handler: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)) {
        self.handler = handler
    }

    func requestCount() -> Int {
        recordedRequests.count
    }

    func lastRequestURL() -> URL? {
        recordedRequests.last?.url
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        recordedRequests.append(request)

        if let handler {
            return try await handler(request)
        }

        guard !queuedResults.isEmpty else {
            throw URLError(.badServerResponse)
        }

        let next = queuedResults.removeFirst()
        switch next {
        case .success(let data, let statusCode, let headers):
            let url = request.url ?? URL(string: "https://example.com")!
            let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!
            return (data, response)

        case .failure(let error):
            throw error
        }
    }
}
