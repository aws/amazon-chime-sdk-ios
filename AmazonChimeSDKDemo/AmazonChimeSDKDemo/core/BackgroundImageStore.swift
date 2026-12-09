//
//  BackgroundImageStore.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation

/// The background images you upload: JPEG files `1.jpg`, `2.jpg`, ... in one directory, oldest first.
/// An image that cannot be written is kept in memory until the app quits.
final class BackgroundImageStore {
    private let directory: URL
    private var unsaved: [String: Data] = [:]

    init(directory: URL) {
        self.directory = directory
    }

    static var appDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BackgroundImages", isDirectory: true)
    }

    /// Oldest first.
    var names: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(files).union(unsaved.keys)
            .compactMap { name in Self.number(name).map { (name, $0) } }
            .sorted { $0.1 < $1.1 }
            .map { $0.0 }
    }

    func data(_ name: String) -> Data? {
        guard Self.number(name) != nil else { return nil }
        return unsaved[name] ?? (try? Data(contentsOf: directory.appendingPathComponent(name)))
    }

    /// Adds `jpeg` as the newest image; `saved` is false when it is only kept in memory.
    func add(_ jpeg: Data) -> (name: String, saved: Bool) {
        let name = "\((names.compactMap(Self.number).max() ?? 0) + 1).jpg"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try jpeg.write(to: directory.appendingPathComponent(name), options: .atomic)
            return (name, true)
        } catch {
            unsaved[name] = jpeg
            return (name, false)
        }
    }

    func delete(_ name: String) {
        guard Self.number(name) != nil else { return }
        unsaved.removeValue(forKey: name)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    /// `name` while that image is in the store, else "" (the beach sample).
    func selection(_ name: String) -> String {
        names.contains(name) ? name : ""
    }

    /// The size an upload is saved at: the longest side at most 1280 px, never larger than the original.
    static func scaledSize(_ size: CGSize) -> CGSize {
        let longest = max(size.width, size.height)
        let scale = longest > 1280 ? 1280 / longest : 1
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    private static func number(_ name: String) -> Int? {
        guard name.hasSuffix(".jpg"), let number = Int(name.dropLast(4)), number > 0, "\(number).jpg" == name else {
            return nil
        }
        return number
    }
}
