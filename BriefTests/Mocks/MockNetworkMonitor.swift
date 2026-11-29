//
//  MockNetworkMonitor.swift
//  BriefTests
//
//  MainActor mock implementation of NetworkMonitorProtocol with controllable transitions.
//

import Foundation
@testable import Brief

final class MockNetworkMonitor: NetworkMonitorProtocol {
    var currentStatus: NetworkStatus
    private var continuations: [UUID: AsyncStream<NetworkStatus>.Continuation] = [:]

    init(initialStatus: NetworkStatus = .online) {
        self.currentStatus = initialStatus
    }

    func statusUpdates() -> AsyncStream<NetworkStatus> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            continuations[id] = continuation
            continuation.yield(currentStatus)
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.continuations.removeValue(forKey: id)
                }
            }
        }
    }

    func setStatus(_ status: NetworkStatus) {
        currentStatus = status
        for continuation in continuations.values {
            continuation.yield(status)
        }
    }
}
