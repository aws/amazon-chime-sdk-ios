//
//  StagePolicy.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation

// Stage maths: layout, pagination, the featured speaker and speaking state, kept free of UIKit and the SDK.

enum StageLayout: String, CaseIterable {
    case speaker, gallery, spotlight
}

/// Attendee IDs in pages of `pageSize` (video and name tiles share pages).
struct Pagination {
    let pageSize: Int
    private(set) var all: [String] = []
    private(set) var pageStart = 0

    init(pageSize: Int = 25) {
        self.pageSize = pageSize
    }

    var currentPage: [String] { Array(all.dropFirst(pageStart).prefix(pageSize)) }
    var hasNextPage: Bool { pageStart + pageSize < all.count }
    var hasPreviousPage: Bool { pageStart - pageSize >= 0 }

    mutating func add(_ id: String) {
        if !all.contains(id) { all.append(id) }
    }

    mutating func remove(_ id: String) {
        removeIf { $0 == id }
    }

    mutating func removeIf(_ shouldRemove: (String) -> Bool) {
        all.removeAll(where: shouldRemove)
        while pageStart > 0 && pageStart >= all.count {
            pageStart -= pageSize
        }
        pageStart = max(0, pageStart)
    }

    mutating func nextPage() {
        if hasNextPage { pageStart += pageSize }
    }

    mutating func previousPage() {
        if hasPreviousPage { pageStart -= pageSize }
    }
}

/// What the stage knows about one moment of the meeting.
struct StageFacts {
    /// Attendees (not content shares) in join order.
    var present: [String]
    var localAttendeeId: String
    /// Attendee IDs with a bound, running video tile (remote cameras, content `...#content`, and yours).
    var videoAttendees: Set<String>
    var localVideoOn: Bool
    var selfViewHidden: Bool
    var videoOnly: Bool
    var pinned: String?
    var layout: StageLayout
    var featuredSpeaker: String
    /// Every remote attendee with a video source (subscribed or not); keeps their page position.
    var remoteVideoSources: Set<String>
}

enum StageArrangement: Equatable {
    /// Only the featured tile (Spotlight, or nothing else to show).
    case alone
    /// Featured fills the stage; your tile floats bottom-right.
    case pip
    /// Featured large, the rest beside / below it.
    case featured
    /// Everyone the same size.
    case grid(cols: Int, rows: Int)
}

enum StageItemKind: Equatable { case video, avatar }

struct StageItem: Equatable {
    let attendeeId: String
    let kind: StageItemKind
}

struct StagePlan: Equatable {
    /// Display order: video tiles (page order, yours last), then name tiles in join order.
    var items: [StageItem]
    var featured: String?
    var arrangement: StageArrangement
    var showEmptyState: Bool
    var phoneCols: Int
    var hasPreviousPage: Bool
    var hasNextPage: Bool
    /// Remote attendees with video on the current page (subscribe only to these).
    var subscribedVideo: [String]

    static let empty = StagePlan(items: [], featured: nil, arrangement: .grid(cols: 1, rows: 1), showEmptyState: true,
                                 phoneCols: 1, hasPreviousPage: false, hasNextPage: false, subscribedVideo: [])
}

enum StagePolicy {
    static func isLocal(_ attendeeId: String, _ facts: StageFacts) -> Bool {
        AttendeeLook.baseAttendeeId(attendeeId) == facts.localAttendeeId
    }

    private static func hasVideo(_ attendeeId: String, _ facts: StageFacts) -> Bool {
        attendeeId == facts.localAttendeeId ? facts.localVideoOn : facts.remoteVideoSources.contains(attendeeId)
    }

    /// People shown as name (avatar) tiles: present, no video, not you with self view hidden; none with video-only.
    static func nameTileAttendees(_ facts: StageFacts) -> [String] {
        if facts.videoOnly { return [] }
        return facts.present.filter { id in
            !hasVideo(id, facts) && !(facts.selfViewHidden && id == facts.localAttendeeId)
        }
    }

