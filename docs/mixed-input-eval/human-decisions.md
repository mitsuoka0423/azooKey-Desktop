# 人が方針を決める外れ

規則を足すと別の文を壊すしかない外れや、正解の文そのものが怪しいものを、改善サイクルがここに書く。
人が方針を決めたら、その行に決めたことを書き足す（docs/mixed-input-eval/cycle.md）。

| 回 | 打つキー | 今の結果 | 正解 | なぜ規則では決められないか | 決めたこと |
| --- | --- | --- | --- | --- | --- |
| 0 | `kitesimatta` | kiteシマッタ | 来てしまった | kite は英単語としても「来て」としても読める。英語にする規則は、kite と打ちたい人を壊す | |
| 11 | `Jenkinsdebuildwokaisisuru` | J絵nkinsでbuildを開始する | Jenkinsでbuildを開始する | 「J＋en＋kins」と「PR＋ni＋site」は形が同じで、kins が英単語（複数形）と認められるため、規則では分けられない || 構造の見直し（2026-12-03）で解決：英単語の判定に開発の言葉と製品名の一覧を足し、jenkins を英単語と認めるようにした |
| 14 | `notenipull requestnolinkwoharu` | の手にpull requestnoliンクォはる | noteにpull requestのlinkを貼る | 入力の先頭の note は「の手」とも読めるため、規則では英語にできない（kite と同じ形。空白の後ろなら助詞始まりで見分けられるが、先頭には使えない） | 31 回で解決：入力の先頭が「の」で始まる読みなら英単語と読む（規則を広げた） |
| 20 | `siteniaccesssitekaraissuewoclosesuru` | シテにaccessしてからissueをcloseする | siteにaccessしてからissueをcloseする | 入力の先頭の site は「して＋に」とも読めるため、規則では英語にできない（kite・note と同じ形。空白の後ろなら助詞始まりで見分けられる） | |
| 26 | `nodenoversionwoupgradesuru` | のでのversionをupgradeする | nodeのversionをupgradeする | 入力の先頭の node は「の＋で」とも読め、後ろの no を合わせた「のでの」も日本語として自然に読めるため、規則では英語にできない（kite・note・site と同じ形。空白の後ろなら助詞始まりで見分けられる） | 31 回で解決：入力の先頭が「の」で始まる読みなら英単語と読む（規則を広げた） |
| 29 | `codenonotewoPRnikaku` | 子でのの手をPRに書く | codeのnoteをPRに書く | 入力の先頭の code は「子で」とも読め、後ろの no を合わせた「子での」も日本語として自然に読めるため、規則では英語にできない（node・note・site と同じ形。「code＋wo」は「でを」が日本語にならないので直せたが、「での」は日本語にある） | |
| 30 | `tokenganakunattanodelogoutsuru` | 都県がなくなったnodelogoutする | tokenがなくなったのでlogoutする | 入力の先頭の token は「と＋けん」とも読め、後ろの ga を合わせた「都県が」も日本語として自然に読めるため、規則では英語にできない（code・node・note と同じ形。「のので」の node も、直前の「なくなった」と合わせて日本語に読める） | |
| 34 | `sidebarnoiconwokaeru` | sidebarのイコンを変える | sidebarのiconを変える | 「icon＋wo」は「遺恨を」とも読め、「rain＋wo」（ラインを）と同じ形。33 回目に「n で終わる 4 文字の語＋を」を英語にしたら「ラインを引く」が rain を引く になって取り消した。ほかに見分ける手がかりがない | |
| 34 | `forksitareponipushsuru` | forkしたれぽにpushする | forkしたrepoにpushする | 「sita＋repo」は「したれぽ」と日本語として読み切れ、sitar を切る規則は「test＋o」の確認（末尾の子音）を壊す。repo の前の「sita」と「sitar」のどちらが日本語かは、規則では決められない | |
| 37 | `Slacknochannelwopinsuru` | Slackのchannelをピンする | Slackのchannelをpinする | 「pin＋suru」は「ピンする」とも読め、「pin＋wo」（ピンを抜く。ja・例文あり）と同じ形。pin を英単語にすると「ピンを抜く」が pinを抜く になる。ほかに見分ける手がかりがない | |
