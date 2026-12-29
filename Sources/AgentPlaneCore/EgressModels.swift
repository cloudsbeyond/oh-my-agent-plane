import Foundation

public struct IPInfo: Decodable, Equatable, Sendable {
    public let ip: String
    public let city: String?
    public let region: String?
    public let country: String?
    public let loc: String?
    public let org: String?
    public let timezone: String?

    public init(
        ip: String,
        city: String?,
        region: String?,
        country: String?,
        loc: String?,
        org: String?,
        timezone: String?
    ) {
        self.ip = ip
        self.city = city
        self.region = region
        self.country = country
        self.loc = loc
        self.org = org
        self.timezone = timezone
    }

    public static func decode(_ data: Data) throws -> IPInfo {
        try JSONDecoder().decode(IPInfo.self, from: data)
    }

    public var countryDisplay: String {
        CountryDisplay.display(for: country)
    }

    public var shortCountryDisplay: String {
        CountryDisplay.statusTitle(for: country)
    }

    public var coordinateDisplay: String {
        guard let loc, !loc.isEmpty else { return "--" }
        return loc.split(separator: ",", maxSplits: 1)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .joined(separator: ", ")
    }
}

public struct PublicIPProbe: Equatable, Sendable {
    public let adapter: PublicIPProbeAdapter
    public let url: URL

    public init(adapter: PublicIPProbeAdapter, url: URL) {
        self.adapter = adapter
        self.url = url
    }

    public static func parse(_ rawValue: String) -> PublicIPProbe? {
        let parts = rawValue.split(separator: "|", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let adapterName = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            let adapter = PublicIPProbeAdapter(rawValue: adapterName),
            let url = URL(string: urlString),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        else {
            return nil
        }
        return PublicIPProbe(adapter: adapter, url: url)
    }
}

public enum PublicIPProbeAdapter: String, Equatable, CaseIterable, Sendable {
    case ipinfoJSON = "ipinfo-json"
    case ipapiJSON = "ipapi-json"
    case ipwhoisJSON = "ipwhois-json"

    public func decode(_ data: Data) throws -> IPInfo {
        switch self {
        case .ipinfoJSON:
            return try IPInfo.decode(data)
        case .ipapiJSON:
            let decoded = try JSONDecoder().decode(IPAPIResponse.self, from: data)
            return IPInfo(
                ip: decoded.ip,
                city: decoded.city,
                region: decoded.region,
                country: decoded.countryCode,
                loc: coordinateString(latitude: decoded.latitude, longitude: decoded.longitude),
                org: decoded.org,
                timezone: nil
            )
        case .ipwhoisJSON:
            let decoded = try JSONDecoder().decode(IPWhoIsResponse.self, from: data)
            return IPInfo(
                ip: decoded.ip,
                city: decoded.city,
                region: decoded.region,
                country: decoded.countryCode,
                loc: coordinateString(latitude: decoded.latitude, longitude: decoded.longitude),
                org: decoded.connection?.org ?? decoded.connection?.isp,
                timezone: decoded.timezone?.id
            )
        }
    }

    private func coordinateString(latitude: Double?, longitude: Double?) -> String? {
        guard let latitude, let longitude else { return nil }
        return "\(latitude),\(longitude)"
    }
}

private struct IPAPIResponse: Decodable {
    let ip: String
    let city: String?
    let region: String?
    let countryCode: String?
    let latitude: Double?
    let longitude: Double?
    let org: String?

    enum CodingKeys: String, CodingKey {
        case ip
        case city
        case region
        case countryCode = "country_code"
        case latitude
        case longitude
        case org
    }
}

private struct IPWhoIsResponse: Decodable {
    let ip: String
    let city: String?
    let region: String?
    let countryCode: String?
    let latitude: Double?
    let longitude: Double?
    let connection: Connection?
    let timezone: Timezone?

    enum CodingKeys: String, CodingKey {
        case ip
        case city
        case region
        case countryCode = "country_code"
        case latitude
        case longitude
        case connection
        case timezone
    }

