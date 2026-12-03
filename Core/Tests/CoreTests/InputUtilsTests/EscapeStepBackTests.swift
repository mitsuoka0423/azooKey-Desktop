import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@Suite("InputState：入力中の Esc")
struct InputStateEscapeTests {
    @Test("入力中の Esc は、一段戻すか取り消すかをアプリに任せる")
    func composingEscape() {
        let (action, callback) = InputState.composing.event(
            eventCore: KeyEventCore(modifierFlags: [], characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", keyCode: 53),
            userAction: .escape,
            inputLanguage: .japanese,
            liveConversionEnabled: true,
            enableDebugWindow: false,
            enableSuggestion: false
        )
        guard case .stepBackOrStopComposition = action, case .fallthrough = callback else {
            Issue.record("Expected stepBackOrStopComposition, got \(action), \(callback)")
            return
        }
    }
}

@MainActor
@Suite("Esc の段階戻し（実際の変換）")
struct EscapeStepBackTests {
    private static func manager(panel: Bool, enabled: Bool = true) -> SegmentsManager {
        SegmentsManager(
            kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
            applicationDirectoryURL: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
            containerURL: nil,
            context: .init(useZenzai: false, forceLiveConversionPanel: panel, forceEscapeStepBack: enabled)
        )
    }

    private static func type(_ manager: SegmentsManager, _ text: String) {
        for character in text {
            manager.insertAtCursorPosition(String(character), inputStyle: .roman2kana)
        }
    }

    private static func shown(_ manager: SegmentsManager) -> String {
        manager.getCurrentMarkedText(inputState: .composing).map(\.content).joined()
    }

    @Test("変換 → ひらがな → 打ったローマ字 → 取り消し（呼び出し側）の順に戻る", arguments: [false, true])
    func steps(panel: Bool) {
        let manager = Self.manager(panel: panel)
        Self.type(manager, "kyouhaiitenki")
        #expect(Self.shown(manager) != "きょうはいいてんき")
        #expect(manager.stepBackComposition())
        #expect(Self.shown(manager) == "きょうはいいてんき")
        #expect(manager.stepBackComposition())
        #expect(Self.shown(manager) == "kyouhaiitenki")
        #expect(!manager.stepBackComposition())
    }

    @Test("戻したあとに確定すると、見せている文字列を確定する")
    func commitAfterStepBack() {
        let manager = Self.manager(panel: true)
        Self.type(manager, "kyouhaiitenki")
        _ = manager.stepBackComposition()
        #expect(manager.commitMarkedText(inputState: .composing) == "きょうはいいてんき")
    }

    @Test("戻したあとに打ち足すと、ふだんの表示に戻る")
    func typeAfterStepBack() {
        let manager = Self.manager(panel: false)
        Self.type(manager, "kyouha")
        _ = manager.stepBackComposition()
        _ = manager.stepBackComposition()
        #expect(Self.shown(manager) == "kyouha")
        Self.type(manager, "iitenki")
        #expect(Self.shown(manager) != "kyouhaiitenki")
        #expect(Self.shown(manager) != "きょうはいいてんき")
    }

    @Test("変換パネルでは、Esc はパネルで受けず、全体を戻す")
    func panelEscape() {
        let manager = Self.manager(panel: true)
        Self.type(manager, "kyouhaiitenki")
        #expect(manager.handleLiveConversionPanelKey(.escape) == .notHandled)
    }

    @Test("設定がオフなら戻さない（呼び出し側が今までどおり取り消す）")
    func disabled() {
        let manager = Self.manager(panel: false, enabled: false)
        Self.type(manager, "kyouha")
        #expect(!manager.stepBackComposition())
        let panel = Self.manager(panel: true, enabled: false)
        Self.type(panel, "kyouhaiitenki")
        #expect(panel.handleLiveConversionPanelKey(.escape) == .handled)
    }
}
