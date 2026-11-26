//
//  ConnectionCheck.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation
import Network

/// The device page's connection check (spec 2.6, mobile-design "Connection check"): a signaling
/// WebSocket JOIN without SUBSCRIBE for the JOIN_ACK TURN URIs, then a STUN binding over UDP or a TCP
/// connect to each URI, all in parallel. Never blocks joining; cancel it before `audioVideo.start()`,
/// since the socket uses the same attendee's join token.
final class ConnectionCheck: NSObject {
    static let joinTimeout: TimeInterval = 10
    static let probeTimeout: TimeInterval = 5

    private let queue = DispatchQueue(label: "com.amazonaws.chime.demo.connection-check")
    /// Main queue only. Everything below it is touched only on `queue`.
    private var generation = 0
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var connections: [NWConnection] = []
    private var timeout: DispatchWorkItem?

    /// `completion` runs on the main queue, unless a newer `run` or `cancel` superseded this one.
    func run(signalingUrl: String, joinToken: String, sdkVersion: String, completion: @escaping (ConnectionCheckResult) -> Void) {
        cancel()
        generation += 1
        let current = generation
        let finish: (ConnectionCheckResult) -> Void = { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.generation == current else { return }
                completion(result)
            }
        }
        guard let url = SignalFrames.signalingUrl(signalingUrl) else {
            finish(.unreachable(reason: Str.reasonSignalingFailed))
            return
        }
        queue.async { [weak self] in
            self?.start(url: url, joinToken: joinToken, sdkVersion: sdkVersion, finish: finish)
        }
    }

    private func start(url: URL, joinToken: String, sdkVersion: String, finish: @escaping (ConnectionCheckResult) -> Void) {
        let session = URLSession(configuration: .ephemeral)
        let socket = session.webSocketTask(with: url, protocols: ["_aws_wt_session", joinToken])
        self.session = session
        self.socket = socket
        let answered = Flag()
        let fail: (String) -> Void = { [weak self] reason in
            self?.queue.async {
                guard !answered.isSet else { return }
                answered.isSet = true
                self?.closeSocket(socket, sendLeave: false)
                finish(.unreachable(reason: reason))
            }
        }
        let timeout = DispatchWorkItem { fail(Str.reasonNoReply) }
        self.timeout = timeout
        queue.asyncAfter(deadline: .now() + ConnectionCheck.joinTimeout, execute: timeout)
        socket.resume()
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        let join = SignalFrames.join(timestampMs: now, platformName: "ios", clientSource: "amazon-chime-sdk", sdkVersion: sdkVersion)
        socket.send(.data(join)) { error in
            if error != nil { fail(Str.reasonSignalingFailed) }
        }
        receive(socket) { [weak self] message in
            self?.queue.async {
                guard let self = self, !answered.isSet else { return }
                switch message {
                case .failure:
                    answered.isSet = true
                    timeout.cancel()
                    self.closeSocket(socket, sendLeave: false)
                    finish(.unreachable(reason: Str.reasonSignalingFailed))
                case let .success(credentials):
                    answered.isSet = true
                    timeout.cancel()
                    self.closeSocket(socket, sendLeave: true)
                    guard let credentials = credentials else {
                        finish(.unreachable(reason: Str.reasonNoTurn))
                        return
                    }
                    self.probe(credentials.uris) { probes in finish(.reached(probes: probes)) }
                }
            }
        }
    }

    /// Call on the main queue. The sockets close on the check's own queue.
    func cancel() {
        generation += 1
        queue.async { [weak self] in
            guard let self = self else { return }
            self.timeout?.cancel()
            if let socket = self.socket { self.closeSocket(socket, sendLeave: true) }
            for connection in self.connections {
                connection.cancel()
            }
            self.connections.removeAll()
        }
    }

    /// Reads binary messages until a JOIN_ACK (`.success(credentials or nil)`) or a socket failure.
    private func receive(_ socket: URLSessionWebSocketTask, _ done: @escaping (Result<TurnCredentials?, Error>) -> Void) {
        socket.receive { [weak self] result in
            switch result {
            case let .failure(error):
                done(.failure(error))
            case let .success(message):
                if case let .data(data) = message, case let .joinAck(credentials) = SignalFrames.parseServerMessage(data) {
                    done(.success(credentials))
                } else {
                    self?.receive(socket, done)
                }
            }
        }
    }

    /// Closes `target` if it is still the current socket; a superseded check's callbacks must not close its successor.
    private func closeSocket(_ target: URLSessionWebSocketTask, sendLeave: Bool) {
        guard let socket = socket, socket === target else { return }
        if sendLeave {
            let leave = SignalFrames.leave(timestampMs: UInt64(Date().timeIntervalSince1970 * 1000))
            socket.send(.data(leave)) { _ in socket.cancel(with: .normalClosure, reason: nil) }
        } else {
            socket.cancel(with: .normalClosure, reason: nil)
        }
        session?.finishTasksAndInvalidate()
        self.socket = nil
        session = nil
    }

    // MARK: Probes

    private func probe(_ uris: [String], completion: @escaping ([ProbeResult]) -> Void) {
        let targets = uris.compactMap { uri in TurnUri.parse(uri).map { (uri, $0) } }
        guard !targets.isEmpty else {
            completion([])
            return
        }
        let results = ResultList()
        let group = DispatchGroup()
        for (uri, target) in targets {
            group.enter()
            probe(uri, target) { result in
                self.queue.async {
                    results.items.append(result)
                    group.leave()
                }
            }
        }
        group.notify(queue: queue) {
            // Keep the URI order for the log.
            completion(targets.compactMap { target in results.items.first { $0.uri == target.0 } })
        }
    }

    /// UDP: STUN Binding Request, works = a reply echoing the transaction id. TCP: connect.
    private func probe(_ uri: String, _ target: TurnUri, _ done: @escaping (ProbeResult) -> Void) {
        guard let port = NWEndpoint.Port(rawValue: target.port) else {
            done(ProbeResult(uri: uri, transport: target.transport, works: false, ms: 0))
            return
        }
        let parameters: NWParameters = target.transport == .udp ? .udp : .tcp
        let connection = NWConnection(host: NWEndpoint.Host(target.host), port: port, using: parameters)
        connections.append(connection)
        let started = Date()
        let finished = Flag()
        let complete: (Bool) -> Void = { works in
            self.queue.async {
                guard !finished.isSet else { return }
                finished.isSet = true
                connection.cancel()
                done(ProbeResult(uri: uri, transport: target.transport, works: works,
                                 ms: Int(Date().timeIntervalSince(started) * 1000)))
            }
        }
        queue.asyncAfter(deadline: .now() + ConnectionCheck.probeTimeout) { complete(false) }
        let transactionId = Stun.randomTransactionId()
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if target.transport == .tcp {
                    complete(true)
                    return
                }
                connection.send(content: Stun.bindingRequest(transactionId: transactionId),
                                completion: .contentProcessed { error in if error != nil { complete(false) } })
                connection.receiveMessage { data, _, _, error in
                    if let data = data, error == nil, Stun.isReply(data, to: transactionId) {
                        complete(true)
                    } else {
                        complete(false)
                    }
                }
            case .failed, .cancelled:
                complete(false)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }
}

/// Mutable state shared by the check's callbacks (all run on its serial queue).
private final class Flag {
    var isSet = false
}

private final class ResultList {
    var items: [ProbeResult] = []
}
