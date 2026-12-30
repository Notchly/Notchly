//
//  NetworkStatusManager.swift
//  Notchly
//
//  Created by n0xbyte on 20.07.2026.
//

import Combine
import CoreWLAN
import Foundation
import Network

enum NetworkStatusKind: Equatable, Sendable {
    case wifiConnected
    case personalHotspot
    case internetRestored
    case noInternet
    case disconnected
    case wifiOff
}

struct NetworkStatusEvent: Equatable, Sendable {
    let kind: NetworkStatusKind
    let networkName: String?
}

enum NetworkConnectionState: Equatable, Sendable {
    case unknown
    case wifiOff
    case disconnected
    case connected(networkName: String?, isPersonalHotspot: Bool, hasInternet: Bool)
}

private struct NetworkPathSnapshot: Equatable, Sendable {
    let isSatisfied: Bool
    let usesWiFi: Bool
    let isExpensive: Bool

    nonisolated init(_ path: NWPath) {
        isSatisfied = path.status == .satisfied
        usesWiFi = path.usesInterfaceType(.wifi)
        isExpensive = path.isExpensive
    }
}

@MainActor
final class NetworkStatusManager: NSObject, ObservableObject {
    @Published private(set) var eventID = 0
    @Published private(set) var currentEvent: NetworkStatusEvent?

    private let wifiClient = CWWiFiClient.shared()
    private let monitorQueue = DispatchQueue(
        label: "xyz.notchly.network-path-monitor",
        qos: .utility
    )

    private var pathMonitor: NWPathMonitor?
    private var latestPath: NetworkPathSnapshot?
    private var currentState = NetworkConnectionState.unknown
    private var refreshTask: Task<Void, Never>?

    func start() {
        guard pathMonitor == nil else { return }

        let monitor = NWPathMonitor()
        pathMonitor = monitor
        wifiClient.delegate = self
        startMonitoringWiFiEvents()

        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            let snapshot = NetworkPathSnapshot(path)
            Task { @MainActor [weak self, weak monitor] in
                guard let self, let monitor, self.pathMonitor === monitor,
                      self.latestPath != snapshot else { return }
                self.latestPath = snapshot
                self.scheduleRefresh()
            }
        }
        monitor.start(queue: monitorQueue)
    }

    func stop() {
        guard let pathMonitor else { return }
        pathMonitor.cancel()
        self.pathMonitor = nil
        refreshTask?.cancel()
        refreshTask = nil
        latestPath = nil
        currentState = .unknown
        currentEvent = nil
        try? wifiClient.stopMonitoringAllEvents()
        wifiClient.delegate = nil
    }

    private func startMonitoringWiFiEvents() {
        let eventTypes: [CWEventType] = [
            .powerDidChange,
            .ssidDidChange,
            .linkDidChange,
            .modeDidChange
        ]

        for eventType in eventTypes {
            try? wifiClient.startMonitoringEvent(with: eventType)
        }
    }

    private func scheduleRefresh() {
        guard let latestPath else { return }

        // A path change supersedes the debounce, in-flight probe and health
        // check together. A disconnected interface sleeps until the next event.
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            var delay: Duration = .milliseconds(280)
            while !Task.isCancelled {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, self != nil else { return }
                let state = await Self.resolveCurrentState(path: latestPath)
                guard !Task.isCancelled else { return }
                self?.publish(state)
                guard latestPath.isSatisfied, let interval = state.healthCheckInterval else { return }
                delay = interval
            }
        }
    }

    @concurrent
    private static func resolveCurrentState(path: NetworkPathSnapshot) async -> NetworkConnectionState {
        guard let interface = CWWiFiClient.shared().interface(), interface.powerOn() else {
            return .wifiOff
        }

        let name = interface.ssid()?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(name?.isEmpty ?? true) || interface.interfaceMode() == .station || path.usesWiFi else {
            return .disconnected
        }

        var online = false
        if path.isSatisfied && !Task.isCancelled {
            online = await probeInternetConnection()
            if !online && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(650))
                if !Task.isCancelled { online = await probeInternetConnection() }
            }
        }
        return .connected(
            networkName: name,
            isPersonalHotspot: path.usesWiFi && path.isExpensive,
            hasInternet: online
        )
    }

    private func publish(_ nextState: NetworkConnectionState) {
        let event = nextState.event(after: currentState)
        currentState = nextState
        guard let event else { return }
        currentEvent = event
        eventID += 1
    }

    private nonisolated static func probeInternetConnection() async -> Bool {
        // The deadline covers DNS as well as TCP. Ending the stream on task
        // cancellation also tears down the connection without blocking a thread.
        let connection = NWConnection(host: "www.apple.com", port: .https, using: .tcp)
        let (results, continuation) = AsyncStream<Bool>.makeStream()
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: continuation.yield(true)
            case .failed, .cancelled: continuation.finish()
            default: break
            }
        }
        connection.start(queue: .global(qos: .utility))
        let timeout = Task {
            try await Task.sleep(for: .seconds(3))
            continuation.finish()
        }
        defer {
            timeout.cancel()
            connection.cancel()
            continuation.finish()
        }
        for await result in results { return result }
        return false
    }

    nonisolated private func requestRefreshFromWiFiEvent() {
        Task { @MainActor [weak self] in
            self?.scheduleRefresh()
        }
    }
}

extension NetworkConnectionState {
    var healthCheckInterval: Duration? {
        guard isConnected else { return nil }
        return isConnectedWithoutInternet ? .seconds(20) : .seconds(60)
    }

    func event(after previousState: Self) -> NetworkStatusEvent? {
        guard previousState != .unknown, previousState != self else { return nil }
        switch self {
        case .unknown:
            return nil
        case .wifiOff:
            return NetworkStatusEvent(kind: .wifiOff, networkName: nil)
        case .disconnected:
            return NetworkStatusEvent(kind: .disconnected, networkName: nil)
        case let .connected(networkName, isPersonalHotspot, hasInternet):
            if !hasInternet {
                guard !previousState.isConnectedWithoutInternet else { return nil }
                return NetworkStatusEvent(kind: .noInternet, networkName: networkName)
            }
            if previousState.isConnectedWithoutInternet {
                return NetworkStatusEvent(kind: .internetRestored, networkName: networkName)
            }
            if case let .connected(_, previousHotspot, _) = previousState,
               previousHotspot == isPersonalHotspot {
                return nil
            }
            return NetworkStatusEvent(
                kind: isPersonalHotspot ? .personalHotspot : .wifiConnected,
                networkName: networkName
            )
        }
    }

    private var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    private var isConnectedWithoutInternet: Bool {
        if case let .connected(_, _, hasInternet) = self {
            return !hasInternet
        }
        return false
    }
}

extension NetworkStatusManager: CWEventDelegate {
    nonisolated func powerStateDidChangeForWiFiInterface(withName interfaceName: String) {
        requestRefreshFromWiFiEvent()
    }

    nonisolated func ssidDidChangeForWiFiInterface(withName interfaceName: String) {
        requestRefreshFromWiFiEvent()
    }

    nonisolated func linkDidChangeForWiFiInterface(withName interfaceName: String) {
        requestRefreshFromWiFiEvent()
    }

    nonisolated func modeDidChangeForWiFiInterface(withName interfaceName: String) {
        requestRefreshFromWiFiEvent()
    }
}