    struct Connection: Decodable {
        let org: String?
        let isp: String?
    }

    struct Timezone: Decodable {
        let id: String?
    }
}

public struct ChatGPTTrace: Equatable, Sendable {
    public let values: [String: String]

    public init(values: [String: String]) {
        self.values = values
    }

    public static func parse(_ body: String) -> ChatGPTTrace {
        var values: [String: String] = [:]
        for rawLine in body.split(whereSeparator: \.isNewline) {
            let parts = rawLine.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty {
                values[key] = value
            }
        }
        return ChatGPTTrace(values: values)
    }

    public var ip: String? { values["ip"] }
    public var country: String? { values["loc"]?.uppercased() }
    public var colo: String? { values["colo"] }
    public var http: String? { values["http"] }
    public var tls: String? { values["tls"] }

    public var countryDisplay: String {
        CountryDisplay.display(for: country)
    }

    public var shortCountryDisplay: String {
        CountryDisplay.statusTitle(for: country)
    }
}

public enum GeminiEligibilityStatus: Equatable, Sendable {
    case eligible
    case locationBlocked(String)
    case reachableOnly
    case unreachable(String)

    public var isBlocked: Bool {
        switch self {
        case .locationBlocked, .unreachable:
            return true
        case .eligible, .reachableOnly:
            return false
        }
    }

    public var badgeText: String {
        switch self {
        case .eligible:
            return "可用"
        case .locationBlocked:
            return "地区受限"
        case .reachableOnly:
            return "连通"
        case .unreachable:
            return "异常"
        }
    }
}

public struct GeminiEdgeTrace: Equatable, Sendable {
    public let ip: String?
    public let country: String?
    public let locale: String?
    public let edgeServer: String?
    public let webHTTPStatus: Int?
    public let eligibility: GeminiEligibilityStatus

    public init(
        ip: String?,
        country: String?,
        locale: String? = nil,
        edgeServer: String? = nil,
        webHTTPStatus: Int? = nil,
        eligibility: GeminiEligibilityStatus = .reachableOnly
    ) {
        self.ip = ip
        self.country = country?.uppercased()
        self.locale = locale
        self.edgeServer = edgeServer
        self.webHTTPStatus = webHTTPStatus
        self.eligibility = eligibility
    }

    public var shortCountryDisplay: String {
        CountryDisplay.statusTitle(for: country)
    }

    public var countryDisplay: String {
        CountryDisplay.display(for: country)
    }

    /// Parses Google Frontend (`ESF`) `/sw.js_data` payload (`)]}'\n\n[["yt.sw.adr",null,[[["ja","JP",null,"203.0.113.9",...]]]]]`).
    public static func parseGoogleSwJsData(_ rawBody: String) -> (ip: String?, country: String?, locale: String?) {
        var cleaned = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix(")]}'") {
            cleaned = String(cleaned.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard
            let data = cleaned.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data)
        else {
            return (nil, nil, nil)
        }
        return findAddressTuple(in: json) ?? (nil, nil, nil)
    }

    private static func findAddressTuple(in node: Any) -> (ip: String?, country: String?, locale: String?)? {
        guard let array = node as? [Any] else { return nil }
        if array.count >= 4,
           let lang = array[0] as? String,
           let country = array[1] as? String,
           isTwoLetterCountryCode(country)
        {
            let ipCandidate = array.dropFirst(2).compactMap { $0 as? String }.first { looksLikeIPAddress($0) }
            if ipCandidate != nil || lang.count <= 8 {
                return (ipCandidate, country.uppercased(), lang)
            }
        }
        for child in array {
            if let match = findAddressTuple(in: child) {
                return match
            }
        }
        return nil
    }

    private static func isTwoLetterCountryCode(_ value: String) -> Bool {
        guard value.count == 2 else { return false }
        return value.unicodeScalars.allSatisfy { $0.value >= 65 && $0.value <= 90 }
    }

    private static func looksLikeIPAddress(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(":") {
            let hexAndColons = trimmed.unicodeScalars.allSatisfy {
                ($0.value >= 48 && $0.value <= 57)
                    || ($0.value >= 65 && $0.value <= 70)
                    || ($0.value >= 97 && $0.value <= 102)
                    || $0 == ":"
            }
            return hexAndColons && trimmed.count >= 3
        }
        let octets = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return false }
        return octets.allSatisfy { part in
            guard let num = Int(part) else { return false }
            return num >= 0 && num <= 255
        }
    }
}

public struct EgressSnapshot: Codable, Equatable, Sendable {
    public let publicCountry: String?
    public let traceCountry: String?
    public let geminiCountry: String?
    public let geminiLocationBlocked: Bool?

