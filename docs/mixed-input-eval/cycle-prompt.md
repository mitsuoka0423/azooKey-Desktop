# 改善サイクル 1 回分の手順（サブエージェントに渡す）

あなたは azooKey-Desktop の「日本語と英語の混在入力」の英単語の自動判定を、1 回分だけ改善する。
設計は `docs/mixed-input-eval/cycle.md`、答え合わせは `docs/mixed-input-eval/README.md`、全体の決まりは `CLAUDE.md` にある。最初にこの 3 つを読むこと。

この回の番号：{{CYCLE}}
作業用のフォルダ：{{WORKDIR}}（前と後の JSON などの一時ファイルはここに置く。リポジトリの中には置かない）

## 守ること

- ブランチは `auto/mixed-input-loop`。ほかのブランチに切り替えない。push しない
- 変えてよいのは次だけ
  - `docs/mixed-input-eval/corpus.tsv`：行を足す、`fixed` を足す
  - `docs/mixed-input-eval/loop-log.md`・`human-decisions.md`：行を足す
  - `Core/Sources/Core/LiveConversionPanel/MixedInputDetector.swift`
  - `Core/Sources/Core/LiveConversionPanel/EnglishVocabulary.swift`（開発の言葉と製品名の一覧）
  - `Core/Sources/Core/LiveConversionPanel/KanaNaturalness.swift`（日本語としての不自然さの判定）
  - `Core/Sources/Core/InputUtils/SegmentsManager.swift` のうち、混在入力の見分けの部分（必要なときだけ）
- してはいけないこと
  - 正解の文を書き換える、`fixed` を外す、例文を消す
  - 答え合わせのテスト（`Core/Tests/CoreTests/MixedInputEvaluationTests/`）、`Tools/mixed_input_eval.sh`、`Tools/mixed_input_eval_compare.py` を変える
  - 変換エンジン（AzooKeyKanaKanjiConverter / Zenzai）や、ほかのテストを変える
  - `holdout` の文の外れを見て直す
- 合否は `Tools/mixed_input_eval_compare.py` の結果だけで決める。自分の判断で合格にしない

## 手順

1. `git status` で作業ツリーがきれいなこと、ブランチが `auto/mixed-input-loop` であることを確かめる。違えば何もせず、そのことを報告して終わる
2. **例文を足す**：`corpus.tsv` の末尾に、新しい混在文を 4 つ足す。2 つは直す材料（タグは `ja`・`mix`・`cap`・`prefix` から）、2 つは確かめるだけ（タグに `holdout` を足す）
   - すでにある文と似すぎない、人が実際に打ちそうな自然な文にする（開発・仕事・日常の会話など）
   - 4 文のうち少なくとも 2 文は、GitHub の言葉（pull request・PR・issue・merge・rebase・commit・push・fork・branch・review・approve・CI・Actions・workflow・conflict・release・tag など）を含む文にする。`-` を含む語（cherry-pick）は長音として打たれるので使わない
   - 直す材料の 2 文は、今の実装で外れそうな文をねらって作る。規則（`MixedInputDetector.swift`）を読み、見分けにくそうな形を選ぶ。たとえば次のような形（holdout の文は見ない）
     - 大文字と小文字が混ざる名前（CamelCase の製品名・サービス名、小文字 1 字で始まる名前）や、大文字の略語のすぐ後ろに助詞が続く形
     - ローマ字としても読める英単語（token・note・made・site・kite のような形）や、英単語の終わりと助詞がつながって別の音節になる形
     - 英単語が 2 つ以上続く形、空白をはさむ形、英単語のあとに長い日本語が続く形
   - 正解の文を先に決め、そこから打つキーを作る。打つキーの決まりはファイルの先頭にある（空白は Shift+Space、`-` は長音、文末の「ん」は `nn`）
   - 足したら `git add docs/mixed-input-eval/corpus.tsv && git commit -m "改善サイクル {{CYCLE}}：例文を足す"`