    /// Updates pagination membership, then plans the stage.
    static func plan(_ facts: StageFacts, pagination: inout Pagination) -> StagePlan {
        let nameTiles = nameTileAttendees(facts)
        let nameSet = Set(nameTiles)
        for id in facts.remoteVideoSources.sorted() where !pagination.all.contains(id) {
            pagination.add(id)
        }
        if facts.localVideoOn { pagination.add(facts.localAttendeeId) }
        for id in facts.videoAttendees where isLocal(id, facts) {
            pagination.add(id)
        }
        for id in nameTiles { pagination.add(id) }
        pagination.removeIf { id in
            let presentNameTile = nameSet.contains(id)
            let remoteVideo = facts.remoteVideoSources.contains(id)
            let localVideo = (id == facts.localAttendeeId && facts.localVideoOn)
                || (id != facts.localAttendeeId && isLocal(id, facts) && facts.videoAttendees.contains(id))
            return !presentNameTile && !remoteVideo && !localVideo
        }
        let page = pagination.currentPage
        let hiddenSelf = facts.selfViewHidden || !facts.localVideoOn
        var videoItems: [StageItem] = []
        var localVideoItem: StageItem?
        for id in page where !nameSet.contains(id) {
            if id == facts.localAttendeeId {
                if !hiddenSelf && facts.videoAttendees.contains(id) { localVideoItem = StageItem(attendeeId: id, kind: .video) }
            } else if facts.videoAttendees.contains(id) {
                videoItems.append(StageItem(attendeeId: id, kind: .video))
            }
        }
        // Content first, so it leads the side column when something else is featured.
        videoItems.sort { AttendeeLook.isContent(attendeeId: $0.attendeeId) && !AttendeeLook.isContent(attendeeId: $1.attendeeId) }
        if let local = localVideoItem { videoItems.append(local) }
        let avatarItems = facts.present.filter { page.contains($0) && nameSet.contains($0) }
            .map { StageItem(attendeeId: $0, kind: .avatar) }
        let items = videoItems + avatarItems

        let featured = chooseFeatured(facts, items: items)
        let visible = items.count
        let localSide = items.contains { $0.attendeeId == facts.localAttendeeId && $0.attendeeId != featured }
        let grid = stageGrid(visible: visible, featured: featured != nil, layout: facts.layout,
                             onlySideTileIsYours: localSide)
        let othersPresent = facts.present.contains { $0 != facts.localAttendeeId }
        // Others are here but filtered out ("Show only people with video"): keep your tile in the corner.
        let onlyYours = visible == 1 && featured == nil && localSide && othersPresent
        var arrangement = grid.arrangement
        if onlyYours { arrangement = .pip }
        let subscribed = page.filter { !nameSet.contains($0) && $0 != facts.localAttendeeId && facts.remoteVideoSources.contains($0) }
        return StagePlan(items: items, featured: featured, arrangement: arrangement,
                         showEmptyState: visible == 0 || onlyYours, phoneCols: grid.phoneCols,
                         hasPreviousPage: pagination.hasPreviousPage, hasNextPage: pagination.hasNextPage,
                         subscribedVideo: subscribed)
    }

    /// Content share, then pinned, then (outside Gallery) the speaker; never your own camera tile.
    static func chooseFeatured(_ facts: StageFacts, items: [StageItem]) -> String? {
        let onStage = Set(items.map { $0.attendeeId })
        var content: String?
        for item in items where item.kind == .video && AttendeeLook.isContent(attendeeId: item.attendeeId) {
            content = item.attendeeId
            break
        }
        if let content = content { return content }
        if let pinned = facts.pinned, pinned != facts.localAttendeeId,
           items.contains(where: { $0.attendeeId == pinned && $0.kind == .video }) {
            return pinned
        }
        if facts.layout == .gallery { return nil }
        let speaker = speakerToFeature(facts)
        if !speaker.isEmpty, onStage.contains(speaker), speaker != facts.localAttendeeId {
            return speaker
        }
        return nil
    }

    static func speakerToFeature(_ facts: StageFacts) -> String {
        if facts.present.contains(facts.featuredSpeaker) { return facts.featuredSpeaker }
        return facts.present.first { $0 != facts.localAttendeeId } ?? ""
    }

    static func stageGrid(visible: Int, featured: Bool, layout: StageLayout, onlySideTileIsYours: Bool)
        -> (arrangement: StageArrangement, phoneCols: Int) {
        let alone = featured && (layout == .spotlight || visible == 1)
        let pip = featured && !alone && visible == 2 && onlySideTileIsYours
        let phoneCols = min(2, max(1, visible))
        if alone { return (.alone, phoneCols) }
        if pip { return (.pip, phoneCols) }
        if featured { return (.featured, phoneCols) }
        let cols = max(1, Int(ceil(Double(visible).squareRoot())))
        let rows = max(1, Int(ceil(Double(visible) / Double(cols))))
        return (.grid(cols: cols, rows: rows), phoneCols)
    }
}

/// Featured speaker with a 2 s hold: the first loudest is featured at once, a new one only after
/// holding the floor.
final class FeaturedSpeakerTracker {
    static let holdMs: Int64 = 2000
    private(set) var featured = ""
    private var candidate = ""
    private var candidateSinceMs: Int64 = 0

