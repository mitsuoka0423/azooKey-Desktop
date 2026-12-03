import Core
import Foundation
import Testing

@Suite("MixedInputOverrides")
struct MixedInputOverridesTests {
    @Test("覚えた語は小文字で引け、反対の言語で覚え直すと置き換わる")
    func learn() {
        var overrides = MixedInputOverrides()
        let first = overrides.learn("Kite", as: .english)
        #expect(first)
        #expect(overrides.language(of: "kite") == .english)
        let same = overrides.learn("kite", as: .english)
        #expect(!same)
        let flipped = overrides.learn("kite", as: .japanese)
        #expect(flipped)
        #expect(overrides.language(of: "KITE") == .japanese)
        #expect(overrides.englishWords.isEmpty)
    }

    @Test("保存して読み込み、消せる")
    func saveAndLoad() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(MixedInputOverrides.load(directory: directory).isEmpty)
        var overrides = MixedInputOverrides()
        overrides.learn("sake", as: .english)
        overrides.learn("main", as: .japanese)
        try overrides.save(directory: directory)
        #expect(MixedInputOverrides.load(directory: directory) == overrides)
        try MixedInputOverrides.reset(directory: directory)
        #expect(MixedInputOverrides.load(directory: directory).isEmpty)
    }
}
