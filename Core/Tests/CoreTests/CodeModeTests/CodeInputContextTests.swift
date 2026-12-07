import Core
import Testing

@Suite("CodeInputContext")
struct CodeInputContextTests {
    private static func place(_ text: String) -> CodeInputContext.Place {
        CodeInputContext.place(textBeforeCursor: text)
    }

    @Test("コードの行は英数のまま")
    func code() {
        for text in ["if (count > 0) ", "let x = 1", "", "    return value", "#include <stdio.h>", "#!/bin/sh", "#[derive(Debug)]",
                     "git checkout main", "ls src/*.c", "curl https://example.com/", "x--", "kome #TODO", "fn f<'a>(x: &'a str)"] {
            #expect(Self.place(text) == .code, "\(text)")
        }
    }

    @Test("コメントの中は日本語入力")
    func comments() {
        for text in ["// ", "let x = 1 // kyou", "# メモ", "    # ", "SELECT 1 -- ", "/* ", "x = 1; /* a", "<!-- ", "REM ",
                     "/*\n * ", "/**\n * kore"] {
            #expect(Self.place(text) == .comment, "\(text)")
        }
    }

    @Test("閉じたブロックコメントの後ろはコード")
    func closedBlock() {
        #expect(Self.place("/* a */ x") == .code)
        #expect(Self.place("<!-- a --> <div>") == .code)
    }

    @Test("文字列の中は日本語入力、閉じた後ろはコード")
    func strings() {
        #expect(Self.place("echo \"konnni") == .string)
        #expect(Self.place("print('") == .string)
        #expect(Self.place("let s = `") == .string)
        #expect(Self.place("echo \"a\" ") == .code)
        #expect(Self.place("let s = \"a\\\"b") == .string)
        // 文字列の中の // はコメントにしない
        #expect(Self.place("let url = \"https://") == .string)
    }

    @Test("AI エージェントの入力行は日本語入力")
    func aiPrompt() {
        #expect(Self.place("> ") == .aiPrompt)
        #expect(Self.place("│ > kono") == .aiPrompt)
        #expect(Self.place("› ") == .aiPrompt)
        #expect(Self.place("$ git status\n> ") == .aiPrompt)
    }

    @Test("コメント・文字列の外に日本語がある行（チャット欄・Markdown の文）は日本語入力")
    func prose() {
        // VS Code のチャット欄で一度確定したあと（前は「コード」とみなし、英数しか打てなくなった）
        #expect(Self.place("今日のmeetingは") == .prose)
        #expect(Self.place("PRを") == .prose)
        #expect(Self.place("## 手順\n1. ビルドする") == .prose)
        // 日本語の文の次の空の行も、文の続き
        #expect(Self.place("明日やること\n") == .prose)
        #expect(Self.place("明日やること\n\n  ") == .prose)
        // コメント・文字列の中の日本語は、その外を日本語の文にしない
        #expect(Self.place("print(\"こんにちは\") ") == .code)
        #expect(Self.place("// メモ\n") == .code)
        #expect(Self.place("let s = \"日本\"\n") == .code)
        #expect(!CodeInputContext.shouldPassThrough(textBeforeCursor: "今日は"))
    }

    @Test("前の文字を読めないときは、キーをそのまま渡さない（今までどおり日本語入力）")
    func unknown() {
        #expect(!CodeInputContext.shouldPassThrough(textBeforeCursor: nil))
        #expect(CodeInputContext.shouldPassThrough(textBeforeCursor: "let x"))
        #expect(!CodeInputContext.shouldPassThrough(textBeforeCursor: "// "))
    }

    @Test("アプリの一覧は設定の文字列から作り、空なら既定の一覧")
    func codeApps() {
        #expect(CodeInputContext.codeApps(setting: "") == Set(CodeInputContext.defaultCodeApps))
        #expect(CodeInputContext.codeApps(setting: "com.a, com.b\ncom.c") == ["com.a", "com.b", "com.c"])
    }
}
