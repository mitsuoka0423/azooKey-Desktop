import Foundation

/// 英単語の自動判定を利用者が直した結果。打ったキーの並び（小文字）ごとに、英語か日本語かを覚える
///
/// - 「英語」と覚えた語は、ローマ字として読めても英字のまま渡す（「kite」）
/// - 「日本語」と覚えた語は、英単語と認められても英語にしない（「commit」をかなで打ちたいとき）
public struct MixedInputOverrides: Codable, Sendable, Equatable {
    public private(set) var englishWords: Set<String> = []
    public private(set) var japaneseWords: Set<String> = []

    /// 覚えておく語の数の上限。超えたら古いものから消すのではなく、一度すべて捨てる（使い方が変わったとみなす）
    static let maxCount = 5_000

    public init() {}

    public var isEmpty: Bool {
        self.englishWords.isEmpty && self.japaneseWords.isEmpty
    }

    public func language(of word: String) -> InputLanguage? {
        let word = word.lowercased()
        if self.englishWords.contains(word) {
            return .english
        }
        if self.japaneseWords.contains(word) {
            return .japanese
        }
        return nil
    }

    /// 覚える。変わったら `true`
    @discardableResult
    public mutating func learn(_ word: String, as language: InputLanguage) -> Bool {
        let word = word.lowercased()
        guard !word.isEmpty, self.language(of: word) != language else {
            return false
        }
        if self.englishWords.count + self.japaneseWords.count >= Self.maxCount {
            self = .init()
        }
        switch language {
        case .english:
            self.japaneseWords.remove(word)
            self.englishWords.insert(word)
        case .japanese:
            self.englishWords.remove(word)
            self.japaneseWords.insert(word)
        }
        return true
    }

    /// 判定の直しを覚える。変わったら `true`
    @discardableResult
    public mutating func learn(_ correction: JudgementCorrection) -> Bool {
        self.learn(correction.word, as: correction.language)
    }

    // MARK: - 保存

    static let fileName = "mixed_input_overrides.json"

    public static func fileURL(directory: URL) -> URL {
        directory.appendingPathComponent(Self.fileName, isDirectory: false)
    }

    /// 読み込む。ファイルがない・読めないときは空
    public static func load(directory: URL) -> MixedInputOverrides {
        guard let data = try? Data(contentsOf: Self.fileURL(directory: directory)),
              let overrides = try? JSONDecoder().decode(MixedInputOverrides.self, from: data) else {
            return .init()
        }
        return overrides
    }

    public func save(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: Self.fileURL(directory: directory), options: .atomic)
    }

    /// 覚えた見分けをすべて消す
    public static func reset(directory: URL) throws {
        let url = Self.fileURL(directory: directory)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