    /// Returns true when the featured speaker changed. Call again from a timer to promote a candidate.
    @discardableResult
    func update(loudest: String?, nowMs: Int64) -> Bool {
        guard let loudest = loudest, !loudest.isEmpty else { return tick(nowMs: nowMs) }
        if loudest == featured {
            candidate = ""
            return false
        }
        if featured.isEmpty {
            featured = loudest
            candidate = ""
            return true
        }
        if loudest != candidate {
            candidate = loudest
            candidateSinceMs = nowMs
            return false
        }
        return tick(nowMs: nowMs)
    }

    @discardableResult
    func tick(nowMs: Int64) -> Bool {
        if !candidate.isEmpty && nowMs - candidateSinceMs >= Self.holdMs {
            featured = candidate
            candidate = ""
            return true
        }
        return false
    }
}

/// "Speaking" = above the threshold, and for 800 ms after dropping below it.
final class SpeakingTracker {
    static let hangMs: Int64 = 800
    private var lastLoudMs: [String: Int64] = [:]
    private var loud = Set<String>()

    /// `level` 0...1 (the SDK's 5 volume steps mapped by `levelFraction`). The SDK reports a level only
    /// when it changes, so a steady level stays in effect until the next report.
    func update(attendeeId: String, level: Double, nowMs: Int64) {
        if level > 0.2 {
            loud.insert(attendeeId)
            lastLoudMs[attendeeId] = nowMs
        } else if loud.remove(attendeeId) != nil {
            lastLoudMs[attendeeId] = nowMs
        }
    }

    func speaking(nowMs: Int64) -> Set<String> {
        loud.union(lastLoudMs.filter { nowMs - $0.value <= Self.hangMs }.keys)
    }

    func remove(_ attendeeId: String) {
        lastLoudMs.removeValue(forKey: attendeeId)
        loud.remove(attendeeId)
    }
}

/// The tile menu's Video resolution for one remote camera video.
enum TileVideoResolution: CaseIterable {
    case low, medium, high

    var label: String {
        switch self {
        case .low: return Str.low
        case .medium: return Str.medium
        case .high: return Str.high
        }
    }
}

/// The tile menu's Video priority for one remote camera video; raw values are the SDK's `VideoPriority`.
enum TileVideoPriority: Int, CaseIterable {
    case lowest = 0, low = 10, medium = 20, high = 30, highest = 40

    var label: String {
        switch self {
        case .lowest: return Str.lowest
        case .low: return Str.low
        case .medium: return Str.medium
        case .high: return Str.high
        case .highest: return Str.highest
        }
    }
}

struct TileSubscription: Equatable {
    var resolution: TileVideoResolution
    var priority: TileVideoPriority
}

/// The Video resolution and Video priority you chose per remote camera video; videos without a choice,
/// and content, keep the stage's subscription: high resolution, highest priority when featured, pinned
/// or content, high otherwise.
struct TileVideoChoices {
    private var resolutions: [String: TileVideoResolution] = [:]
    private var priorities: [String: TileVideoPriority] = [:]

    mutating func choose(_ resolution: TileVideoResolution, for attendeeId: String) {
        resolutions[attendeeId] = resolution
    }

    mutating func choose(_ priority: TileVideoPriority, for attendeeId: String) {
        priorities[attendeeId] = priority
    }

    func subscription(_ attendeeId: String, featured: String?, pinned: String?) -> TileSubscription {
        let content = AttendeeLook.isContent(attendeeId: attendeeId)
        let stagePriority: TileVideoPriority = attendeeId == featured || attendeeId == pinned || content ? .highest : .high
        guard !content else { return TileSubscription(resolution: .high, priority: stagePriority) }
        return TileSubscription(resolution: resolutions[attendeeId] ?? .high, priority: priorities[attendeeId] ?? stagePriority)
    }
}

enum MeetingClock {
    /// `m:ss`, minutes unbounded (`0:04`, `75:12`).
    static func format(seconds: Int) -> String {
        let s = max(0, seconds)
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    /// Fill fraction for the SDK's volume steps (-1 muted, 0 not speaking, 1 low, 2 medium, 3 high).
    static func levelFraction(volumeRawValue: Int) -> Double {
        switch volumeRawValue {
        case 1: return 0.4
        case 2: return 0.7
        case 3: return 1.0
        default: return 0
        }
    }

    /// Device-page input level from an `AVAudioRecorder` peak power in dBFS, on a log scale:
    /// `(ln 0.01 - ln peak) / ln 0.01 * 100`, clamped.
    static func levelPercent(peakDb: Double) -> Double {
        let peak = max(0.01, min(1, pow(10, peakDb / 20)))
        let percent = (log(0.01) - log(peak)) / log(0.01) * 100
        return max(0, min(100, percent))
    }
}