    public init(
        publicCountry: String?,
        traceCountry: String?,
        geminiCountry: String? = nil,
        geminiLocationBlocked: Bool? = nil
    ) {
        self.publicCountry = publicCountry?.uppercased()
        self.traceCountry = traceCountry?.uppercased()
        self.geminiCountry = geminiCountry?.uppercased()
        self.geminiLocationBlocked = geminiLocationBlocked
    }
}

public enum EgressAlertPolicy {
    public static func shouldNotifyCountryChange(previous: EgressSnapshot?, current: EgressSnapshot) -> Bool {
        let chatChanged: Bool = {
            guard let prev = previous?.traceCountry, !prev.isEmpty,
                  let curr = current.traceCountry, !curr.isEmpty
            else { return false }
            return prev != curr
        }()
        let geminiChanged: Bool = {
            guard let prev = previous?.geminiCountry, !prev.isEmpty,
                  let curr = current.geminiCountry, !curr.isEmpty
            else { return false }
            return prev != curr
        }()
        return chatChanged || geminiChanged
    }

    public static func isCountryExpected(_ country: String?, expectedCountries: Set<String>) -> Bool {
        guard let country, !country.isEmpty else { return false }
        return expectedCountries.contains(country.uppercased())
    }

    /// Fires only when entering an unexpected country or switching to a different unexpected country (prevents 5-min banner spam).
    public static func shouldNotifyUnexpectedTransition(
        previousCountry: String?,
        currentCountry: String?,
        expectedCountries: Set<String>
    ) -> Bool {
        guard let curr = currentCountry?.uppercased(), !curr.isEmpty, !expectedCountries.contains(curr) else {
            return false
        }
        guard let prev = previousCountry?.uppercased(), !prev.isEmpty else {
            return true
        }
        if expectedCountries.contains(prev) {
            return true
        }
        return prev != curr
    }
}

public enum CountryDisplay {
    private static let names: [String: String] = [
        "AU": "Australia",
        "CA": "Canada",
        "CN": "China",
        "DE": "Germany",
        "FR": "France",
        "GB": "United Kingdom",
        "HK": "Hong Kong",
        "IN": "India",
        "JP": "Japan",
        "KR": "South Korea",
        "NL": "Netherlands",
        "SE": "Sweden",
        "SG": "Singapore",
        "TW": "Taiwan",
        "US": "United States",
    ]

    public static func display(for rawCode: String?) -> String {
        guard let code = normalizedCode(rawCode) else { return "--" }
        let flag = flagEmoji(for: code)
        if let name = names[code], let flag {
            return "\(flag) \(name)"
        }
        if let flag {
            return "\(flag) \(code)"
        }
        return code
    }

    public static func statusTitle(for rawCode: String?) -> String {
        guard let code = normalizedCode(rawCode) else { return "--" }
        if let flag = flagEmoji(for: code) {
            return "\(flag) \(code)"
        }
        return code
    }

    private static func normalizedCode(_ rawCode: String?) -> String? {
        guard let rawCode else { return nil }
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return code.isEmpty ? nil : code
    }

    public static func flagEmoji(for code: String) -> String? {
        let upper = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard upper.count == 2 else { return nil }
        var scalars = String.UnicodeScalarView()
        for scalar in upper.unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else { return nil }
            guard let regional = UnicodeScalar(127397 + scalar.value) else { return nil }
            scalars.append(regional)
        }
        return String(scalars)
    }
}