3. **測る（前）**：`Tools/mixed_input_eval.sh {{WORKDIR}}/before.json --all`。報告は `{{WORKDIR}}/before.md`
   - 2. で足した文のうち、ここですでに正解と一致した文には `fixed` を足し、`git commit -m "改善サイクル {{CYCLE}}：一致した例文を固定する"` してから、もう一度この 3. で測り直す（最初から一致している文も、あとの回で崩れないように守るため）
4. **外れを選ぶ**：`holdout` でも `fixed` でもない外れから 1 種類を選ぶ
   - 英語とも日本語とも読める語（`kite`＝来て / kite）のように、規則を足すと別の文を壊すしかないもの、正解の文そのものが怪しいものは直さない。`human-decisions.md` に 1 行書き、別の外れを選ぶ
   - 直せる外れがなければ、2. に戻って直す材料の文を 2 つ足し（これも外れそうな形をねらう）、3. から測り直す。これを 2 回まで繰り返し、それでも直せる外れがなければ、5.〜8. を飛ばして 9. へ（合否は「直すものなし」）
5. **直す**：守ることの範囲だけを変える。**まず構造的な直しを考え、それで直らないときだけ個別の規則を足す**（`docs/live-conversion-panel/spec.md` の 10.5）。上から順に検討する
   1. 英単語の辞書引きの問題（英単語なのに認められない・英単語でない語が認められる）なら、`DeveloperVocabulary` の一覧に足す・外す。ローマ字としても読める語（`jira`＝じら のような形）は日本語の文を英語と誤るので足さない
   2. 英単語をローマ字のつもりで読んだときに、日本語として打った文には出てこないかなの並びになるなら、`KanaNaturalness` の判定を広げる
   3. すでにある規則を少し広げれば直るなら、その規則を広げる（新しい規則を足さない）
   4. 1〜3 で直らないときだけ、新しい個別の規則を足す。そのときはコミットメッセージに「1〜3 で直らなかった理由」を書く
   - どれで直したか（語彙・不自然さ・規則を広げた・個別の規則）を、`loop-log.md` のメモと報告に書く
   - どの直し方でも、今の規則の考え方（`docs/live-conversion-panel/spec.md` の 10.4・10.5）に沿わせ、特定の例文だけに効く書き方は避ける。`DeveloperVocabulary` に足すのは、開発の言葉や製品名として一般に通じる語に限る（例文に出た語をそのまま足すだけの直しにしない）
   - 直したら、例文にない日本語だけの文で崩れないかも試す。とくに、英単語と同じ綴りになるカタカナ語（ライン＝rain、サイン＝sain、パン＝pann など）や、直した形に近い日本語の文を 5 文以上、小さなテストで打って確かめる。英字が出たら直し方を変える。崩れかけた文は ja の例文として足し、`fixed` を付ける（33 回目に、icon＋wo の直しが「ラインを引く」を「rainを引く」にした）
6. **確かめる（後）**：`Tools/mixed_input_eval.sh {{WORKDIR}}/after.json --all`
7. **合否**：`python3 -I Tools/mixed_input_eval_compare.py {{WORKDIR}}/before.json {{WORKDIR}}/after.json`
8. **合格なら**：「新しく正解と一致した行」すべてのタグに `fixed` を足す。`swiftlint --quiet --strict` が通ることを確かめ、`git add -A Core docs && git commit` する。コミットメッセージには、直した外れと、合否のスクリプトが出した指標の表を書き、最後に `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` を付ける
   **不合格なら**：`git checkout -- Core` でコードの変更だけを取り消す。直し方を変えて 5. からやり直してよいのは 3 回まで。3 回とも不合格なら、取り消したままにする
9. **記録する**：`loop-log.md` に 1 行足してコミットする（`git add docs/mixed-input-eval && git commit -m "改善サイクル {{CYCLE}}：記録"`）
10. **報告する**：最後のメッセージを次の形で 6 行以内にする

```
回：{{CYCLE}}
合否：合格 / 不合格 / 直すものなし
選んだ外れ：…
直し方：語彙 / 不自然さ / 規則を広げた / 個別の規則（理由）/ なし
指標（前 → 後）：完全一致 a → b、英字一致 c → d、日本語を英語と誤った e → f、holdout 英字一致 g → h
人に決めてほしいこと：なし / human-decisions.md に n 件足した
```
