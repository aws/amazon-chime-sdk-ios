//
//  DemoApi.swift
//  AmazonChimeSDKDemo
//
//  Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
//  SPDX-License-Identifier: Apache-2.0
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Settings > General > Override join info: a join from outside the demo server, as the server's join
/// response (`{"JoinInfo": {"Meeting": ..., "Attendee": ...}}`) or its `JoinInfo` alone, where Meeting is a
/// GetMeeting response and Attendee a CreateAttendee response.
enum JoinInfoOverride {
    /// nil when the field is empty.
    static func parse(_ text: String) -> Result<JoinMeetingResponse, JoinInfoOverrideError>? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let data = Data(trimmed.utf8)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(JoinInfoOverrideError(Str.joinInfoNotJson))
        }
        do {
            if object["JoinInfo"] != nil {
                return .success(try JSONDecoder().decode(JoinMeetingResponse.self, from: data))
            }
            return .success(JoinMeetingResponse(joinInfo: try JSONDecoder().decode(CreateJoinInfo.self, from: data)))
        } catch let DecodingError.keyNotFound(key, context) {
            return .failure(JoinInfoOverrideError(Str.joinInfoMissing(path(context.codingPath + [key]))))
        } catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
            return .failure(JoinInfoOverrideError(Str.joinInfoWrongType(path(context.codingPath))))
        } catch {
            return .failure(JoinInfoOverrideError(Str.joinInfoNotJson))
        }
    }

    /// The meeting title and your name the meeting screen shows.
    static func meetingTitle(_ response: JoinMeetingResponse) -> String {
        let meeting = response.joinInfo.meeting.meeting
        return meeting.externalMeetingId ?? meeting.meetingId
    }

    static func name(_ response: JoinMeetingResponse) -> String {
        AttendeeLook.displayName(externalUserId: response.joinInfo.attendee.attendee.externalUserId)
    }

    private static func path(_ keys: [CodingKey]) -> String {
        keys.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
    }
}

struct JoinInfoOverrideError: Error, Equatable {
    let message: String

    init(_ detail: String) {
        message = Str.invalidJoinInfoOverride(detail)
    }
}

/// The demo server's routes. Every query value is
/// percent-encoded, so `&`, `=`, `+` and spaces in a typed meeting title or name stay intact.
struct JoinRequest: Equatable {
    var meeting: String
    var name: String
    var region: String
    var echoReduction = false
    /// `HD` / `FHD` / `None` (the `v_rs` parameter).
    var videoMaxResolution = "HD"
    /// `FHD` / `UHD` / `None` (the `c_rs` parameter).
    var contentMaxResolution = "FHD"
    var maxAttendeeCount: Int?
    var primaryExternalMeetingId: String?
    var audioCapability: String?
    var videoCapability: String?
    var contentCapability: String?

    /// Continue needs a meeting and a name other than spaces.
    static func canSubmit(meeting: String, name: String) -> Bool {
        !meeting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Builds the request from the option values.
    static func from(config values: OptionValues, meeting: String, name: String, region: String) -> JoinRequest {
        var request = JoinRequest(meeting: meeting, name: name, region: region)
        request.echoReduction = values.bool(.echoReduction)
        switch values.string(.videoMaxResolution) {
        case "fhd": request.videoMaxResolution = "FHD"
        case "none": request.videoMaxResolution = "None"
        default: request.videoMaxResolution = "HD"
        }
        switch values.string(.contentMaxResolution) {
        case "uhd": request.contentMaxResolution = "UHD"
        case "none": request.contentMaxResolution = "None"
        default: request.contentMaxResolution = "FHD"
        }
        request.maxAttendeeCount = values.number(.maxAttendeeCount)
        if values.bool(.replicaMeeting), !values.string(.primaryMeetingId).isEmpty {
            request.primaryExternalMeetingId = values.string(.primaryMeetingId)
        }
        request.audioCapability = values.string(.audioCapability)
        request.videoCapability = values.string(.videoCapability)
        request.contentCapability = values.string(.contentCapability)
        return request
    }

    var queryItems: [(String, String)] {
        var items: [(String, String)] = [
            ("title", meeting), ("name", name), ("region", region),
            ("ns_es", echoReduction ? "true" : "false"),
            ("v_rs", videoMaxResolution), ("c_rs", contentMaxResolution),
        ]
        if let count = maxAttendeeCount { items.append(("a_cnt", String(count))) }
        if let primary = primaryExternalMeetingId, !primary.isEmpty { items.append(("primaryExternalMeetingId", primary)) }
        if let value = audioCapability { items.append(("attendeeAudioCapability", value)) }
        if let value = videoCapability { items.append(("attendeeVideoCapability", value)) }
        if let value = contentCapability { items.append(("attendeeContentCapability", value)) }
        return items
    }
}

struct MeetingLookup: Equatable {
    var exists: Bool
    var meetingId: String?
    var mediaRegion: String?

