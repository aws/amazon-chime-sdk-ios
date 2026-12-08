//
//  ConnectionCheckProtocol.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation

// The pure parts of the device-page connection check:
// a hand-rolled protobuf for the signaling JOIN / JOIN_ACK / LEAVE frames, the STUN binding
// request, TURN URI parsing and the status classification. Verified against the live backend
// with `tools/conncheck_proto.py`.

/// Varint and length-delimited fields only, which is all these frames need.
struct ProtoWriter {
    private(set) var data = Data()

    mutating func varint(_ value: UInt64) {
        var v = value
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            data.append(byte)
        } while v != 0
    }

    mutating func field(_ number: UInt64, varint value: UInt64) {
        varint(number << 3 | 0)
        varint(value)
    }

    mutating func field(_ number: UInt64, bytes value: Data) {
        varint(number << 3 | 2)
        varint(UInt64(value.count))
        data.append(value)
    }

    mutating func field(_ number: UInt64, string value: String) {
        field(number, bytes: Data(value.utf8))
    }
}

enum ProtoField: Equatable {
    case varint(UInt64)
    case bytes(Data)
    case fixed(Data)
}

enum ProtoReader {
    /// Fields in wire order; nil on malformed input.
    static func parse(_ data: Data) -> [(UInt64, ProtoField)]? {
        let bytes = [UInt8](data)
        var index = 0
        var out: [(UInt64, ProtoField)] = []
        func readVarint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while index < bytes.count {
                let byte = bytes[index]
                index += 1
                if shift < 64 { result |= UInt64(byte & 0x7F) << shift }
                if byte < 0x80 { return result }
                shift += 7
            }
            return nil
        }
        while index < bytes.count {
            guard let key = readVarint() else { return nil }
            let number = key >> 3
            switch key & 7 {
            case 0:
                guard let value = readVarint() else { return nil }
                out.append((number, .varint(value)))
            case 2:
                guard let length = readVarint(), length <= UInt64(bytes.count - index) else { return nil }
                let end = index + Int(length)
                out.append((number, .bytes(Data(bytes[index ..< end]))))
                index = end
            case 1:
                guard index + 8 <= bytes.count else { return nil }
                out.append((number, .fixed(Data(bytes[index ..< index + 8]))))
                index += 8
            case 5:
                guard index + 4 <= bytes.count else { return nil }
                out.append((number, .fixed(Data(bytes[index ..< index + 4]))))
                index += 4
            default:
                return nil
            }
        }
        return out
    }
}

struct TurnCredentials: Equatable {
    var username: String
    var password: String
    var ttl: UInt64
    var uris: [String]
}

enum SignalFrames {
    static let clientPrefix: UInt8 = 0x05
    static let typeJoin: UInt64 = 1
    static let typeJoinAck: UInt64 = 2
    static let typeLeave: UInt64 = 9

    /// `0x05` + SdkSignalFrame{1: ts, 2: JOIN, 4: SdkJoinFrame{1: protocol 2, 3: flags 2,
    /// 4: SdkClientDetails{5: platform, 7: client source, 8: SDK version}}}. No SUBSCRIBE ever follows.
    static func join(timestampMs: UInt64, platformName: String, clientSource: String, sdkVersion: String) -> Data {
        var details = ProtoWriter()
        details.field(5, string: platformName)
        details.field(7, string: clientSource)
        details.field(8, string: sdkVersion)
        var join = ProtoWriter()
        join.field(1, varint: 2)
        join.field(3, varint: 2)
        join.field(4, bytes: details.data)
        var frame = ProtoWriter()
        frame.field(1, varint: timestampMs)
        frame.field(2, varint: typeJoin)
        frame.field(4, bytes: join.data)
        return Data([clientPrefix]) + frame.data
    }

    /// `0x05` + SdkSignalFrame{1: ts, 2: LEAVE, 11: SdkLeaveFrame{}}.
    static func leave(timestampMs: UInt64) -> Data {
        var frame = ProtoWriter()
        frame.field(1, varint: timestampMs)
        frame.field(2, varint: typeLeave)
        frame.field(11, bytes: Data())
        return Data([clientPrefix]) + frame.data
    }

    enum Received: Equatable {
        /// Not a JOIN_ACK (or not a signal frame at all): keep reading.
        case other
        /// JOIN_ACK; nil when it carries no TURN credentials.
        case joinAck(TurnCredentials?)
    }

    /// Server messages start with a 1-byte type prefix (observed `0x02`), then SdkSignalFrame.
    static func parseServerMessage(_ message: Data) -> Received {
        guard message.count > 1, let fields = ProtoReader.parse(message.dropFirst()) else { return .other }
        var type: UInt64?
        var ack: Data?
        for (number, value) in fields {
            if number == 2, case let .varint(v) = value { type = v }
            if number == 5, case let .bytes(b) = value { ack = b }
        }
        guard type == typeJoinAck else { return .other }
        guard let ackBody = ack, let ackFields = ProtoReader.parse(ackBody) else { return .joinAck(nil) }
        for (number, value) in ackFields {
            guard number == 1, case let .bytes(credentialBody) = value,
                  let credentialFields = ProtoReader.parse(credentialBody) else { continue }
            var credentials = TurnCredentials(username: "", password: "", ttl: 0, uris: [])
            for (field, fieldValue) in credentialFields {
                switch (field, fieldValue) {
                case let (1, .bytes(b)): credentials.username = String(decoding: b, as: UTF8.self)
                case let (2, .bytes(b)): credentials.password = String(decoding: b, as: UTF8.self)
                case let (3, .varint(v)): credentials.ttl = v
                case let (4, .bytes(b)): credentials.uris.append(String(decoding: b, as: UTF8.self))
                default: break
                }
            }
            return .joinAck(credentials.uris.isEmpty ? nil : credentials)
        }
        return .joinAck(nil)
    }

