//
//  DataMessages.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation

/// Topics, payloads and lifetimes are a wire format other meeting clients read; do not change them.
enum DemoTopics {
    static let chat = "chat"
    static let reaction = "reaction"
    static let chatLifetimeMs: Int32 = 300_000
    static let reactionLifetimeMs: Int32 = 10_000
}

struct ReactionEmoji {
    let emoji: String
    let name: String

    /// The reaction menu, in order.
    static let all: [ReactionEmoji] = [
        ReactionEmoji(emoji: "👍", name: "Thumbs up"),
        ReactionEmoji(emoji: "👏", name: "Clap"),
        ReactionEmoji(emoji: "❤️", name: "Heart"),
        ReactionEmoji(emoji: "😂", name: "Laugh"),
        ReactionEmoji(emoji: "😮", name: "Surprised"),
        ReactionEmoji(emoji: "🎉", name: "Celebrate"),
    ]
}

/// `{"kind":"emoji","value":"👍"}` or `{"kind":"hand","raised":true}` on topic `reaction`.
enum ReactionMessage: Equatable {
    case emoji(String)
    case hand(raised: Bool)

    /// Keys in the order other clients write them.
    var json: String {
        switch self {
        case let .emoji(value):
            return "{\"kind\":\"emoji\",\"value\":\(DemoApi.jsonString(value))}"
        case let .hand(raised):
            return "{\"kind\":\"hand\",\"raised\":\(raised ? "true" : "false")}"
        }
    }

    /// nil for malformed payloads and for emoji outside the menu (they are dropped).
    static func decode(_ data: Data) -> ReactionMessage? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = object["kind"] as? String else {
            return nil
        }
        switch kind {
        case "hand":
            let raised = (object["raised"] as? Bool) ?? ((object["raised"] as? NSNumber)?.boolValue ?? false)
            return .hand(raised: raised)
        case "emoji":
            guard let value = object["value"] as? String, ReactionEmoji.all.contains(where: { $0.emoji == value }) else {
                return nil
            }
            return .emoji(value)
        default:
            return nil
        }
    }
}

/// Chat de-duplication: by `senderAttendeeId/timestampMs`, plus suppression of a redelivered copy
/// of your own message (already rendered locally at send time).
final class ChatDeduper {
    /// In arrival order, with the local arrival time: the sender's timestamp only names the message.
    private var delivered: [(id: String, receivedMs: Int64)] = []
    private var deliveredIds = Set<String>()
    private var ownMessages: [(text: String, sentAtMs: Int64)] = []

    func recordOwn(_ text: String, nowMs: Int64) {
        ownMessages.append((text, nowMs))
    }

    /// true when the message should be shown.
    func accept(senderAttendeeId: String, timestampMs: Int64, text: String, isSelf: Bool, nowMs: Int64) -> Bool {
        let id = "\(senderAttendeeId)/\(timestampMs)"
        if deliveredIds.contains(id) {
            return false
        }
        let oldest = nowMs - Int64(DemoTopics.chatLifetimeMs)
        while let first = delivered.first, first.receivedMs < oldest {
            deliveredIds.remove(first.id)
            delivered.removeFirst()
        }
        delivered.append((id, nowMs))
        deliveredIds.insert(id)
        if isSelf {
            let oldestOwn = nowMs - Int64(DemoTopics.chatLifetimeMs)
            ownMessages.removeAll { $0.sentAtMs < oldestOwn }
            if let index = ownMessages.firstIndex(where: { $0.text == text }) {
                ownMessages.remove(at: index)
                return false
            }
        }
        return true
    }
}

/// Chat formatting: `code`, http(s) links, **bold**, *italic* / _italic_
/// (intraword `_` stays literal) and line breaks. Produces styled spans; nothing is parsed as markup
/// beyond these.
enum ChatMarkup {
    struct Span: Equatable {
        var text: String
        var bold = false
        var italic = false
        var code = false
        var link: String?
    }

    private static let wordChars = "A-Za-z0-9_\\u00C0-\\u024F"
    private static let literalRegex = try? NSRegularExpression(
        pattern: "(`[^`\\n]+`)|(https?://[^\\s<>()]+[^\\s<>().,;:!?'\"*_])")
    private static let inlineRegex = try? NSRegularExpression(
        pattern: "(\\*\\*.+?\\*\\*(?!\\*))|(^|[^\(wordChars)])(\\*[^*\\n]+\\*|_[^_\\n]+_)(?![\(wordChars)])")
    private static let placeholderRegex = try? NSRegularExpression(pattern: "\u{E000}(\\d+)\u{E001}")

    private struct Literal {
        let isCode: Bool
        let text: String
    }