    static func decode(_ data: Data) -> MeetingLookup? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return MeetingLookup(exists: (object["exists"] as? Bool) ?? ((object["exists"] as? NSNumber)?.boolValue ?? false),
                             meetingId: object["meetingId"] as? String,
                             mediaRegion: object["mediaRegion"] as? String)
    }
}

/// Body of `transcriptionStreamParams`, keys as the server reads them.
struct TranscriptionRequest: Equatable {
    var engine: String
    var languageCode: String
    var region: String
    var params: [(String, Any)]

    static func == (lhs: TranscriptionRequest, rhs: TranscriptionRequest) -> Bool {
        lhs.engine == rhs.engine && lhs.languageCode == rhs.languageCode && lhs.region == rhs.region
            && lhs.paramsJSON == rhs.paramsJSON
    }

    enum BuildError: Error, Equatable {
        case languageOptionsNeedTwo
    }

    static func build(_ values: OptionValues) throws -> TranscriptionRequest {
        let engine = values.string(.transcriptionEngine)
        var params: [(String, Any)] = []
        func assign(_ key: String, _ option: OptionKey) {
            let trimmed = values.string(option).trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { params.append((key, trimmed)) }
        }
        var languageCode = ""
        if engine == "transcribe_medical" {
            languageCode = "en-US"
            if values.bool(.transcriptionPiiIdentification) {
                params.append(("contentIdentificationType", "PHI"))
            }
        } else if values.bool(.transcriptionIdentifyLanguage) {
            let options = values.string(.transcriptionLanguageOptions)
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if options.count < 2 {
                throw BuildError.languageOptionsNeedTwo
            }
            params.append(("identifyLanguage", true))
            params.append(("languageOptions", options.joined(separator: ",")))
            assign("preferredLanguage", .transcriptionPreferredLanguage)
        } else {
            languageCode = values.string(.captionsLanguage)
            var identifying = false
            if values.bool(.transcriptionPiiIdentification) {
                params.append(("contentIdentificationType", "PII"))
                identifying = true
            } else if values.bool(.transcriptionPiiRedaction) {
                params.append(("contentRedactionType", "PII"))
                identifying = true
            }
            if identifying {
                assign("piiEntityTypes", .transcriptionPiiEntityTypes)
            }
            assign("languageModelName", .transcriptionCustomLanguageModel)
        }
        if engine == "transcribe" && values.bool(.transcriptionPartialStabilization) {
            params.append(("enablePartialResultsStability", true))
            assign("partialResultsStability", .transcriptionStability)
        }
        return TranscriptionRequest(engine: engine, languageCode: languageCode,
                                    region: values.string(.transcriptionRegion), params: params)
    }

    /// JSON object text with keys in insertion order, as the server expects.
    var paramsJSON: String {
        let body = params.map { key, value -> String in
            let encodedValue: String
            if let bool = value as? Bool {
                encodedValue = bool ? "true" : "false"
            } else {
                encodedValue = DemoApi.jsonString(String(describing: value))
            }
            return "\(DemoApi.jsonString(key)):\(encodedValue)"
        }
        return "{" + body.joined(separator: ",") + "}"
    }
}

enum ApiError: Error, Equatable {
    case invalidUrl
    case network(String)
    case server(Int, String)
    case decoding

    var message: String {
        switch self {
        case .invalidUrl: return Str.invalidServerUrl
        case let .network(message): return message
        case let .server(code, message): return message.isEmpty ? Str.httpStatus(code) : Str.serverError(message)
        case .decoding: return Str.unexpectedServerResponse
        }
    }
}

final class DemoApi {
    let baseUrl: String
    private let session: URLSession

    /// `serverUrlOverride` is the developer Settings "Server URL" row; empty = the built-in `AppConfiguration.url`.
    init(serverUrlOverride: String = "", session: URLSession = .shared) {
        let raw = serverUrlOverride.trimmingCharacters(in: .whitespaces).isEmpty ? AppConfiguration.url : serverUrlOverride
        baseUrl = DemoApi.normalizedBase(raw)
        self.session = session
    }

