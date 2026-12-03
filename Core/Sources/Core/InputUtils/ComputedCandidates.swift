import Foundation

/// `uuid()`・`hex(dadada)`・`unix(1795782215)` のような書き方を打ったときに、計算して作る候補
///
/// 打ったキーの並びで見る（日本語入力中の `(` は読みでは `（` になるため）。大文字・小文字と空白は区別しない
public enum ComputedCandidates {
    /// 候補を作る書き方か
    public static func isTrigger(typed: String) -> Bool {
        Self.call(in: typed).map { Self.functionNames.contains($0.name) } ?? false
    }

    static let functionNames: Set<String> = ["uuid", "guid", "hex", "rgb", "unix", "epoch", "iso"]

    /// 候補の文字列。候補を作る書き方でなければ空
    /// - Parameters:
    ///   - typed: 打ったキーの並び
    ///   - now: 今の時刻（テストで固定するため外から渡す）
    ///   - timeZone: ローカルの日時に使うタイムゾーン
    ///   - makeUUID: 乱数の元（テストで固定するため外から渡す）
    public static func candidates(typed: String, now: Date, timeZone: TimeZone = .current, makeUUID: () -> UUID = UUID.init) -> [String] {
        guard let call = Self.call(in: typed) else {
            return []
        }
        switch call.name {
        case "uuid", "guid":
            return call.argument.isEmpty ? Self.uuidCandidates(now: now, makeUUID: makeUUID) : []
        case "hex":
            return Self.hexColor(call.argument).map(Self.colorCandidates) ?? []
        case "rgb":
            return Self.rgbColor(call.argument).map(Self.colorCandidates) ?? []
        case "unix", "epoch":
            if call.argument.isEmpty {
                let seconds = Int(now.timeIntervalSince1970.rounded(.down))
                return [String(seconds), String(Int((now.timeIntervalSince1970 * 1000).rounded(.down)))]
            }
            return Self.unixTime(call.argument).map { Self.isoCandidates($0, timeZone: timeZone) } ?? []
        case "iso":
            return call.argument.isEmpty ? Self.isoCandidates(now, timeZone: timeZone) : []
        default:
            return []
        }
    }

    /// `name(argument)` の形なら、小文字の名前と、空白を除いた引数
    private static func call(in typed: String) -> (name: String, argument: String)? {
        let text = typed.lowercased().filter { !$0.isWhitespace }
        guard text.last == ")",
              let open = text.firstIndex(of: "(") else {
            return nil
        }
        let name = String(text[..<open])
        let argument = String(text[text.index(after: open)..<text.index(before: text.endIndex)])
        guard !name.isEmpty, name.allSatisfy({ $0.isASCII && $0.isLetter }), !argument.contains("("), !argument.contains(")") else {
            return nil
        }
        return (name, argument)
    }

    // MARK: - UUID

    private static func uuidCandidates(now: Date, makeUUID: () -> UUID) -> [String] {
        let v4 = makeUUID().uuidString.lowercased()
        let v7 = Self.uuidV7(now: now, random: makeUUID()).uuidString.lowercased()
        return [v4, v4.uppercased(), v4.replacingOccurrences(of: "-", with: ""), v7]
    }

    /// UUID v7（先頭 48 ビットが UNIX ミリ秒）。残りは `random` のビットを使い、版と変種を合わせる
    static func uuidV7(now: Date, random: UUID) -> UUID {
        var bytes = random.uuid
        let milliseconds = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        withUnsafeMutableBytes(of: &bytes) { buffer in
            for index in 0..<6 {
                buffer[index] = UInt8((milliseconds >> (8 * UInt64(5 - index))) & 0xFF)
            }
            buffer[6] = (buffer[6] & 0x0F) | 0x70
            buffer[8] = (buffer[8] & 0x3F) | 0x80
        }
        return UUID(uuid: bytes)
    }

    // MARK: - 色

    struct Color: Equatable {
        var red: Int
        var green: Int
        var blue: Int
    }

    /// `dadada`・`#dadada`・`fff`
    static func hexColor(_ argument: String) -> Color? {
        var hex = argument.hasPrefix("#") ? String(argument.dropFirst()) : argument
        guard hex.allSatisfy(\.isHexDigit) else {
            return nil
        }
        if hex.count == 3 {
            hex = hex.map { "\($0)\($0)" }.joined()
        }
        guard hex.count == 6, let value = Int(hex, radix: 16) else {
            return nil
        }
        return Color(red: (value >> 16) & 0xFF, green: (value >> 8) & 0xFF, blue: value & 0xFF)
    }

    /// `59,130,246`
    static func rgbColor(_ argument: String) -> Color? {
        let parts = argument.split(separator: ",", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ (0...255).contains($0) }) else {
            return nil
        }
        return Color(red: parts[0], green: parts[1], blue: parts[2])
    }

    private static func colorCandidates(_ color: Color) -> [String] {
        let hex = String(format: "#%02x%02x%02x", color.red, color.green, color.blue)
        let hsl = Self.hsl(color)
        return [hex, "rgb(\(color.red), \(color.green), \(color.blue))", "hsl(\(hsl.hue), \(hsl.saturation)%, \(hsl.lightness)%)"]
    }

    struct HSL: Equatable {
        var hue: Int
        var saturation: Int
        var lightness: Int
    }

    static func hsl(_ color: Color) -> HSL {
        let red = Double(color.red) / 255
        let green = Double(color.green) / 255
        let blue = Double(color.blue) / 255
        let maximum = max(red, green, blue)
        let minimum = min(red, green, blue)
        let lightness = (maximum + minimum) / 2
        let delta = maximum - minimum
        guard delta > 0 else {
            return HSL(hue: 0, saturation: 0, lightness: Int((lightness * 100).rounded()))
        }
        let saturation = delta / (1 - (2 * lightness - 1).magnitude)
        var hue: Double = switch maximum {
        case red:
            ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        case green:
            (blue - red) / delta + 2
        default:
            (red - green) / delta + 4
        }
        hue *= 60
        if hue < 0 {
            hue += 360
        }
        return HSL(hue: Int(hue.rounded()) % 360, saturation: Int((saturation * 100).rounded()), lightness: Int((lightness * 100).rounded()))
    }

    // MARK: - 日時

    /// 桁数で秒・ミリ秒・マイクロ秒・ナノ秒を見分ける（10 桁まで・13 桁・16 桁・19 桁）
    static func unixTime(_ argument: String) -> Date? {
        guard !argument.isEmpty, argument.allSatisfy(\.isASCII), let value = Int64(argument) else {
            return nil
        }
        let divisor: Double = switch argument.count {
        case ...10: 1
        case 13: 1_000
        case 16: 1_000_000
        case 19: 1_000_000_000
        default: 0
        }
        guard divisor > 0 else {
            return nil
        }
        return Date(timeIntervalSince1970: Double(value) / divisor)
    }

    /// ローカルの日時と UTC の ISO 8601
    private static func isoCandidates(_ date: Date, timeZone: TimeZone) -> [String] {
        let local = ISO8601DateFormatter()
        local.timeZone = timeZone
        let utc = ISO8601DateFormatter()
        utc.timeZone = TimeZone(identifier: "UTC")
        return [local.string(from: date), utc.string(from: date)]
    }
}
