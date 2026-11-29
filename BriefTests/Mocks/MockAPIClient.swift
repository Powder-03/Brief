//
//  MockAPIClient.swift
//  BriefTests
//
//  MainActor mock implementation of APIClientProtocol for offline tests.
//

import Foundation
@testable import Brief

final class MockAPIClient: APIClientProtocol {
    var requestHandler: ((Endpoint) async throws -> Any)?
    var fetchDataHandler: ((URL, Int?) async throws -> (Data, HTTPURLResponse))?
    private(set) var fetchedURLs: [URL] = []

    func request<T: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> T {
        guard let handler = requestHandler,
              let value = try await handler(endpoint) as? T else {
            throw APIError.decodingError("Unstubbed MockAPIClient.request")
        }
        return value
    }

    func fetchData(from url: URL, maxBytes: Int?) async throws -> (Data, HTTPURLResponse) {
        fetchedURLs.append(url)
        if let fetchDataHandler {
            return try await fetchDataHandler(url, maxBytes)
        }
        throw APIError.networkError("Unstubbed MockAPIClient.fetchData")
    }
}
