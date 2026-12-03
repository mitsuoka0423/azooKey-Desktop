@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@Suite("ComputedCandidates")
struct ComputedCandidatesTests {
    /// 2026-11-25 08:22:00 UTC
    private static let now = Date(timeIntervalSince1970: 1_795_594_920)
    private static let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private static let fixedUUID = UUID(uuidString: "0F8FAD5B-D9CB-469F-A165-70867728950E")!

    private static func candidates(_ typed: String) -> [String] {
        ComputedCandidates.candidates(typed: typed, now: Self.now, timeZone: Self.tokyo, makeUUID: { Self.fixedUUID })
    }

    @Test("uuid() で v4（小文字・大文字・ハイフンなし）と v7 を出す")
    func uuid() {
        let texts = Self.candidates("uuid()")
        #expect(Array(texts.prefix(3)) == [
            "0f8fad5b-d9cb-469f-a165-70867728950e",
            "0F8FAD5B-D9CB-469F-A165-70867728950E",
            "0f8fad5bd9cb469fa16570867728950e"
        ])
        // v7 は先頭 48 ビットが UNIX ミリ秒、版が 7、変種が 10
        let v7 = texts[3]
        #expect(v7.hasPrefix(String(format: "%012llx", UInt64(1_795_594_920_000)).prefix(8)))
        #expect(Array(v7)[14] == "7")
        #expect("89ab".contains(Array(v7)[19]))
        #expect(Self.candidates("GUID()") == texts)
        #expect(Self.candidates("uuid(x)").isEmpty)
    }

    @Test("hex(…)・rgb(…) で色の書き方を出す")
    func colors() {
        #expect(Self.candidates("hex(dadada)") == ["#dadada", "rgb(218, 218, 218)", "hsl(0, 0%, 85%)"])
        #expect(Self.candidates("hex(#3B82F6)") == ["#3b82f6", "rgb(59, 130, 246)", "hsl(217, 91%, 60%)"])
        #expect(Self.candidates("hex(fff)") == ["#ffffff", "rgb(255, 255, 255)", "hsl(0, 0%, 100%)"])
        #expect(Self.candidates("rgb(59, 130, 246)") == ["#3b82f6", "rgb(59, 130, 246)", "hsl(217, 91%, 60%)"])
        #expect(Self.candidates("hex(zzzzzz)").isEmpty)
        #expect(Self.candidates("rgb(300,0,0)").isEmpty)
    }

    @Test("unix(…) は桁数で秒・ミリ秒・マイクロ秒・ナノ秒を見分け、ローカルと UTC の ISO 8601 を出す")
    func unix() {
        let expected = ["2026-11-25T17:22:00+09:00", "2026-11-25T08:22:00Z"]
        #expect(Self.candidates("unix(1795594920)") == expected)
        #expect(Self.candidates("unix(1795594920000)") == expected)
        #expect(Self.candidates("unix(1795594920000000)") == expected)
        #expect(Self.candidates("epoch(1795594920000000000)") == expected)
        #expect(Self.candidates("unix(12345678901)").isEmpty)
    }

    @Test("iso()・unix() で今の日時を出す")
    func now() {
        #expect(Self.candidates("iso()") == ["2026-11-25T17:22:00+09:00", "2026-11-25T08:22:00Z"])
        #expect(Self.candidates("unix()") == ["1795594920", "1795594920000"])
    }

    @Test("書き方に合わないものは候補を出さない")
    func notTrigger() {
        for typed in ["uuid", "uuid(", "foo()", "kyouha", "hex(dadada) wo", "uuid()x"] {
            #expect(!ComputedCandidates.isTrigger(typed: typed), "\(typed)")
            #expect(Self.candidates(typed).isEmpty, "\(typed)")
        }
        #expect(ComputedCandidates.isTrigger(typed: "uuid()"))
        #expect(!ComputedCandidates.isTrigger(typed: "foo()"))
    }
}

@MainActor
@Suite("計算した候補（実際の変換）")
struct SegmentsManagerComputedCandidatesTests {
    private static let fixedUUID = UUID(uuidString: "0F8FAD5B-D9CB-469F-A165-70867728950E")!

    private static func manager(panel: Bool, enabled: Bool = true) -> SegmentsManager {
        SegmentsManager(
            kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
            applicationDirectoryURL: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
            containerURL: nil,
            context: .init(useZenzai: false, forceLiveConversionPanel: panel, forceComputedCandidates: enabled, makeUUID: { fixedUUID })
        )
    }

    private static func type(_ manager: SegmentsManager, _ text: String) {
        for character in text {
            manager.insertAtCursorPosition(String(character), inputStyle: .roman2kana)
        }
    }

    @Test("候補ウィンドウでは、計算した候補が先頭に並ぶ")
    func candidateWindow() {
        let manager = Self.manager(panel: false)
        Self.type(manager, "uuid()")
        manager.requestSetCandidateWindowState(visible: true)
        guard case let .selecting(candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
            Issue.record("候補ウィンドウが出ない")
            return
        }
        #expect(candidates.first?.text == "0f8fad5b-d9cb-469f-a165-70867728950e")
    }

    @Test("変換パネルでは、打ったとおりの英字の 1 つの文節になり、候補に計算した候補が並ぶ")
    func panel() {
        let manager = Self.manager(panel: true)
        Self.type(manager, "hex(dadada)")
        #expect(manager.getLiveConversionClauses().map(\.surface) == ["hex(dadada)"])
        let texts = manager.getLiveConversionPanelModel().candidateList?.items.map(\.text) ?? []
        #expect(texts.contains("#dadada"))
        #expect(texts.contains("rgb(218, 218, 218)"))
    }

    @Test("設定がオフなら候補を出さない")
    func disabled() {
        let manager = Self.manager(panel: false, enabled: false)
        Self.type(manager, "uuid()")
        manager.requestSetCandidateWindowState(visible: true)
        guard case let .selecting(candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
            return
        }
        #expect(!candidates.contains { $0.text == "0f8fad5b-d9cb-469f-a165-70867728950e" })
    }
}
