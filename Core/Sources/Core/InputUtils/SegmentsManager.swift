import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

public final class SegmentsManager {
    private static let textReplacer = TextReplacer.withDefaultEmojiDictionary()

    public init(
        kanaKanjiConverter: KanaKanjiConverter,
        applicationDirectoryURL: URL,
        containerURL: URL?,
        context: Context = Context()
    ) {
        self.kanaKanjiConverter = kanaKanjiConverter
        self.conversionSessionID = kanaKanjiConverter.createSession()
        self.applicationDirectoryURL = applicationDirectoryURL
        self.containerURL = containerURL
        self.context = context
    }

    /// テストなどの設定注入のための型。外部には設定を露出させない。
    public struct Context {
        public init() {}
        public init(
            useZenzai: Bool,
            resourcesDirectoryURL: URL? = nil,
            forceLiveConversionPanel: Bool = false,
            forceComputedCandidates: Bool = false,
            forceEscapeStepBack: Bool = false,
            now: @escaping () -> Date = Date.init,
            makeUUID: @escaping () -> UUID = UUID.init
        ) {
            self.useZenzai = useZenzai
            self.resourcesDirectoryURL = resourcesDirectoryURL
            self.forceLiveConversionPanel = forceLiveConversionPanel
            self.forceComputedCandidates = forceComputedCandidates
            self.forceEscapeStepBack = forceEscapeStepBack
            self.now = now
            self.makeUUID = makeUUID
        }

        var useZenzai: Bool = true
        var resourcesDirectoryURL: URL?
        /// 設定に関わらず変換パネルをオンとして扱う（テスト用）
        var forceLiveConversionPanel = false
        /// 設定に関わらず計算した候補を出す（テスト用）
        var forceComputedCandidates = false
        /// 設定に関わらず Esc で一段ずつ戻す（テスト用）
        var forceEscapeStepBack = false
        /// 日時の候補に使う今の時刻（テストで固定するため）
        var now: () -> Date = Date.init
        /// 計算した候補の UUID の元（テストで固定するため）
        var makeUUID: () -> UUID = UUID.init
    }

    public weak var delegate: (any SegmentManagerDelegate)?
    /// 確定したときに、変換の記録（入力記録）を受け取る。記録しないときは nil のままにする
    public var onConversionCommitted: ((InputJournal.ConversionEntry) -> Void)?
    private let kanaKanjiConverter: KanaKanjiConverter
    private let conversionSessionID: KanaKanjiConverter.ConversionSessionID

    deinit {
        self.kanaKanjiConverter.removeSession(self.conversionSessionID)
        if let clauseConversionSessionID {
            self.kanaKanjiConverter.removeSession(clauseConversionSessionID)
        }
        if let readingConversionSessionID {
            self.kanaKanjiConverter.removeSession(readingConversionSessionID)
        }
    }

    /// 辞書・モデルは共有し、変換中の状態は入力セッションごとに分離する。
    @MainActor
    private func withConverter<Result>(_ operation: (KanaKanjiConverter) -> Result) -> Result {
        do {
            return try self.kanaKanjiConverter.withSession(self.conversionSessionID) {
                operation(self.kanaKanjiConverter)
            }
        } catch {
            // このセッションを破棄するのは自分自身のdeinitだけ。
            preconditionFailure("SegmentsManager lost its conversion session: \(error)")
        }
    }
    private let applicationDirectoryURL: URL
    private let containerURL: URL?
    private let context: Context

    private var composingText: ComposingText = ComposingText()
    private var lastInputStyle: InputStyle = .direct

    private var liveConversionEnabled: Bool {
        Config.LiveConversion().value
    }
    private var zenzaiPersonalizationLevel: Config.ZenzaiPersonalizationLevel.Value {
        Config.ZenzaiPersonalizationLevel().value
    }
    private var rawCandidates: ConversionResult?

    private var liveConversionPanelEnabled: Bool {
        (self.context.forceLiveConversionPanel || Config.LiveConversionPanel().value) && self.liveConversionEnabled
    }
    /// 日本語と英語の混在入力に使う英単語の辞書引き。`nil` なら混在入力の見分けをしない
    public var englishWordChecker: (any EnglishWordChecker)? {
        didSet {
            self.cachingEnglishWordChecker = self.englishWordChecker.map(CachingEnglishWordChecker.init(base:))
        }
    }
    private var cachingEnglishWordChecker: CachingEnglishWordChecker?
    /// 英単語の自動判定を利用者が直した結果を保存する場所。`nil` なら覚えない（テストでは指定したときだけ覚える）
    /// 英単語の自動判定に使う学習したモデル。`nil` なら規則で見分ける（docs/mixed-input-model/plan.md）
    public var mixedInputTagger: MixedInputTagger?
    public var mixedInputOverridesDirectory: URL? {
        didSet {
            self.reloadMixedInputOverrides()
        }
    }
    /// 英単語の自動判定を利用者が直した結果
    private var mixedInputOverrides = MixedInputOverrides()
    /// 打った文字を全部日本語として読んで変換するためのセッション。混在入力の見分けに使う
    private var readingConversionSessionID: KanaKanjiConverter.ConversionSessionID?
    /// 変換パネルのキー操作による状態（選んだ文節の表記など）
    private var liveConversionPanelState = LiveConversionPanelState()
    /// 文節の読みごとの辞書変換の候補。変換パネルの候補リストに使い回す
    private var clauseCandidatesCache: [String: [LiveConversionConfidence.ScoredCandidate]] = [:]
    /// 候補ごとの意味の手がかりの出典
    private let hintProvider: any LiveConversionHintProvider = BundledLiveConversionHintProvider()
    /// 文節の候補を作るための変換セッション。本文の変換のキャッシュを壊さないよう分ける
    private var clauseConversionSessionID: KanaKanjiConverter.ConversionSessionID?

    private var selectionIndex: Int?
    private var didExperienceSegmentEdition = false
    private var lastOperation: Operation = .other {
        didSet {
            // 入力を変えたら、Esc で戻した表示も元に戻す
            self.stepBackStage = .none
        }
    }
    /// Esc で一段ずつ戻したときの表示
    private var stepBackStage: StepBackStage = .none

    private enum StepBackStage: Sendable {
        /// 戻していない
        case none
        /// ひらがな（読み）を見せる
        case reading
        /// 打ったローマ字を見せる
        case typed
    }
    private var shouldShowCandidateWindow = false

    private var isShowingAdditionalCandidates = false
    private var additionalCandidates: [CandidatePresentation] = []
    private var showingAdditionalCandidateCount = 0
    private var isFixingAdditionalCandidateTop = false

    private var shouldShowDebugCandidateWindow: Bool = false
    private var debugCandidates: [Candidate] = []

    private var replaceSuggestions: [Candidate] = []
    private var suggestSelectionIndex: Int?
    private var backspaceAdjustedPredictionCandidate: PredictionCandidate?
    private var backspaceTypoCorrectionLock: BackspaceTypoCorrectionLock?

    public struct PredictionCandidate: Sendable, Equatable {
        public var displayText: String
        public var appendText: String
        public var deleteCount: Int = 0
    }

    struct BackspaceTypoCorrectionLock: Sendable {
        var displayText: String
        var targetReading: String
    }

    public func makeCandidatePresentations(_ candidates: [Candidate]) -> [CandidatePresentation] {
        let additionalPresentations = self.additionalCandidatePresentationsForSelectionIndex
        return candidates.indices.map { index in
            if index < additionalPresentations.count {
                return .init(candidate: candidates[index], displayContext: additionalPresentations[index].displayContext)
            }
            return .init(candidate: candidates[index])
        }
    }

    private lazy var zenzaiPersonalizationMode: ConvertRequestOptions.ZenzaiMode.PersonalizationMode? = self.getZenzaiPersonalizationMode()

    private func getZenzaiPersonalizationMode() -> ConvertRequestOptions.ZenzaiMode.PersonalizationMode? {
        let alpha = self.zenzaiPersonalizationLevel.alpha
        // オフなので。
        if alpha == 0 {
            return nil
        }
        guard let containerURL else {
            self.appendDebugMessage("❌ Failed to get container URL.")
            return nil
        }

        let base = self.resourcesDirectoryURL.appendingPathComponent("lm", isDirectory: false).path
        let personal = containerURL.appendingPathComponent("Library/Application Support/p13n_v1").path + "/lm"
        // check personal lm existence
        guard [
            FileManager.default.fileExists(atPath: personal + "_c_abc.marisa"),
            FileManager.default.fileExists(atPath: personal + "_r_xbx.marisa"),
            FileManager.default.fileExists(atPath: personal + "_u_abx.marisa"),
            FileManager.default.fileExists(atPath: personal + "_u_xbc.marisa")
        ].allSatisfy(\.self) else {
            self.appendDebugMessage("❌ Seems like there is missing marisa file for prefix \(personal)")
            return nil
        }

        return .init(baseNgramLanguageModel: base, personalNgramLanguageModel: personal, alpha: alpha)
    }

    private enum Operation: Sendable {
        case insert
        case delete
        case editSegment
        case other
    }

    private enum ContextLength {
        static let conversion = 30
    }