    static func parse(_ text: String) -> [Span] {
        var out: [Span] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            if index > 0 {
                out.append(Span(text: "\n"))
            }
            appendLine(line, &out)
        }
        return merged(out)
    }

    private static func appendLine(_ line: String, _ out: inout [Span]) {
        let cleaned = line.replacingOccurrences(of: "\u{E000}", with: "").replacingOccurrences(of: "\u{E001}", with: "")
        let ns = cleaned as NSString
        var literals: [Literal] = []
        var masked = ""
        var last = 0
        for match in literalRegex?.matches(in: cleaned, range: NSRange(location: 0, length: ns.length)) ?? [] {
            masked += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            if match.range(at: 1).location != NSNotFound {
                let code = ns.substring(with: match.range(at: 1))
                literals.append(Literal(isCode: true, text: String(code.dropFirst().dropLast())))
            } else {
                literals.append(Literal(isCode: false, text: ns.substring(with: match.range(at: 2))))
            }
            masked += "\u{E000}\(literals.count - 1)\u{E001}"
            last = match.range.location + match.range.length
        }
        masked += ns.substring(from: last)
        appendInline(masked, literals, bold: false, italic: false, &out)
    }

    private static func appendInline(_ text: String, _ literals: [Literal], bold: Bool, italic: Bool, _ out: inout [Span]) {
        let ns = text as NSString
        var last = 0
        for match in inlineRegex?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? [] {
            let prefix = match.range(at: 2)
            let start = match.range.location + (prefix.location == NSNotFound ? 0 : prefix.length)
            appendLiterals(ns.substring(with: NSRange(location: last, length: start - last)), literals, bold, italic, &out)
            if match.range(at: 1).location != NSNotFound {
                let inner = ns.substring(with: match.range(at: 1))
                appendInline(String(inner.dropFirst(2).dropLast(2)), literals, bold: true, italic: italic, &out)
            } else {
                let inner = ns.substring(with: match.range(at: 3))
                appendInline(String(inner.dropFirst().dropLast()), literals, bold: bold, italic: true, &out)
            }
            last = match.range.location + match.range.length
        }
        appendLiterals(ns.substring(from: last), literals, bold, italic, &out)
    }

    private static func appendLiterals(_ text: String, _ literals: [Literal], _ bold: Bool, _ italic: Bool,
                                       _ out: inout [Span]) {
        let ns = text as NSString
        var last = 0
        for match in placeholderRegex?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? [] {
            let plain = ns.substring(with: NSRange(location: last, length: match.range.location - last))
            if !plain.isEmpty {
                out.append(Span(text: plain, bold: bold, italic: italic))
            }
            if let index = Int(ns.substring(with: match.range(at: 1))), index < literals.count {
                let literal = literals[index]
                out.append(literal.isCode
                    ? Span(text: literal.text, bold: bold, italic: italic, code: true)
                    : Span(text: literal.text, bold: bold, italic: italic, link: literal.text))
            }
            last = match.range.location + match.range.length
        }
        let rest = ns.substring(from: last)
        if !rest.isEmpty {
            out.append(Span(text: rest, bold: bold, italic: italic))
        }
    }

    private static func merged(_ spans: [Span]) -> [Span] {
        var out: [Span] = []
        for span in spans {
            if var previous = out.last, previous.bold == span.bold, previous.italic == span.italic,
               !previous.code, !span.code, previous.link == nil, span.link == nil {
                previous.text += span.text
                out[out.count - 1] = previous
            } else {
                out.append(span)
            }
        }
        return out
    }
}

/// Names and colours derived from attendee data.
enum AttendeeLook {
    /// The demo server sets ExternalUserId to `<id>#<name>`; content shares add `#content`.
    static func displayName(externalUserId: String) -> String {
        var parts = externalUserId.components(separatedBy: "#")
        if parts.count > 1, parts.last == "content" {
            parts.removeLast()
        }
        return parts.last ?? externalUserId
    }

    static func isContent(attendeeId: String) -> Bool {
        attendeeId.hasSuffix("#content")
    }

    /// The meeting already has as many content shares as it allows, not counting yours.
    static func contentSharesFull(attendeeIds: [String], isSelf: (String) -> Bool) -> Bool {
        attendeeIds.filter { isContent(attendeeId: $0) && !isSelf($0) }.count >= ContentShareLimit.maxShares
    }

    static func baseAttendeeId(_ attendeeId: String) -> String {
        attendeeId.components(separatedBy: "#").first ?? attendeeId
    }

    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace })
        guard let first = words.first?.first else { return "?" }
        let last = words.count > 1 ? words.last?.first.map { String($0) } ?? "" : ""
        return (String(first) + last).uppercased()
    }

    /// `hash = (hash * 31 + charCode) >>> 0` over the attendee ID.
    static func hash(_ attendeeId: String) -> UInt32 {
        var hash: UInt32 = 0
        for unit in attendeeId.utf16 {
            hash = hash &* 31 &+ UInt32(unit)
        }
        return hash
    }

    static func hue(_ attendeeId: String) -> Int { Int(hash(attendeeId) % 360) }

    /// Captions / transcript speaker colour index (`--speaker-0..7`).
    static func speakerColorIndex(_ attendeeId: String) -> Int { Int(hash(attendeeId) % 8) }
}