    /// `<SignalingUrl>?X-Chime-Control-Protocol-Version=3&X-Amzn-Chime-Send-Close-On-Error=1`.
    static func signalingUrl(_ base: String) -> URL? {
        let separator = base.contains("?") ? "&" : "?"
        return URL(string: base + separator + "X-Chime-Control-Protocol-Version=3&X-Amzn-Chime-Send-Close-On-Error=1")
    }
}

enum Stun {
    static let magicCookie: UInt32 = 0x2112_A442

    /// 20-byte Binding Request: type 0x0001, length 0, magic cookie, 12-byte transaction id.
    static func bindingRequest(transactionId: Data) -> Data {
        var data = Data([0x00, 0x01, 0x00, 0x00])
        withUnsafeBytes(of: magicCookie.bigEndian) { data.append(contentsOf: $0) }
        data.append(transactionId.prefix(12))
        return data
    }

    static func randomTransactionId() -> Data {
        Data((0 ..< 12).map { _ in UInt8.random(in: 0 ... 255) })
    }

    /// Any reply whose bytes 8..<20 echo the transaction id (success 0x0101 observed).
    static func isReply(_ data: Data, to transactionId: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 20 else { return false }
        return Array(bytes[8 ..< 20]) == [UInt8](transactionId)
    }
}

enum Transport: String { case udp, tcp }

struct TurnUri: Equatable {
    let scheme: String
    let host: String
    let port: UInt16
    let transport: Transport

    /// `turn:host:port?transport=udp`, `turns:host:443?transport=tcp`, `turn:[::1]:3478`. `turns:` or
    /// `transport=tcp` is TCP. An IPv6 host comes back without its brackets.
    static func parse(_ uri: String) -> TurnUri? {
        guard let colon = uri.firstIndex(of: ":") else { return nil }
        let scheme = String(uri[..<colon]).lowercased()
        guard scheme == "turn" || scheme == "turns" else { return nil }
        let rest = uri[uri.index(after: colon)...]
        let hostPort = rest.split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        let query = rest.split(separator: "?", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        var host = hostPort
        var port: UInt16 = scheme == "turns" ? 443 : 3478
        if hostPort.hasPrefix("[") {
            guard let close = hostPort.firstIndex(of: "]") else { return nil }
            host = String(hostPort[hostPort.index(after: hostPort.startIndex) ..< close])
            let after = hostPort[hostPort.index(after: close)...]
            if !after.isEmpty {
                guard after.hasPrefix(":"), let parsed = UInt16(after.dropFirst()) else { return nil }
                port = parsed
            }
        } else if let last = hostPort.lastIndex(of: ":"), let parsed = UInt16(hostPort[hostPort.index(after: last)...]) {
            host = String(hostPort[..<last])
            port = parsed
        }
        guard !host.isEmpty else { return nil }
        let tcp = scheme == "turns" || query.lowercased().contains("transport=tcp")
        return TurnUri(scheme: scheme, host: host, port: port, transport: tcp ? .tcp : .udp)
    }
}

struct ProbeResult: Equatable {
    let uri: String
    let transport: Transport
    let works: Bool
    let ms: Int
}

/// The check's outcome and the status line it maps to, checked in this order.
enum ConnectionCheckResult: Equatable {
    case unreachable(reason: String)
    case reached(probes: [ProbeResult])

    enum State { case checking, ready, warning }

    var udpWorks: Bool {
        if case let .reached(probes) = self { return probes.contains { $0.transport == .udp && $0.works } }
        return false
    }

    var tcpWorks: Bool {
        if case let .reached(probes) = self { return probes.contains { $0.transport == .tcp && $0.works } }
        return false
    }

    var status: (state: State, text: String) {
        switch self {
        case let .unreachable(reason):
            return (.warning, Str.connectionNoSignaling(reason))
        case .reached:
            if udpWorks { return (.ready, Str.connectionReady) }
            if tcpWorks { return (.warning, Str.connectionTcpOnly) }
            return (.warning, Str.connectionBlockedAll)
        }
    }

    /// `[DEMO] Connection check: {...}` with the per-transport first working (else first) result.
    var logLine: String {
        switch self {
        case let .unreachable(reason):
            return "[DEMO] Connection check: {\"reached\":false,\"error\":\(DemoApi.jsonString(reason))}"
        case let .reached(probes):
            var parts: [String] = []
            for transport in [Transport.udp, Transport.tcp] {
                let ofTransport = probes.filter { $0.transport == transport }
                guard let chosen = ofTransport.first(where: { $0.works }) ?? ofTransport.first else { continue }
                parts.append("\"\(transport.rawValue)\":{\"uri\":\(DemoApi.jsonString(chosen.uri)),"
                    + "\"works\":\(chosen.works),\"ms\":\(chosen.ms)}")
            }
            return "[DEMO] Connection check: {\"reached\":true,\"transports\":{\(parts.joined(separator: ","))}}"
        }
    }
}