    public func appendDebugMessage(_ string: String) {
        self.debugCandidates.insert(
            Candidate(
                text: string.replacingOccurrences(of: "\n", with: "\\n"),
                value: 0,
                composingCount: .surfaceCount(0),
                lastMid: 0,
                data: []
            ),
            at: 0
        )
        while self.debugCandidates.count > 100 {
            self.debugCandidates.removeLast()
        }
    }

    private func zenzaiMode(
        leftSideContext: String?,
        rightSideContext: String?,
        requestRichCandidates: Bool
    ) -> ConvertRequestOptions.ZenzaiMode {
        if !self.context.useZenzai {
            return .off
        }
        return .on(
            weight: self.resourcesDirectoryURL.appendingPathComponent("ggml-model-Q5_K_M.gguf", isDirectory: false),
            inferenceLimit: Config.ZenzaiInferenceLimit().value,
            requestRichCandidates: requestRichCandidates,
            personalizationMode: self.zenzaiPersonalizationMode,
            versionDependentMode: .v3(
                .init(
                    profile: Config.ZenzaiProfile().value,
                    leftSideContext: leftSideContext,
                    rightSideContext: rightSideContext,
                    enableAlignmentSeparator: true,
                    )
            )
        )
    }

    private var resourcesDirectoryURL: URL {
        if let resourcesDirectoryURL = self.context.resourcesDirectoryURL {
            return resourcesDirectoryURL
        }
        if let resourceURL = Bundle.main.resourceURL {
            return resourceURL
        }
        return Bundle.main.bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
    }

    private var metadata: ConvertRequestOptions.Metadata {
        if let tag = PackageMetadata.gitTag {
            .init(versionString: "azooKey on macOS (\(tag))")
        } else if let commit = PackageMetadata.gitCommit {
            .init(versionString: "azooKey on macOS (\(commit.prefix(7)))")
        } else {
            .init(versionString: "azooKey on macOS (unknown version)")
        }
    }