    static func normalizedBase(_ url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        return trimmed.hasSuffix("/") ? trimmed : trimmed + "/"
    }

    /// RFC 3986 unreserved characters stay, everything else is %XX (UTF-8). Spaces become %20.
    static func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func query(_ items: [(String, String)]) -> String {
        items.map { "\(percentEncode($0.0))=\(percentEncode($0.1))" }.joined(separator: "&")
    }

    static func jsonString(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    func url(_ route: String, _ items: [(String, String)] = []) -> URL? {
        let query = DemoApi.query(items)
        return URL(string: baseUrl + route + (query.isEmpty ? "" : "?" + query))
    }

    // MARK: Routes

    func joinUrl(_ request: JoinRequest) -> URL? { url("join", request.queryItems) }
    func lookupUrl(_ title: String) -> URL? { url("meeting", [("title", title)]) }
    func endUrl(_ title: String) -> URL? { url("end", [("title", title)]) }
    func stopTranscriptionUrl(_ title: String) -> URL? { url("stop_transcription", [("title", title)]) }
    var logUrl: URL? { url("log_meeting_event") }

    func startTranscriptionUrl(_ title: String, _ request: TranscriptionRequest) -> URL? {
        url("start_transcription", [("title", title), ("engine", request.engine), ("language", request.languageCode),
                                    ("region", request.region), ("transcriptionStreamParams", request.paramsJSON)])
    }

    // MARK: Calls (completion on the main queue)

    func join(_ request: JoinRequest, completion: @escaping (Result<JoinMeetingResponse, ApiError>) -> Void) {
        send(joinUrl(request), method: "POST") { result in
            completion(result.flatMap { data in
                guard let response = try? JSONDecoder().decode(JoinMeetingResponse.self, from: data) else {
                    return .failure(.decoding)
                }
                return .success(response)
            })
        }
    }

    /// nil on any error.
    func lookup(_ title: String, completion: @escaping (MeetingLookup?) -> Void) {
        send(lookupUrl(title), method: "GET") { result in
            if case let .success(data) = result {
                completion(MeetingLookup.decode(data))
            } else {
                completion(nil)
            }
        }
    }

    func end(_ title: String, completion: @escaping (ApiError?) -> Void) {
        send(endUrl(title), method: "POST") { completion($0.error) }
    }

    func startTranscription(_ title: String, _ request: TranscriptionRequest, completion: @escaping (ApiError?) -> Void) {
        send(startTranscriptionUrl(title, request), method: "POST") { completion($0.error) }
    }

    func stopTranscription(_ title: String, completion: @escaping (ApiError?) -> Void) {
        send(stopTranscriptionUrl(title), method: "POST") { completion($0.error) }
    }

    /// `https://nearest-media-region.l.chime.aws` -> `{"region": "..."}`.
    static func nearestRegion(session: URLSession = .shared, completion: @escaping (String?) -> Void) {
        guard let url = URL(string: "https://nearest-media-region.l.chime.aws") else {
            completion(nil)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        session.dataTask(with: request) { data, _, _ in
            let region = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["region"] as? String
            DispatchQueue.main.async { completion(region) }
        }.resume()
    }

    func send(_ url: URL?, method: String, completion: @escaping (Result<Data, ApiError>) -> Void) {
        guard let url = url else {
            completion(.failure(.invalidUrl))
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        session.dataTask(with: request) { data, response, error in
            let result: Result<Data, ApiError>
            if let error = error {
                result = .failure(.network(error.localizedDescription))
            } else if let http = response as? HTTPURLResponse, !(200 ... 299).contains(http.statusCode) {
                result = .failure(.server(http.statusCode, DemoApi.errorMessage(data)))
            } else {
                result = .success(data ?? Data())
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }

    /// The server answers errors as `{"error": "..."}`.
    static func errorMessage(_ data: Data?) -> String {
        guard let data = data else { return "" }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = object["error"] as? String {
            return message
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

extension Result {
    var error: Failure? {
        if case let .failure(error) = self { return error }
        return nil
    }
}

extension RunLoop {
    /// Runs this run loop, so main-queue work such as SDK callbacks still happens, until `done` returns true or
    /// the timeout passes; returns `done()`.
    func run(until done: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() && Date() < deadline {
            _ = run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.05)))
        }
        return done()
    }
}
