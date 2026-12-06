import Foundation

/// コード用のアプリ（エディター・ターミナル）で、カーソルの前の文字から、日本語入力にする場所かを見分ける
///
/// コメント・文字列・AI エージェントの入力行・日本語の文（チャット欄・Markdown）の中だけ日本語入力にし、それ以外（コード）はキーをそのままアプリに渡す。
/// 編集中のプログラミング言語は見分けず、よく使われる書き方だけを見る
public enum CodeInputContext {
    public enum Place: Sendable, Equatable {
        /// コード。キーをそのままアプリに渡す
        case code
        /// コメントの中
        case comment
        /// 文字列の中
        case string
        /// AI エージェントの入力行（Claude Code などの `> ` の後）
        case aiPrompt
        /// 日本語の文の中（チャット欄・Markdown など）。コメント・文字列の外に日本語がある行と、その次の空の行
        case prose
    }

    /// 既定で「コード」として扱うアプリ
    public static let defaultCodeApps: [String] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92",  // Cursor
        "com.apple.dt.Xcode",
        "dev.zed.Zed",
        "com.jetbrains.intellij",
        "com.sublimetext.4"
    ]

    /// 設定の文字列（改行・カンマ・空白区切りのバンドル ID）から、「コード」として扱うアプリの一覧を作る。空なら既定の一覧
    public static func codeApps(setting: String) -> Set<String> {
        let ids = setting.split { $0 == "," || $0.isWhitespace }.map(String.init)
        return ids.isEmpty ? Set(Self.defaultCodeApps) : Set(ids)
    }

    /// カーソルの前の文字を読めないときは `false`（日本語入力のまま。今までと同じ）
    public static func shouldPassThrough(textBeforeCursor: String?) -> Bool {
        guard let textBeforeCursor else {
            return false
        }
        return Self.place(textBeforeCursor: textBeforeCursor) == .code
    }

    /// - Parameter textBeforeCursor: カーソルの前の文字（複数行でもよい。ブロックコメントの見分けに使う）
    public static func place(textBeforeCursor text: String) -> Place {
        let line = Self.lastLine(of: text)
        if Self.isAIPrompt(line) {
            return .aiPrompt
        }
        if Self.isInsideBlock(text, open: "/*", close: "*/") || Self.isInsideBlock(text, open: "<!--", close: "-->") {
            return .comment
        }
        if line.allSatisfy({ $0 == " " || $0 == "\t" }), Self.previousLineIsProse(text, before: line) {
            // 日本語の文の次の空の行（チャット欄・Markdown で改行した直後）は、文の続き
            return .prose
        }
        return Self.scan(line)
    }

    /// `line` より前の、空でない最後の行が日本語の文か
    private static func previousLineIsProse(_ text: String, before line: Substring) -> Bool {
        let rest = text[..<line.startIndex].dropLast()
        guard let previous = rest.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
                .last(where: { !$0.allSatisfy { $0 == " " || $0 == "\t" } }) else {
            return false
        }
        return Self.scan(previous) == .prose
    }

    /// 日本語の文字（ひらがな・カタカナ・漢字・全角の記号）か。コードは、コメントと文字列の外に日本語を書かない
    private static func isJapanese(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            (0x3000...0x30FF).contains(scalar.value)      // 全角の記号・ひらがな・カタカナ
                || (0x4E00...0x9FFF).contains(scalar.value)  // 漢字
                || (0xFF01...0xFF60).contains(scalar.value)  // 全角の英数・記号
        }
    }

    // MARK: - 行

    private static func lastLine(of text: String) -> Substring {
        guard let newline = text.lastIndex(where: { $0 == "\n" || $0 == "\r" }) else {
            return text[...]
        }
        return text[text.index(after: newline)...]
    }

    /// Claude Code（`> `、枠つきの `│ > `）・Codex（`› `）などの入力行
    private static func isAIPrompt(_ line: Substring) -> Bool {
        var rest = line.drop { $0 == " " }
        if rest.first == "│" {
            rest = rest.dropFirst().drop { $0 == " " }
        }
        return rest.hasPrefix("> ") || rest.hasPrefix("› ")
    }

    /// `open` が開いたまま閉じていないか（`/* … ` の途中、`<!-- … ` の途中）
    private static func isInsideBlock(_ text: String, open: String, close: String) -> Bool {
        guard let opened = text.range(of: open, options: .backwards) else {
            return false
        }
        // 語の途中の /*（src/*.c・https://example.com/*）はコメントにしない
        if opened.lowerBound > text.startIndex, !text[text.index(before: opened.lowerBound)].isWhitespace {
            return false
        }
        guard let closed = text.range(of: close, options: .backwards) else {
            return true
        }
        return closed.lowerBound < opened.lowerBound
    }

    // MARK: - 1 行の中

    private static func scan(_ line: Substring) -> Place {
        let chars = Array(line)
        if Self.isCommentLine(chars) {
            return .comment
        }
        var quote: Character?
        var index = 0
        while index < chars.count {
            let character = chars[index]
            if let current = quote {
                // 文字列の中。\ の次の文字は飛ばす
                if character == "\\" {
                    index += 1
                } else if character == current {
                    quote = nil
                }
            } else if Self.startsComment(chars, at: index) {
                return .comment
            } else if Self.startsString(chars, at: index) {
                quote = character
            } else if Self.isJapanese(character) {
                // コメント・文字列の外に日本語がある：コードではなく日本語の文
                return .prose
            }
            index += 1
        }
        return quote == nil ? .code : .string
    }

    /// 行全体がコメントの書き方か（バッチファイルの REM、ブロックコメントの途中の行の * ）
    private static func isCommentLine(_ chars: [Character]) -> Bool {
        let first = chars.firstIndex { $0 != " " && $0 != "\t" } ?? chars.count
        if Self.matches(chars, at: first, "REM ") {
            return true
        }
        return first < chars.count && chars[first] == "*" && (first + 1 == chars.count || chars[first + 1] == " ")
    }

    /// `index` から、文字列の外でコメントが始まるか（`//`・語の頭の `# `・語の頭の `-- `）
    private static func startsComment(_ chars: [Character], at index: Int) -> Bool {
        let previous: Character? = index > 0 ? chars[index - 1] : nil
        let atWordStart = previous == nil || previous == " " || previous == "\t"
        if Self.matches(chars, at: index, "//") {
            // URL の中（https://）はコメントにしない
            return previous != ":"
        }
        return atWordStart && (Self.matches(chars, at: index, "# ") || Self.matches(chars, at: index, "-- "))
    }

    /// `index` の文字で文字列が始まるか
    private static func startsString(_ chars: [Character], at index: Int) -> Bool {
        switch chars[index] {
        case "\"", "`":
            return true
        case "'":
            // 語の途中の '（don't、Rust のライフタイムの &'a）は文字列の始まりにしない
            guard index > 0 else {
                return true
            }
            return " \t(=,[{:".contains(chars[index - 1])
        default:
            return false
        }
    }

    private static func matches(_ chars: [Character], at index: Int, _ word: String) -> Bool {
        let word = Array(word)
        return index + word.count <= chars.count && Array(chars[index..<(index + word.count)]) == word
    }
}