    private func options(
        leftSideContext: String?,
        rightSideContext: String?,
        requestRichCandidates: Bool,
        requireJapanesePrediction: ConvertRequestOptions.PredictionMode,
        requireEnglishPrediction: ConvertRequestOptions.PredictionMode,
        useZenzai: Bool = true
    ) -> ConvertRequestOptions {
        .init(
            requireJapanesePrediction: requireJapanesePrediction,
            requireEnglishPrediction: requireEnglishPrediction,
            keyboardLanguage: .ja_JP,
            englishCandidateInRoman2KanaInput: false,
            fullWidthRomanCandidate: true,
            learningType: Config.Learning().value.learningType,
            memoryDirectoryURL: self.azooKeyMemoryDir,
            sharedContainerURL: CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: self.azooKeyMemoryDir),
            textReplacer: Self.textReplacer,
            specialCandidateProviders: KanaKanjiConverter.defaultSpecialCandidateProviders,
            zenzaiMode: useZenzai ? self.zenzaiMode(
                leftSideContext: leftSideContext,
                rightSideContext: rightSideContext,
                requestRichCandidates: requestRichCandidates
            ) : .off,
            experimentalZenzaiPredictiveInput: true,
            typoCorrectionMode: .automatic,
            metadata: self.metadata
        )
    }

    private func hasDebugTypoCorrectionWeights() -> Bool {
        DebugTypoCorrectionWeights.hasRequiredWeightFiles(modelDirectoryURL: self.downloadedInputN5LMDir)
    }

    public var azooKeyMemoryDir: URL {
        self.applicationDirectoryURL
    }

    public var downloadedInputN5LMDir: URL {
        DebugTypoCorrectionWeights.modelDirectoryURL(
            azooKeyApplicationSupportDirectoryURL: self.applicationDirectoryURL.deletingLastPathComponent()
        )
    }

    @MainActor
    public func activate() {
        self.reloadMixedInputOverrides()
        self.shouldShowCandidateWindow = false
        self.backspaceAdjustedPredictionCandidate = nil
        self.backspaceTypoCorrectionLock = nil
        self.lastInputStyle = .direct
        self.zenzaiPersonalizationMode = self.getZenzaiPersonalizationMode()
    }

    @MainActor
    public func reloadUserDictionary() {
        self.withConverter { converter in
            converter.updateUserDictionaryURL(
                CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: self.azooKeyMemoryDir),
                forceReload: true
            )
        }
    }

    @MainActor
    public func resetLearningData() {
        self.withConverter { $0.resetMemory() }
    }

    @MainActor
    public func deactivate(flushLearningData: Bool = true) {
        self.withConverter { $0.stopComposition() }
        if flushLearningData {
            self.withConverter { $0.commitUpdateLearningData() }
        }
        self.rawCandidates = nil
        self.didExperienceSegmentEdition = false
        self.lastOperation = .other
        self.composingText.stopComposition()
        self.shouldShowCandidateWindow = false
        self.selectionIndex = nil
        self.resetAdditionalCandidates()
        self.backspaceAdjustedPredictionCandidate = nil
        self.backspaceTypoCorrectionLock = nil
        self.lastInputStyle = .direct
        self.resetLiveConversionPanel()
    }

    @MainActor
    /// この入力を打ち切る
    public func stopComposition() {
        self.composingText.stopComposition()
        self.withConverter { $0.stopComposition() }
        self.rawCandidates = nil
        self.didExperienceSegmentEdition = false
        self.lastOperation = .other
        self.shouldShowCandidateWindow = false
        self.selectionIndex = nil
        self.resetAdditionalCandidates()
        self.backspaceAdjustedPredictionCandidate = nil
        self.backspaceTypoCorrectionLock = nil
        self.lastInputStyle = .direct
        self.resetLiveConversionPanel()
    }

    @MainActor
    /// 日本語入力自体をやめる
    public func stopJapaneseInput() {
        self.rawCandidates = nil
        self.didExperienceSegmentEdition = false
        self.lastOperation = .other
        self.withConverter { $0.commitUpdateLearningData() }
        self.shouldShowCandidateWindow = false
        self.selectionIndex = nil
        self.resetAdditionalCandidates()
        self.backspaceAdjustedPredictionCandidate = nil
        self.backspaceTypoCorrectionLock = nil
        self.lastInputStyle = .direct
        self.resetLiveConversionPanel()
    }

    /// 変換キーを押したタイミングで入力の区切りを示す
    @MainActor
    public func insertCompositionSeparator(inputStyle: InputStyle, skipUpdate: Bool = false) {
        guard self.composingText.input.last?.piece != .compositionSeparator else {
            // すでに末尾がcompositionSeparatorの場合は何もしない
            return
        }
        self.lastInputStyle = inputStyle
        self.composingText.insertAtCursorPosition([.init(piece: .compositionSeparator, inputStyle: inputStyle)])
        self.lastOperation = .insert
        if !skipUpdate {
            self.updateRawCandidate()
        }
    }

    @MainActor
    public func insertAtCursorPosition(_ string: String, inputStyle: InputStyle) {
        self.lastInputStyle = inputStyle
        self.composingText.insertAtCursorPosition(string, inputStyle: inputStyle)
        self.lastOperation = .insert
        self.liveConversionPanelState.didEditText()
        self.applyMixedInputDetection()
        // ライブ変換がオフの場合は変換候補ウィンドウを出したい
        self.shouldShowCandidateWindow = !self.liveConversionEnabled
        self.updateRawCandidate()
    }

    @MainActor
    public func insertAtCursorPosition(pieces: [InputPiece], inputStyle: InputStyle) {
        self.lastInputStyle = inputStyle
        self.composingText.insertAtCursorPosition(pieces.map { .init(piece: $0, inputStyle: inputStyle) })
        self.lastOperation = .insert
        self.liveConversionPanelState.didEditText()
        self.applyMixedInputDetection()
        // ライブ変換がオフの場合は変換候補ウィンドウを出したい
        self.shouldShowCandidateWindow = !self.liveConversionEnabled
        self.updateRawCandidate()
    }

    @MainActor
    public func editSegment(count: Int) {
        // 現在選ばれているprefix candidateが存在する場合、まずそれに合わせてカーソルを移動する
        if let selectionIndex, let candidates, candidates.indices.contains(selectionIndex) {
            var afterComposingText = self.composingText
            afterComposingText.prefixComplete(composingCount: candidates[selectionIndex].composingCount)
            let prefixCount = self.composingText.convertTarget.count - afterComposingText.convertTarget.count
            _ = self.composingText.moveCursorFromCursorPosition(count: -self.composingText.convertTargetCursorPosition + prefixCount)
        }
        if count > 0 {
            if self.composingText.isAtEndIndex && !self.didExperienceSegmentEdition {
                // 現在のカーソルが右端にある場合、左端の次に移動する
                _ = self.composingText.moveCursorFromCursorPosition(count: -self.composingText.convertTargetCursorPosition + count)
            } else {
                // それ以外の場合、右に広げる
                _ = self.composingText.moveCursorFromCursorPosition(count: count)
            }
        } else {
            _ = self.composingText.moveCursorFromCursorPosition(count: count)
        }
        if self.composingText.isAtStartIndex {
            // 最初にある場合は一つ右に進める
            _ = self.composingText.moveCursorFromCursorPosition(count: 1)
        }
        self.lastOperation = .editSegment
        self.didExperienceSegmentEdition = true
        self.shouldShowCandidateWindow = true
        self.selectionIndex = nil
        self.updateRawCandidate()
    }

    @MainActor
    public func deleteBackwardFromCursorPosition(count: Int = 1) {
        var previousComposingText = self.composingText.prefixToCursorPosition()
        if !self.composingText.isAtEndIndex {
            // 右端に持っていく
            _ = self.composingText.moveCursorFromCursorPosition(count: self.composingText.convertTarget.count - self.composingText.convertTargetCursorPosition)
            // 一度segmentの編集状態もリセットにする
            self.didExperienceSegmentEdition = false
            previousComposingText = self.composingText.prefixToCursorPosition()
        }
        self.composingText.deleteBackwardFromCursorPosition(count: count)
        self.lastOperation = .delete
        self.liveConversionPanelState.didEditText()
        self.applyMixedInputDetection()
        // ライブ変換がオフの場合は変換候補ウィンドウを出したい
        self.shouldShowCandidateWindow = !self.liveConversionEnabled
        self.updateRawCandidate()
        guard Config.DebugTypoCorrection().value && self.hasDebugTypoCorrectionWeights() else {
            self.backspaceAdjustedPredictionCandidate = nil
            self.backspaceTypoCorrectionLock = nil
            return
        }
        let currentConvertTarget = self.composingText.convertTarget
        guard count == 1 else {
            self.backspaceAdjustedPredictionCandidate = nil
            self.backspaceTypoCorrectionLock = nil
            return
        }
        if let lock = self.backspaceTypoCorrectionLock {
            self.backspaceAdjustedPredictionCandidate = Self.makeBackspaceTypoCorrectionPredictionCandidate(
                currentConvertTarget: currentConvertTarget,
                targetReading: lock.targetReading,
                displayText: lock.displayText
            )
            if self.backspaceAdjustedPredictionCandidate == nil {
                self.backspaceTypoCorrectionLock = nil
            }
            return
        }
        self.backspaceTypoCorrectionLock = self.lmBasedBackspaceTypoCorrectionLock(previousComposingText: previousComposingText)
        if let lock = self.backspaceTypoCorrectionLock {
            self.backspaceAdjustedPredictionCandidate = Self.makeBackspaceTypoCorrectionPredictionCandidate(
                currentConvertTarget: currentConvertTarget,
                targetReading: lock.targetReading,
                displayText: lock.displayText
            )
        } else {
            self.backspaceAdjustedPredictionCandidate = nil
        }
    }

    @MainActor
    public func forgetMemory() {
        if let selectedCandidate {
            self.withConverter { $0.forgetMemory(selectedCandidate) }
            self.appendDebugMessage("\(#function): forget \(selectedCandidate.data.map {$0.word})")
        }
    }

    private var candidates: [Candidate]? {
        guard let rawCandidates = self.rawCandidatesList else {
            return self.isShowingAdditionalCandidates
                ? self.additionalCandidatesForSelectionIndex
                : nil
        }
        return self.isShowingAdditionalCandidates
            ? self.additionalCandidatesForSelectionIndex + rawCandidates
            : rawCandidates
    }

    private var rawCandidatesList: [Candidate]? {
        guard let rawCandidates = self.engineCandidatesList else {
            return nil
        }
        let computed = self.computedCandidates()
        let texts = Set(computed.map(\.text))
        // 計算した候補は先頭に置く（打った書き方そのものを日本語として読んだ候補は役に立たないため）
        return computed + Self.inserting(self.dateTimeCandidates(), into: rawCandidates).filter { !texts.contains($0.text) }
    }

    /// 日時の候補は、今の候補の 3 番目から入れる。同じ表記の候補は日時の側に寄せる
    private static func inserting(_ dateTimeCandidates: [Candidate], into candidates: [Candidate]) -> [Candidate] {
        guard !dateTimeCandidates.isEmpty else {
            return candidates
        }
        let texts = Set(dateTimeCandidates.map(\.text))
        var result = candidates.filter { !texts.contains($0.text) }
        result.insert(contentsOf: dateTimeCandidates, at: min(2, result.count))
        return result
    }

    /// 「きょう」「いま」など、打った読み全体が日時の読みのときの日時の候補
    private func dateTimeCandidates() -> [Candidate] {
        guard Config.DateTimeCandidates().value, !self.didExperienceSegmentEdition else {
            return []
        }
        let reading = self.composingText.convertTarget
        return DateTimeCandidates.candidates(reading: reading, now: self.context.now()).map { text in
            Candidate(
                text: text,
                value: 0,
                composingCount: .inputCount(self.composingText.input.count),
                lastMid: MIDData.一般.mid,
                data: [DicdataElement(word: text, ruby: reading.toKatakana(), cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: 0)],
                // 日時は毎回変わるので学習しない
                isLearningTarget: false
            )
        }
    }

    private var computedCandidatesEnabled: Bool {
        self.context.forceComputedCandidates || Config.ComputedCandidates().value
    }

    private var escapeStepBackEnabled: Bool {
        self.context.forceEscapeStepBack || Config.EscapeStepBack().value
    }

    /// Esc で一段ずつ戻す（変換 → ひらがな → 打ったローマ字）。戻せないとき（もう打ったローマ字を見せている、
    /// 設定がオフ）は `false` を返し、呼び出し側が入力を取り消す
    @MainActor
    public func stepBackComposition() -> Bool {
        guard self.escapeStepBackEnabled, !self.composingText.isEmpty else {
            return false
        }
        let typed = self.wholeTypedText()
        let reading = self.composingText.convertTarget
        let shown = self.getCurrentMarkedText(inputState: .composing).map(\.content).joined()
        let next: StepBackStage? = switch self.stepBackStage {
        case .none where shown != reading:
            .reading
        case .none, .reading:
            typed != nil && typed != shown ? StepBackStage.typed : nil
        case .typed:
            nil
        }
        guard let next else {
            return false
        }
        self.stepBackStage = next
        self.liveConversionPanelState = LiveConversionPanelState()
        return true
    }

    /// Esc で戻したときに見せる文字列。戻していなければ `nil`
    private var steppedBackText: String? {
        switch self.stepBackStage {
        case .none:
            nil
        case .reading:
            self.composingText.convertTarget
        case .typed:
            self.wholeTypedText() ?? self.composingText.convertTarget
        }
    }

    /// 打ったキーの並び全体。変換キーの区切りなどが入っているときは `nil`
    private func wholeTypedText() -> String? {
        var typed = ""
        for element in self.composingText.input {
            guard let character = Self.typedCharacter(element.piece) else {
                return nil
            }
            typed.append(character)
        }
        return typed
    }

    /// `uuid()`・`hex(dadada)` など、打ったキーの並び全体が計算した候補を出す書き方のときの候補の文字列
    private func computedCandidateTexts() -> [String] {
        guard self.computedCandidatesEnabled, !self.didExperienceSegmentEdition, let typed = self.wholeTypedText() else {
            return []
        }
        return ComputedCandidates.candidates(typed: typed, now: self.context.now(), makeUUID: self.context.makeUUID)
    }

    private func computedCandidates() -> [Candidate] {
        let reading = self.composingText.convertTarget
        return self.computedCandidateTexts().map { text in
            Candidate(
                text: text,
                value: 0,
                composingCount: .inputCount(self.composingText.input.count),
                lastMid: MIDData.一般.mid,
                data: [DicdataElement(word: text, ruby: reading.toKatakana(), cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: 0)],
                // 毎回変わるので学習しない
                isLearningTarget: false
            )
        }
    }

    /// 変換パネルで、打ったキーの並び全体が計算した候補を出す書き方になったら、全体を英字のまま渡す（「うういd（）」ではなく「uuid()」）
    private func applyComputedCandidateTrigger() -> Bool {
        guard self.liveConversionPanelEnabled,
              self.computedCandidatesEnabled,
              self.lastInputStyle != .direct,
              self.composingText.isAtEndIndex,
              let typed = self.wholeTypedText(),
              ComputedCandidates.isTrigger(typed: typed) else {
            return false
        }
        let elements = self.composingText.input
        guard elements.contains(where: { $0.inputStyle != .direct }) else {
            return true
        }
        var rebuilt = ComposingText()
        rebuilt.insertAtCursorPosition(elements.map { .init(piece: $0.piece, inputStyle: .direct) })
        self.composingText = rebuilt
        return true
    }

    private var engineCandidatesList: [Candidate]? {
        guard let rawCandidates else {
            return nil
        }
        if !self.didExperienceSegmentEdition {
            if rawCandidates.firstClauseResults.contains(where: { self.composingText.isWholeComposingText(composingCount: $0.composingCount) }) {
                // firstClauseCandidateがmainResultsと同じサイズの場合は、何もしない方が良い
                return rawCandidates.mainResults
            } else {
                // 変換範囲がエディットされていない場合
                let seenAsFirstClauseResults = rawCandidates.firstClauseResults.mapSet(transform: \.text)
                return rawCandidates.firstClauseResults + rawCandidates.mainResults.filter {
                    !seenAsFirstClauseResults.contains($0.text)
                }
            }
        } else {
            return rawCandidates.mainResults
        }
    }

    private var candidateOffsetByAdditionalCandidates: Int {
        self.isShowingAdditionalCandidates ? self.showingAdditionalCandidateCount : 0
    }

    private var additionalCandidatesForSelectionIndex: [Candidate] {
        self.additionalCandidatePresentationsForSelectionIndex.map(\.candidate)
    }

    private var additionalCandidatePresentationsForSelectionIndex: [CandidatePresentation] {
        guard self.isShowingAdditionalCandidates else {
            return []
        }
        guard self.candidateOffsetByAdditionalCandidates > 0 else {
            return []
        }
        return Array(self.additionalCandidates.suffix(self.candidateOffsetByAdditionalCandidates))
    }

    public var convertTarget: String {
        self.composingText.convertTarget
    }

    public var isEmpty: Bool {
        self.composingText.isEmpty
    }

    public func getCleanLeftSideContext(maxCount: Int) -> String? {
        self.delegate?.getLeftSideContext(maxCount: maxCount).map {
            var last = $0.split(separator: "\n", omittingEmptySubsequences: false).last ?? $0[...]
            // 前方の空白を削除する
            while last.first?.isWhitespace ?? false {
                last = last.dropFirst()
            }
            return String(last)
        }
    }

    public func getCleanRightSideContext(maxCount: Int) -> String? {
        self.delegate?.getRightSideContext(maxCount: maxCount).map {
            var first = $0.split(separator: "\n", omittingEmptySubsequences: false).first ?? $0[...]
            // 後方の空白を削除する
            while first.last?.isWhitespace ?? false {
                first = first.dropLast()
            }
            return String(first)
        }
    }

    /// Updates the `self.rawCandidates` based on the current input context.
    ///
    /// This function is responsible for handling candidate conversion,
    /// taking into account partial confirmations and optionally fetching rich candidates.
    /// It also allows an override for the left-side context when necessary.
    ///
    /// - Parameters:
    ///   - requestRichCandidates: A Boolean flag indicating whether to fetch rich candidates (default is `false`). Generating rich candidates takes longer time.
    ///   - forcedLeftSideContext: An optional string that overrides the left-side context (default is `nil`).
    ///
    /// - Note:
    ///   This function is executed on the `@MainActor` to ensure UI consistency.
    @MainActor private func updateRawCandidate(
        requestRichCandidates: Bool = false,
        forcedLeftSideContext: String? = nil,
        forcedRightSideContext: String? = nil
    ) {
        if self.lastOperation != .delete {
            self.backspaceAdjustedPredictionCandidate = nil
            self.backspaceTypoCorrectionLock = nil
        }
        self.resetAdditionalCandidates()
        // 不要
        if composingText.isEmpty {
            self.rawCandidates = nil
            self.withConverter { $0.stopComposition() }
            return
        }
        let leftSideContext = forcedLeftSideContext ?? self.getCleanLeftSideContext(maxCount: ContextLength.conversion)
        let rightSideContext = forcedRightSideContext ?? self.getCleanRightSideContext(maxCount: ContextLength.conversion)
        let result = self.withConverter { converter in
            converter.requestCandidates(
                self.composingText,
                options: options(
                    leftSideContext: leftSideContext,
                    rightSideContext: rightSideContext,
                    requestRichCandidates: requestRichCandidates,
                    requireJapanesePrediction: Config.DebugPredictiveTyping().value ? .manualMix : .disabled,
                    requireEnglishPrediction: Config.DebugPredictiveTyping().value ? .manualMix : .disabled
                )
            )
        }
        self.rawCandidates = result
        // 削除のあとは本文がひらがなに戻るだけなので、選んだ表記は次の変換まで残す
        if self.lastOperation != .delete {
            self.liveConversionPanelState.dropOverrides(notMatching: self.baseLiveConversionClauses())
        }
    }

    @MainActor public func update(requestRichCandidates: Bool) {
        self.updateRawCandidate(requestRichCandidates: requestRichCandidates)
        self.shouldShowCandidateWindow = true
    }

    /// - note: 画面更新との整合性を保つため、この関数の実行前に左文脈を取得し、これを引数として与える
    @MainActor public func prefixCandidateCommited(_ candidate: Candidate, leftSideContext: String) {
        self.recordConversion(
            reading: candidate.data.map(\.ruby).joined(),
            text: candidate.text,
            leftContext: leftSideContext,
            commit: .candidate
        )
        self.completePrefixCandidate(candidate, leftSideContext: leftSideContext)
    }

    /// 変換の記録を渡す
    private func recordConversion(reading: String, text: String, leftContext: String?, commit: InputJournal.ConversionEntry.Commit, typed: String? = nil) {
        guard let onConversionCommitted,
              let entry = InputJournal.conversionEntry(reading: reading, text: text, leftContext: leftContext, commit: commit, at: self.context.now(), typed: typed) else {
            return
        }
        onConversionCommitted(entry)
    }

    @MainActor private func completePrefixCandidate(_ candidate: Candidate, leftSideContext: String) {
        self.withConverter { $0.setCompletedData(candidate) }
        self.withConverter { $0.updateLearningData(candidate) }
        self.composingText.prefixComplete(composingCount: candidate.composingCount)

        if !self.composingText.isEmpty {
            // カーソルを右端に移動する
            _ = self.composingText.moveCursorFromCursorPosition(count: self.composingText.convertTarget.count - self.composingText.convertTargetCursorPosition)
            self.didExperienceSegmentEdition = false
            self.shouldShowCandidateWindow = true
            self.selectionIndex = nil
            self.updateRawCandidate(requestRichCandidates: true, forcedLeftSideContext: leftSideContext + candidate.text)
        }
    }

    public enum CandidateWindow: Sendable {
        case hidden
        case composing([Candidate], selectionIndex: Int?)
        case selecting([Candidate], selectionIndex: Int?)
    }

    public func requestSetCandidateWindowState(visible: Bool) {
        self.shouldShowCandidateWindow = visible
    }

    public func requestDebugWindowMode(enabled: Bool) {
        self.shouldShowDebugCandidateWindow = enabled
    }

    @MainActor
    public func requestSelectingNextCandidate() {
        self.isFixingAdditionalCandidateTop = false
        self.selectionIndex = (self.selectionIndex ?? -1) + 1
    }

    @MainActor
    public func requestSelectingPrevCandidate() {
        let selectionIndex = self.selectionIndex ?? 0

        if self.isFixingAdditionalCandidateTop && self.isShowingAdditionalCandidates {
            if self.candidateOffsetByAdditionalCandidates < self.additionalCandidates.count {
                self.showingAdditionalCandidateCount += 1
            }
            self.selectionIndex = 0
            return
        }

        if selectionIndex == 0, !self.isShowingAdditionalCandidates {
            self.showAdditionalCandidatesIfNeeded()
            let additionalCount = self.candidateOffsetByAdditionalCandidates
            if additionalCount > 0 {
                self.isFixingAdditionalCandidateTop = true
                self.selectionIndex = 0
                return
            }
        }
        if selectionIndex == 0, self.isShowingAdditionalCandidates, self.candidateOffsetByAdditionalCandidates < self.additionalCandidates.count {
            self.isFixingAdditionalCandidateTop = true
            self.showingAdditionalCandidateCount += 1
            self.selectionIndex = 0
            return
        }
        self.selectionIndex = max(0, selectionIndex - 1)
    }

    @MainActor
    public func requestSelectingAdditionalCandidates() {
        self.showAdditionalCandidatesIfNeeded()
        guard self.isShowingAdditionalCandidates else {
            return
        }
        self.showingAdditionalCandidateCount = self.additionalCandidates.count
        self.isFixingAdditionalCandidateTop = true
        self.selectionIndex = 0
    }

    public func requestSelectingRow(_ index: Int) {
        if self.isFixingAdditionalCandidateTop, index != 0 {
            self.isFixingAdditionalCandidateTop = false
        }
        self.selectionIndex = max(0, index)
    }

    public func requestSelectingSuggestionRow(_ row: Int) {
        suggestSelectionIndex = row
    }

    public func stopSuggestionSelection() {
        self.selectionIndex = nil
    }

    public func requestResettingSelection() {
        self.selectionIndex = nil
        self.isFixingAdditionalCandidateTop = false
        self.resetAdditionalCandidates()
    }

    public var selectedCandidate: Candidate? {
        if let selectionIndex, let candidates, candidates.indices.contains(selectionIndex) {
            return candidates[selectionIndex]
        }
        return nil
    }

    public func getCurrentCandidateWindow(inputState: InputState) -> CandidateWindow {
        switch inputState {
        case .none, .previewing, .replaceSuggestion, .attachDiacritic, .unicodeInput:
            return .hidden
        case .composing:
            if !self.liveConversionEnabled, let firstCandidate = self.rawCandidates?.mainResults.first {
                return .composing([firstCandidate], selectionIndex: 0)
            } else {
                return .hidden
            }
        case .selecting:
            if self.shouldShowDebugCandidateWindow {
                self.selectionIndex = max(0, min(self.selectionIndex ?? 0, debugCandidates.count - 1))
                return .selecting(debugCandidates, selectionIndex: self.selectionIndex)
            } else if self.shouldShowCandidateWindow, let candidates, !candidates.isEmpty {
                self.selectionIndex = max(0, min(self.selectionIndex ?? 0, candidates.count - 1))
                return .selecting(candidates, selectionIndex: self.selectionIndex)
            } else {
                return .hidden
            }
        }
    }

    public struct MarkedText: Sendable, Equatable, Hashable, Sequence {
        public enum FocusState: Sendable, Equatable, Hashable {
            case focused
            case unfocused
            case none
        }

        public struct Element: Sendable, Equatable, Hashable {
            public var content: String
            public var focus: FocusState
        }
        var text: [Element]

        public var selectionRange: NSRange

        public init(text: [Element], selectionRange: NSRange) {
            self.text = text
            self.selectionRange = selectionRange
        }

        public func makeIterator() -> Array<Element>.Iterator {
            text.makeIterator()
        }

        var isEmpty: Bool {
            self.text.isEmpty
        }
    }

    @MainActor
    public func getModifiedRubyCandidate(inputState: InputState, _ transform: (String) -> String) -> Candidate {
        let (ruby, composingCount): (String, ComposingCount) = switch inputState {
        case .selecting:
            if let selectedRuby = selectedCandidate?.data.map({ $0.ruby }).joined() {
                // `selectedCandidate.data` の全ての `ruby` を連結して返す
                (selectedRuby, .surfaceCount(selectedRuby.count))
            } else {
                // 選択範囲なしの場合はconvertTargetを返す
                (self.convertTarget, .inputCount(self.composingText.input.count))
            }
        case .composing, .previewing, .none, .replaceSuggestion, .attachDiacritic, .unicodeInput:
            (self.convertTarget, .inputCount(self.composingText.input.count))
        }
        let candidateText = transform(ruby)
        return Candidate(
            text: candidateText,
            value: 0,
            composingCount: composingCount,
            lastMid: 0,
            data: [DicdataElement(
                word: candidateText,
                ruby: ruby,
                cid: CIDData.固有名詞.cid,
                mid: MIDData.一般.mid,
                value: 0
            )]
        )
    }

    @MainActor
    public func getModifiedRomanCandidate(inputState: InputState = .composing, _ transform: (String) -> String) -> Candidate {
        let targetComposingText: ComposingText
        switch inputState {
        case .selecting:
            targetComposingText = self.composingText.prefixToCursorPosition()
        case .composing, .previewing, .none, .replaceSuggestion, .attachDiacritic, .unicodeInput:
            targetComposingText = self.composingText
        }
        let inputString = targetComposingText.input.map(\.piece).inputString(preferIntention: false)
        let composingCount: ComposingCount = .inputCount(targetComposingText.input.count)
        let candidateText = transform(inputString)
        let candidate = Candidate(
            text: candidateText,
            value: 0,
            composingCount: composingCount,
            lastMid: 0,
            data: [DicdataElement(
                word: candidateText,
                ruby: inputString,
                cid: CIDData.固有名詞.cid,
                mid: MIDData.一般.mid,
                value: 0
            )]
        )
        return candidate
    }

    @MainActor
    private func createAdditionalCandidates() -> [CandidatePresentation] {
        let candidates: [(candidate: Candidate, annotationText: String?)] = [
            (self.getModifiedRomanCandidate(inputState: .selecting) { $0 }, "英数"),
            (self.getModifiedRomanCandidate(inputState: .selecting) { $0.applyingTransform(.fullwidthToHalfwidth, reverse: true) ?? $0 }, "全角英数"),
            (self.getModifiedRubyCandidate(inputState: .selecting) { $0.toKatakana().applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? $0 }, "半角カナ"),
            (self.getModifiedRubyCandidate(inputState: .selecting) { $0.toKatakana() }, "カタカナ"),
            (self.getModifiedRubyCandidate(inputState: .selecting) { $0.toHiragana() }, "ひらがな")
        ]
        return candidates.map {
            .init(
                candidate: $0.candidate,
                displayContext: .init(annotationText: $0.annotationText)
            )
        }
    }

    @MainActor
    private func showAdditionalCandidatesIfNeeded() {
        if self.isShowingAdditionalCandidates {
            return
        }
        guard !self.convertTarget.isEmpty else {
            self.resetAdditionalCandidates()
            return
        }
        let candidates = self.createAdditionalCandidates()
        guard !candidates.isEmpty else {
            self.resetAdditionalCandidates()
            return
        }
        self.additionalCandidates = candidates
        self.isShowingAdditionalCandidates = true
        self.showingAdditionalCandidateCount = 1
    }

    private func resetAdditionalCandidates() {
        self.isShowingAdditionalCandidates = false
        self.additionalCandidates = []
        self.showingAdditionalCandidateCount = 0
        self.isFixingAdditionalCandidateTop = false
    }

    @MainActor
    public func commitMarkedText(inputState: InputState) -> String {
        self.learnMixedInputCorrections()
        let markedText = self.getCurrentMarkedText(inputState: inputState)
        let text = markedText.reduce(into: "") {$0.append(contentsOf: $1.content)}
        let reading = self.composingText.convertTarget
        let leftContext = self.onConversionCommitted == nil ? nil : self.getCleanLeftSideContext(maxCount: InputJournal.leftContextMaxCount)
        let typed = self.onConversionCommitted == nil ? nil : self.wholeTypedText()
        if let candidate = self.candidates?.first(where: {$0.text == text}) {
            self.completePrefixCandidate(candidate, leftSideContext: "")
        }
        self.recordConversion(reading: reading, text: text, leftContext: leftContext, commit: .whole, typed: typed)
        self.stopComposition()
        return text
    }

    // サジェスト候補を設定するメソッド
    public func setReplaceSuggestions(_ candidates: [Candidate]) {
        self.replaceSuggestions = candidates
        self.suggestSelectionIndex = nil
    }

    // サジェスト候補の選択状態をリセット
    public func resetSuggestionSelection() {
        suggestSelectionIndex = nil
    }

    public func requestTypoCorrectionPredictionCandidates() -> [PredictionCandidate] {
        guard Config.DebugTypoCorrection().value else {
            return []
        }
        guard let backspaceAdjustedPredictionCandidate else {
            return []
        }
        return [backspaceAdjustedPredictionCandidate]
    }

    public static func preferredPredictionCandidates(
        typoCorrectionCandidates: [PredictionCandidate],
        predictionCandidates: [PredictionCandidate]
    ) -> [PredictionCandidate] {
        if !typoCorrectionCandidates.isEmpty {
            return typoCorrectionCandidates
        }
        return predictionCandidates
    }

    public static func shouldPresentTypoCorrectionPredictionCandidate(
        candidateDisplayText: String,
        previousComposingDisplayText: String
    ) -> Bool {
        // 削除前の previousComposingText と同じ表示候補は、訂正候補としては提示しない。
        candidateDisplayText != previousComposingDisplayText
    }

    public func requestPredictionCandidates() -> [PredictionCandidate] {
        guard let candidate = self.firstPredictionCandidate(),
              let prediction = Self.makePredictionCandidate(currentTarget: self.composingText.convertTarget, candidate: candidate) else {
            return []
        }
        return [prediction]
    }

    private func firstPredictionCandidate() -> Candidate? {
        guard Config.DebugPredictiveTyping().value else {
            return nil
        }

        let target = self.composingText.convertTarget
        guard !target.isEmpty else {
            return nil
        }

        guard let rawCandidates else {
            return nil
        }

        return rawCandidates.predictionResults.first {
            Self.makePredictionCandidate(currentTarget: target, candidate: $0) != nil
        }
    }

    static func makePredictionCandidate(
        currentTarget: String,
        candidate: Candidate
    ) -> PredictionCandidate? {
        var matchTarget = currentTarget
        var deleteCount = 0
        if let last = matchTarget.last,
           last.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.letters.contains($0) }) {
            matchTarget.removeLast()
            deleteCount = 1
        }
        guard matchTarget.count >= 2 else {
            return nil
        }

        let readingHiragana = candidate.data.map(\.ruby).joined().toHiragana()
        let matchTargetHiragana = matchTarget.toHiragana()
        guard readingHiragana.hasPrefix(matchTargetHiragana) else {
            return nil
        }
        guard matchTargetHiragana.count < readingHiragana.count else {
            return nil
        }

        let appendText = String(readingHiragana.dropFirst(matchTargetHiragana.count))
        guard !appendText.isEmpty else {
            return nil
        }

        return .init(displayText: candidate.text, appendText: appendText, deleteCount: deleteCount)
    }

    @MainActor
    public func acceptPredictionCandidate() {
        if let prediction = self.requestTypoCorrectionPredictionCandidates().first {
            self.acceptTypoCorrectionPredictionCandidate(prediction)
        } else if let candidate = self.firstPredictionCandidate() {
            self.acceptPredictionCandidate(candidate)
        }
    }

    @MainActor
    func acceptPredictionCandidate(_ candidate: Candidate) {
        guard self.withConverter({ $0.acceptPredictionCandidate(candidate, composingText: &self.composingText) }) else {
            return
        }
        self.lastInputStyle = .direct
        self.lastOperation = .insert
        self.shouldShowCandidateWindow = !self.liveConversionEnabled
        self.updateRawCandidate()
    }

    @MainActor
    func acceptTypoCorrectionPredictionCandidate(_ prediction: PredictionCandidate) {
        if prediction.deleteCount > 0 {
            self.deleteBackwardFromCursorPosition(count: prediction.deleteCount)
        }
        if !prediction.appendText.isEmpty {
            self.insertAtCursorPosition(prediction.appendText, inputStyle: .direct)
        }
    }

    @MainActor
    private func requestTypoCorrectionCandidates(composingText targetComposingText: ComposingText, inputStyle: InputStyle) -> [String] {
        guard Config.DebugTypoCorrection().value && self.hasDebugTypoCorrectionWeights() else {
            return []
        }
        guard !targetComposingText.isEmpty else {
            return []
        }

        let leftSideContext = self.getCleanLeftSideContext(maxCount: ContextLength.conversion) ?? ""
        let typoCandidates = self.withConverter { converter in
            converter.experimentalRequestTypoCorrection(
                leftSideContext: leftSideContext,
                composingText: targetComposingText,
                options: options(
                    leftSideContext: leftSideContext,
                    rightSideContext: nil,
                    requestRichCandidates: false,
                    requireJapanesePrediction: .disabled,
                    requireEnglishPrediction: .disabled
                ),
                inputStyle: inputStyle,
                config: .init(
                    languageModel: .ngram(.init(prefix: self.downloadedInputN5LMDir.path + "/lm_", n: 5, d: 0.75)),
                    beamSize: 16,
                    topK: 32,
                    nBest: 3
                )
            )
        }

        var seen: Set<String> = []
        return typoCandidates.compactMap { candidate in
            let text = candidate.convertedText.toHiragana()
            guard !text.isEmpty else {
                return nil
            }
            guard seen.insert(text).inserted else {
                return nil
            }
            return text
        }
    }

    @MainActor
    private func convertedText(reading: String, leftSideContext: String?) -> String? {
        var composingText = ComposingText()
        composingText.insertAtCursorPosition(reading, inputStyle: .direct)

        let result = self.withConverter { converter in
            converter.requestCandidates(
                composingText,
                options: options(
                    leftSideContext: leftSideContext,
                    rightSideContext: nil,
                    requestRichCandidates: false,
                    requireJapanesePrediction: .disabled,
                    requireEnglishPrediction: .disabled
                )
            )
        }
        return result.mainResults.first?.text
    }

    @MainActor
    private func lmBasedBackspaceTypoCorrectionLock(previousComposingText: ComposingText) -> BackspaceTypoCorrectionLock? {
        let typoCorrectionCandidates = self.requestTypoCorrectionCandidates(
            composingText: previousComposingText,
            inputStyle: self.lastInputStyle
        )
        guard let correctedReading = typoCorrectionCandidates.first else {
            return nil
        }

        let correctedDisplayText = self.convertedText(
            reading: correctedReading,
            leftSideContext: self.getCleanLeftSideContext(maxCount: ContextLength.conversion)
        ) ?? correctedReading
        let previousComposingDisplayText = self.convertedText(
            reading: previousComposingText.convertTarget,
            leftSideContext: self.getCleanLeftSideContext(maxCount: ContextLength.conversion)
        ) ?? previousComposingText.convertTarget
        guard Self.shouldPresentTypoCorrectionPredictionCandidate(
            candidateDisplayText: correctedDisplayText,
            previousComposingDisplayText: previousComposingDisplayText
        ) else {
            return nil
        }

        return .init(displayText: correctedDisplayText, targetReading: correctedReading)
    }

    static func makeBackspaceTypoCorrectionPredictionCandidate(
        currentConvertTarget: String,
        targetReading: String,
        displayText: String
    ) -> PredictionCandidate? {
        let operation = Self.makeSuffixEditOperation(from: currentConvertTarget, to: targetReading)
            ?? Self.makeSuffixEditOperation(from: currentConvertTarget.toHiragana(), to: targetReading)
        guard let operation else {
            return nil
        }
        return .init(displayText: displayText, appendText: operation.appendText, deleteCount: operation.deleteCount)
    }

    private static func makeSuffixEditOperation(from currentText: String, to targetText: String) -> (appendText: String, deleteCount: Int)? {
        let sharedPrefixLength = zip(currentText, targetText).prefix(while: ==).count
        let deleteCount = currentText.count - sharedPrefixLength
        let appendText = String(targetText.dropFirst(sharedPrefixLength))
        guard deleteCount > 0 || !appendText.isEmpty else {
            return nil
        }
        return (appendText, deleteCount)
    }

    /// エンジンの変換結果からそのまま作った文節の列。条件は本家の `getCurrentMarkedText(inputState: .composing)` とそろえる
    private func rawLiveConversionClauses() -> [LiveConversionClause] {
        let candidate: Candidate? = if self.lastOperation != .delete,
                                       self.liveConversionEnabled,
                                       self.composingText.convertTarget.count > 1 {
            self.rawCandidates?.mainResults.first
        } else {
            nil
        }
        let clauses = LiveConversionClause.clauses(convertTarget: self.composingText.convertTarget, candidate: candidate)
        return LiveConversionClause.markingUnconvertedTail(clauses, count: self.unconvertedRomajiCount())
    }

    /// 末尾の打ちかけのローマ字の文字数。英字のままエンジンに渡した英単語（`.direct`）は数えない
    private func unconvertedRomajiCount() -> Int {
        let romaji = self.composingText.input.reversed().prefix { element in
            element.inputStyle != .direct && Self.typedCharacter(element.piece).map { $0.isASCII && $0.isLetter } == true
        }.count
        let asciiTail = self.composingText.convertTarget.reversed().prefix { $0.isASCII && $0.isLetter }.count
        return min(romaji, asciiTail)
    }

    /// エンジンの文節の列に、⇧← → で変えた区切りを当てたもの。表記の覆いかぶせはまだ当てない
    private func baseLiveConversionClauses() -> [LiveConversionClause] {
        if !self.computedCandidateTexts().isEmpty {
            // 計算した候補を出す書き方は、全体を 1 つの文節にする
            let text = self.composingText.convertTarget
            return [.init(reading: text, surface: text)]
        }
        return self.liveConversionPanelState.segmented(self.rawLiveConversionClauses(), convert: self.topSurface(for:))
    }

    /// 区切りを変えた文節の表記。読みを辞書変換した候補のうち、かなだけではない最初のもの（なければ読みのまま）
    private func topSurface(for reading: String) -> String {
        let candidates = self.dictionaryCandidates(for: reading)
        return (candidates.first { !LiveConversionConfidence.isKanaOnly($0.text) } ?? candidates.first)?.text ?? reading
    }

    /// 変換パネルに出す文節の列。ユーザーが変えた区切りと選んだ表記を覆いかぶせる
    public func getLiveConversionClauses() -> [LiveConversionClause] {
        self.liveConversionPanelState.applying(to: self.baseLiveConversionClauses())
    }

    public func getLiveConversionPanelModel() -> LiveConversionPanelModel {
        if let text = self.steppedBackText {
            // Esc で戻したあとは、戻した文字列を 1 つの文節として見せる
            let clause = LiveConversionClause(reading: text, surface: text)
            return LiveConversionPanelModel.make(clauses: [clause], state: LiveConversionPanelState(), lowConfidence: [], targetCandidates: [], hint: { _ in "" })
        }
        let clauses = self.baseLiveConversionClauses()
        let lowConfidence = self.lowConfidenceClauses(clauses)
        let target = self.liveConversionPanelState.targetIndex(clauseCount: clauses.count, lowConfidence: lowConfidence)
        return LiveConversionPanelModel.make(
            clauses: clauses,
            state: self.liveConversionPanelState,
            lowConfidence: lowConfidence,
            targetCandidates: target.map { self.clauseCandidates(clauses, at: $0) } ?? [],
            hint: { candidate in
                guard let target else {
                    return ""
                }
                return self.hintProvider.displayHint(for: candidate, reading: self.candidateReading(clauses, at: target))
            }
        )
    }

    /// 変換パネルのキー操作。`.notHandled` のときは本来のキー処理に任せる
    @MainActor
    public func handleLiveConversionPanelKey(_ key: LiveConversionPanelState.Key) -> LiveConversionPanelState.Effect {
        if self.escapeStepBackEnabled {
            if key == .escape {
                // 設定「Esc で一段ずつ戻す」がオンなら、文節ごとではなく全体を戻す。戻せなければ取り消しに任せる
                return .notHandled
            }
            if self.stepBackStage != .none {
                // 戻した表示のまま文節を動かすと、表示と文節が食い違うので、パネルのキー操作は受けない
                return .notHandled
            }
        }
        if key == .literalSpace {
            // 空白はそのまま入れる。日本語の入力方式（lastInputStyle）は変えない
            self.composingText.insertAtCursorPosition(" ", inputStyle: .direct)
            self.lastOperation = .insert
            self.liveConversionPanelState.didEditText()
            self.applyMixedInputDetection()
            self.updateRawCandidate()
            return .handled
        }
        let clauses = self.baseLiveConversionClauses()
        return self.liveConversionPanelState.handle(
            key,
            clauses: clauses,
            lowConfidence: self.lowConfidenceClauses(clauses),
            candidates: { self.clauseCandidates(clauses, at: $0) },
            convert: self.topSurface(for:)
        )
    }

    /// 日本語と英語が混ざった入力のうち、英単語の部分を英字のままエンジンに渡すよう、入力方式を付け替える
    private func applyMixedInputDetection() {
        if self.applyComputedCandidateTrigger() {
            return
        }
        guard self.liveConversionPanelEnabled,
              let checker = self.cachingEnglishWordChecker,
              self.lastInputStyle != .direct,
              self.composingText.isAtEndIndex else {
            return
        }
        let elements = self.composingText.input
        var typed: [Character] = []
        for element in elements {
            guard let character = Self.typedCharacter(element.piece) else {
                // 変換キーの区切りなどが入っているときは触らない
                return
            }
            typed.append(character)
        }
        // 日本語としての読みは全体を変換する（打つたびに少しずつ足すので、エンジンの使い回しが効いて速い）
        let readingElements = self.japaneseReadingElements(elements)
        var whole = ComposingText()
        whole.insertAtCursorPosition(readingElements)
        // 調べ直すのは末尾の一定の範囲だけ。それより前は、範囲に入っていたときに決めた入力方式のまま使う。
        // 範囲の頭は、全部を日本語として読んだ読みの音節の切れ目に合わせる（commit｜site の s は「つぃ」の途中）
        let start = Self.detectionWindowStart(typed: typed, elements: elements) { position in
            var prefix = ComposingText()
            prefix.insertAtCursorPosition(Array(readingElements[..<position]))
            return whole.convertTarget.hasPrefix(prefix.convertTarget)
        }
        let window = Array(typed[start...])
        var prefix = ComposingText()
        prefix.insertAtCursorPosition(Array(readingElements[..<start]))
        let englishRanges = MixedInputDetector.englishRanges(
            in: window,
            inputStyle: self.lastInputStyle,
            // モデルで見分けるときは、日本語としての読み（エンジンでの変換）は使わない
            japaneseReading: self.mixedInputTagger != nil ? nil : self.japaneseReading(of: readingElements).map {
                MixedInputDetector.JapaneseReading(elements: $0, offset: prefix.convertTarget.count)
            },
            startsAtWordBoundary: start == 0 || typed[start - 1] == " ",
            overrides: self.mixedInputOverrides,
            tagger: self.mixedInputTagger,
            checker: checker
        )
        let styles: [InputStyle] = typed.indices.map { index in
            guard index >= start else {
                return elements[index].inputStyle
            }
            return typed[index] == " " || englishRanges.contains { $0.contains(index - start) } ? .direct : self.lastInputStyle
        }
        guard styles != elements.map(\.inputStyle) else {
            return
        }
        var rebuilt = ComposingText()
        rebuilt.insertAtCursorPosition(zip(elements, styles).map { .init(piece: $0.piece, inputStyle: $1) })
        self.composingText = rebuilt
    }

    /// 覚えた見分けを読み直す（ほかの入力欄で覚えたもの・設定画面で消したものを反映する）
    public func reloadMixedInputOverrides() {
        self.mixedInputOverrides = self.mixedInputOverridesDirectory.map(MixedInputOverrides.load(directory:)) ?? .init()
    }

    /// 確定するときに、変換パネルで選び直した文節から、英単語の自動判定の直しを覚える
    ///
    /// - 日本語として読んだ文節で「打ったとおりの英字」を選んだら、その英単語を「英語」と覚える（「来て」→「kite」）
    /// - 英字のまま渡した文節で英字を含まない候補を選んだら、その英字の並びを「日本語」と覚える（「commit」→「コミット」）
    private func learnMixedInputCorrections() {
        guard self.liveConversionPanelEnabled,
              self.cachingEnglishWordChecker != nil,
              let directory = self.mixedInputOverridesDirectory else {
            return
        }
        let base = self.baseLiveConversionClauses()
        let shown = self.liveConversionPanelState.applying(to: base)
        guard base.count == shown.count else {
            return
        }
        let input = self.composingText.input
        var overrides = self.mixedInputOverrides
        var changed = false
        for (index, start) in LiveConversionPanelState.starts(of: base).enumerated()
        where self.liveConversionPanelState.isUserSelected(index, in: base) {
            guard let range = MixedInputDetector.inputRange(forConvertTargetRange: start..<(start + base[index].reading.count), in: input) else {
                continue
            }
            let elements = Array(input[range])
            if let correction = MixedInputDetector.correction(selectedSurface: shown[index].surface, typed: elements.map { (Self.typedCharacter($0.piece), $0.inputStyle == .direct) }) {
                changed = overrides.learn(correction.word, as: correction.language) || changed
            }
        }
        guard changed else {
            return
        }
        self.mixedInputOverrides = overrides
        try? overrides.save(directory: directory)
    }

    /// 混在入力の見分けで調べ直す範囲の始まり。英単語は長くても 15 文字ほどなので、末尾の 24 文字を目安にし、
    /// 音節の切れ目（母音・空白の直後）か、英字のまま渡している並びの頭まで戻す
    private static func detectionWindowStart(
        typed: [Character],
        elements: [ComposingText.InputElement],
        isAlignedWithReading: (Int) -> Bool
    ) -> Int {
        var start = max(0, typed.count - 24)
        while start > 0 {
            let previousIsDirect = elements[start - 1].inputStyle == .direct && typed[start - 1] != " "
            let currentIsDirect = start < elements.count && elements[start].inputStyle == .direct
            if previousIsDirect && currentIsDirect {
                // 英字のまま渡している並びの途中なので、その頭まで戻す
                start -= 1
            } else if (previousIsDirect || "aiueo ".contains(typed[start - 1])) && isAlignedWithReading(start) {
                return start
            } else {
                start -= 1
            }
        }
        return 0
    }

    /// 打った文字を全部日本語として読む入力（空白はそのまま）
    private func japaneseReadingElements(_ elements: [ComposingText.InputElement]) -> [ComposingText.InputElement] {
        elements.map { element in
            let isSpace = Self.typedCharacter(element.piece) == " "
            return .init(piece: element.piece, inputStyle: isSpace ? .direct : self.lastInputStyle)
        }
    }

    /// 打った文字を全部日本語として読んで Zenzai なしで変換したときの 1 位の語の並び
    private func japaneseReading(of readingElements: [ComposingText.InputElement]) -> [DicdataElement]? {
        let sessionID = self.readingConversionSessionID ?? self.kanaKanjiConverter.createSession()
        self.readingConversionSessionID = sessionID
        var text = ComposingText()
        text.insertAtCursorPosition(readingElements)
        let options = self.options(
            leftSideContext: nil,
            rightSideContext: nil,
            requestRichCandidates: false,
            requireJapanesePrediction: .disabled,
            requireEnglishPrediction: .disabled,
            useZenzai: false
        )
        let result = try? self.kanaKanjiConverter.withSession(sessionID) {
            self.kanaKanjiConverter.requestCandidates(text, options: options)
        }
        return result?.mainResults.first?.data
    }

    private static func typedCharacter(_ piece: InputPiece) -> Character? {
        switch piece {
        case .character(let character):
            character
        case .key(let intention, let input, _):
            intention ?? input
        case .compositionSeparator:
            nil
        }
    }

    private func resetLiveConversionPanel() {
        self.liveConversionPanelState = LiveConversionPanelState()
        self.clauseCandidatesCache.removeAll()
    }

    /// 自信の低い文節。ユーザーが候補を選んだ文節は除く
    private func lowConfidenceClauses(_ clauses: [LiveConversionClause]) -> Set<Int> {
        Set(clauses.indices.filter { index in
            !self.liveConversionPanelState.isUserSelected(index, in: clauses)
                && LiveConversionConfidence.isLow(
                    surface: clauses[index].surface,
                    reading: clauses[index].reading,
                    dictionaryCandidates: self.dictionaryCandidates(for: clauses[index].reading)
                )
        })
    }

    /// 文節の候補。先頭は本文の表記。打ったキーの並びが英単語なら 2 番目にそれを置く（「来て」に対する「kite」）
    private func clauseCandidates(_ clauses: [LiveConversionClause], at index: Int) -> [String] {
        let clause = clauses[index]
        let reading = self.candidateReading(clauses, at: index)
        var dictionaryCandidates = self.dictionaryCandidates(for: reading).map(\.text)
        if let typed = self.typedEnglishWord(clauses, at: index) {
            dictionaryCandidates.insert(typed, at: 0)
        }
        return LiveConversionPanelModel.candidates(
            engineSurface: clause.surface,
            reading: reading,
            dictionaryCandidates: dictionaryCandidates,
            dateTimeCandidates: (clauses.count == 1 ? self.computedCandidateTexts() : [])
                + (Config.DateTimeCandidates().value ? DateTimeCandidates.candidates(reading: reading, now: self.context.now()) : []),
            typed: self.typedLetters(clauses, at: index)
        )
    }

    /// 候補を作るときの文節の読み。英字のまま渡した部分を含む文節は、打ったキーをローマ字として読み直したかなにする。
    /// 英語と誤って判定された部分も、区切りを直せば日本語の候補を選べるようにするため（「わりびki」→「わりびき」→「割引」）。
    /// 読み直してもかなにならない文節（「branchを」）と、打ちかけのローマ字は、そのままの読みを使う
    private func candidateReading(_ clauses: [LiveConversionClause], at index: Int) -> String {
        let reading = clauses[index].reading
        guard reading.unicodeScalars.contains(where: \.isASCII),
              !clauses[index].isUnconverted,
              self.lastInputStyle != .direct,
              let typed = self.typedLetters(clauses, at: index) else {
            return reading
        }
        var text = ComposingText()
        text.insertAtCursorPosition(typed.lowercased(), inputStyle: self.lastInputStyle)
        let kana = text.convertTarget
        return kana.unicodeScalars.contains(where: \.isASCII) ? reading : kana
    }

    /// 文節を打ったとおりの英字（「ノッチ」に対する「notti」）。英字以外のキーを含むときは出さない
    private func typedLetters(_ clauses: [LiveConversionClause], at index: Int) -> String? {
        let start = LiveConversionPanelState.starts(of: clauses)[index]
        guard let typed = MixedInputDetector.typedText(forConvertTargetRange: start..<(start + clauses[index].reading.count), in: self.composingText.input),
              typed.contains(where: \.isLetter),
              typed.allSatisfy(\.isASCII) else {
            return nil
        }
        return typed
    }

    private func typedEnglishWord(_ clauses: [LiveConversionClause], at index: Int) -> String? {
        guard let checker = self.cachingEnglishWordChecker else {
            return nil
        }
        let start = LiveConversionPanelState.starts(of: clauses)[index]
        // 文節の末尾の助詞などは除き、語の部分だけを打ったとおりにする（「kitewo」→「kite」＋「を」）
        let reading = clauses[index].reading
        let whole = MixedInputDetector.typedText(forConvertTargetRange: start..<(start + reading.count), in: self.composingText.input) ?? ""
        for length in stride(from: reading.count, through: 1, by: -1) {
            guard let typed = MixedInputDetector.typedText(forConvertTargetRange: start..<(start + length), in: self.composingText.input),
                  typed.count >= 3,
                  typed.allSatisfy({ $0.isASCII && $0.isLetter }),
                  // 促音の重ねた子音の間では切らない（notti を「notち」にしない）
                  !(whole.count > typed.count && MixedInputDetector.isSokuonPair(typed.last!, whole[whole.index(whole.startIndex, offsetBy: typed.count)])),
                  checker.isEnglishWord(typed.lowercased()) else {
                continue
            }
            let rest = String(reading.dropFirst(length))
            let candidate = typed + rest
            return candidate == clauses[index].surface ? nil : candidate
        }
        return nil
    }

    /// 文節の読みだけを Zenzai なしで別のセッションで変換した候補（エンジンが返した順）。結果は読みごとに使い回す
    private func dictionaryCandidates(for reading: String) -> [LiveConversionConfidence.ScoredCandidate] {
        if let cached = self.clauseCandidatesCache[reading] {
            return cached
        }
        // 未変換のローマ字などは変換しない
        let candidates = reading.unicodeScalars.contains(where: \.isASCII) ? [] : self.convertClauseReading(reading)
        self.clauseCandidatesCache[reading] = candidates
        return candidates
    }

    private func convertClauseReading(_ reading: String) -> [LiveConversionConfidence.ScoredCandidate] {
        let sessionID = self.clauseConversionSessionID ?? self.kanaKanjiConverter.createSession()
        self.clauseConversionSessionID = sessionID
        var text = ComposingText()
        text.insertAtCursorPosition(reading, inputStyle: .direct)
        let options = self.options(
            leftSideContext: nil,
            rightSideContext: nil,
            requestRichCandidates: false,
            requireJapanesePrediction: .disabled,
            requireEnglishPrediction: .disabled,
            useZenzai: false
        )
        guard let result = try? self.kanaKanjiConverter.withSession(sessionID, operation: {
            self.kanaKanjiConverter.requestCandidates(text, options: options)
        }) else {
            return []
        }
        // 読み全体を覆う候補だけを、重ならないように使う。かなだけの候補はスコアが高めに出るので、スコアでは並べ替えない
        var seen = Set<String>()
        return (result.mainResults + result.firstClauseResults)
            .filter { text.isWholeComposingText(composingCount: $0.composingCount) }
            .filter { seen.insert($0.text).inserted }
            .map { LiveConversionConfidence.ScoredCandidate(text: $0.text, score: Double($0.value)) }
    }

    /// 変換パネルを使うときの未確定文字列。文節ごとに下線を分け、対象の文節を太くする
    private func liveConversionPanelMarkedText() -> MarkedText {
        let clauses = self.getLiveConversionClauses()
        guard clauses.count > 1 else {
            let text = clauses.map(\.surface).joined()
            return MarkedText(text: [.init(content: text, focus: .none)], selectionRange: .notFound)
        }
        let target = self.liveConversionPanelState.targetIndex(
            clauseCount: clauses.count,
            lowConfidence: self.lowConfidenceClauses(self.baseLiveConversionClauses())
        )
        let text = clauses.enumerated().map { index, clause in
            MarkedText.Element(content: clause.surface, focus: index == target ? .focused : .unfocused)
        }
        let length = clauses.reduce(0) { $0 + $1.surface.utf16.count }
        return MarkedText(text: text, selectionRange: NSRange(location: length, length: 0))
    }

    // swiftlint:disable:next cyclomatic_complexity
    public func getCurrentMarkedText(inputState: InputState) -> MarkedText {
        switch inputState {
        case .none, .attachDiacritic:
            return MarkedText(text: [], selectionRange: .notFound)
        case .composing:
            if let text = self.steppedBackText {
                return MarkedText(text: [.init(content: text, focus: .none)], selectionRange: .notFound)
            }
            if self.liveConversionPanelEnabled {
                return self.liveConversionPanelMarkedText()
            }
            let text = if self.lastOperation == .delete {
                // 削除のあとは常にひらがなを示す
                self.composingText.convertTarget
            } else if self.liveConversionEnabled,
                      self.composingText.convertTarget.count > 1,
                      let firstCandidate = self.rawCandidates?.mainResults.first {
                // それ以外の場合、ライブ変換が有効なら
                firstCandidate.text
            } else {
                // それ以外
                self.composingText.convertTarget
            }
            return MarkedText(text: [.init(content: text, focus: .none)], selectionRange: .notFound)
        case .previewing:
            if let fullCandidate = self.rawCandidates?.mainResults.first,
               self.composingText.isWholeComposingText(composingCount: fullCandidate.composingCount) {
                return MarkedText(text: [.init(content: fullCandidate.text, focus: .none)], selectionRange: .notFound)
            } else {
                return MarkedText(text: [.init(content: self.composingText.convertTarget, focus: .none)], selectionRange: .notFound)
            }
        case .selecting:
            if let candidates, !candidates.isEmpty {
                self.selectionIndex = min(self.selectionIndex ?? 0, candidates.count - 1)
                var afterComposingText = self.composingText
                afterComposingText.prefixComplete(composingCount: candidates[self.selectionIndex!].composingCount)
                return MarkedText(
                    text: [
                        .init(content: candidates[self.selectionIndex!].text, focus: .focused),
                        .init(content: afterComposingText.convertTarget, focus: .unfocused)
                    ],
                    selectionRange: NSRange(location: candidates[self.selectionIndex!].text.count, length: 0)
                )
            } else {
                return MarkedText(text: [.init(content: self.composingText.convertTarget, focus: .none)], selectionRange: .notFound)
            }
        case .replaceSuggestion:
            // サジェスト候補の選択状態を独立して管理
            if let index = suggestSelectionIndex,
               replaceSuggestions.indices.contains(index) {
                return MarkedText(
                    text: [.init(content: replaceSuggestions[index].text, focus: .focused)],
                    selectionRange: NSRange(location: replaceSuggestions[index].text.count, length: 0)
                )
            } else {
                return MarkedText(
                    text: [.init(content: composingText.convertTarget, focus: .none)],
                    selectionRange: .notFound
                )
            }
        case .unicodeInput(let codePoint):
            // Unicode入力モード: "U+" + コードポイントを表示
            let displayText = "U+" + codePoint
            return MarkedText(
                text: [.init(content: displayText, focus: .none)],
                selectionRange: NSRange(location: displayText.count, length: 0)
            )
        }
    }
}

public protocol SegmentManagerDelegate: AnyObject {
    func getLeftSideContext(maxCount: Int) -> String?
    func getRightSideContext(maxCount: Int) -> String?
}

private extension ComposingText {
    func isWholeComposingText(composingCount: ComposingCount) -> Bool {
        var c = self
        c.prefixComplete(composingCount: composingCount)
        return c.isEmpty
    }
}
