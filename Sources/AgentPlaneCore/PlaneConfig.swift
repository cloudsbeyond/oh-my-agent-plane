import Foundation

public enum PlaneConfigParser {
    public static func parseShellConfig(_ content: String, homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [String: String] {
        var values: [String: String] = [:]
        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            let parts = trimmed.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            var value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if value.count >= 2, value.first == "\"", value.last == "\"" {
                value.removeFirst()
                value.removeLast()
            } else if value.count >= 2, value.first == "'", value.last == "'" {
                value.removeFirst()
                value.removeLast()
            }
            values[key] = expandPath(value, homeDirectory: homeDirectory)
        }
        return values
    }

    public static func expandPath(_ raw: String, homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        if raw == "$HOME" || raw == "~" { return homeDirectory }
        if raw.hasPrefix("$HOME/") { return homeDirectory + String(raw.dropFirst("$HOME".count)) }
        if raw.hasPrefix("~/") { return homeDirectory + String(raw.dropFirst(1)) }
        return raw
    }

    public static func splitWords(_ value: String) -> [String] {
        value.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," }).map(String.init)
    }

    public static func boolValue(_ value: String?, default defaultValue: Bool) -> Bool {
        switch value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on":
            return true
        case "0", "false", "no", "off":
            return false
        default:
            return defaultValue
        }
    }

    public static func doubleValue(_ value: String?, default defaultValue: Double, min minValue: Double? = nil, max maxValue: Double? = nil) -> Double {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), let parsed = Double(raw), parsed.isFinite else {
            return defaultValue
        }
        var result = parsed
        if let minValue { result = Swift.max(result, minValue) }
        if let maxValue { result = Swift.min(result, maxValue) }
        return result
    }

    public static func intValue(_ value: String?, default defaultValue: Int, min minValue: Int? = nil, max maxValue: Int? = nil) -> Int {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), let parsed = Int(raw) else {
            return defaultValue
        }
        var result = parsed
        if let minValue { result = Swift.max(result, minValue) }
        if let maxValue { result = Swift.min(result, maxValue) }
        return result
    }
}

public enum StatusBarMode: String, Sendable, Equatable {
    case compact
    case all
    case egress

    public static func parse(_ raw: String?) -> StatusBarMode {
        guard let raw else { return .compact }
        return StatusBarMode(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .compact
    }
}
