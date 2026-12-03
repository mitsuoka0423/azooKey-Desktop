# 改善サイクルの記録

1 サイクル 1 行。行を足すだけにする（docs/mixed-input-eval/cycle.md）。指標は「前 → 後」。

| 回 | 選んだ外れ | 合否 | 完全一致 | 英字一致 | 日本語を英語と誤った | holdout 英字一致 | コミット | メモ |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 英単語の後ろの wo（config＋wo、bug＋wo が「ぐぉ」と読まれる） | 合格 | 51 → 53 | 54 → 55 | 2 → 2 | 9 → 9 | 9cdc0f9 | Tools/mixed_input_eval.sh が macOS の bash 3.2 で FILTER[@] unbound になるため、修正した写しで測った |
| 2 | 英単語の後ろの de（google＋de、Google＋de が「googled」と過去形で取られ、で が食われる） | 合格 | 56 → 58 | 58 → 60 | 2 → 2 | 11 → 11 | e574288 | |
| 3 | 大文字で始まる語の途中の短い英単語（Swift の ft が先に英語と取られ、S だけで切れる） | 合格 | 62 → 64 | 64 → 66 | 2 → 2 | 13 → 14 | eeb21da | Chrome（holdout）も直った |
| 4 | 英単語の末尾の重ねた子音の後ろの同じ子音（access＋suru の ss｜s を促音の組と見て、語の切れ目にできなかった） | 合格 | 68 → 69 | 70 → 71 | 2 → 2 | 16 → 16 | faccdac | |
| 5 | 英単語の直前の英単語にまたがる辞書の語（squash mergeして の site が「解し｜て」の「し」と読まれず英語のままになる） | 合格 | 83 → 84 | 87 → 88 | 2 → 2 | 23 → 23 | 4c00a10 | |
| 6 | 英単語の直後に同じ子音が 2 つ続く切れ目（terminal＋de＋command の command の co｜mm を deco で切っていた） | 合格 | 87 → 88 | 91 → 92 | 2 → 2 | 24 → 24 | 2f40c73 | |
| 7 | 大文字が続く略語のあとの助詞（AWS＋no＋S3 の AW が英単語と見つかって切られ、Sno が 1 語になる） | 合格 | 91 → 92 | 96 → 97 | 2 → 2 | 26 → 26 | 21fcb30 | |
| 7 | 大文字が続く略語のあとの助詞（AWS＋no＋S3 の AW が英単語と見つかって切られ、Sno が 1 語になる） | 合格 | 91 → 92 | 96 → 97 | 2 → 2 | 26 → 26 | 294adff | |
| 8 | 語の頭の小文字 1 字＋大文字で始まる英単語（iPhone の i が「異」と読まれ、異Phone になる） | 合格 | 96 → 97 | 101 → 102 | 2 → 2 | 28 → 28 | 514f0b0 | 新しい 4 文は最初から一致（fixed 済み） |
| 9 | 大文字で始まる英単語の途中から始まる小文字の語（GitHub＋de＋tag の Hubdetag の bd が英単語と見つかり、GitHubd になる） | 合格 | 100 → 102 | 105 → 107 | 2 → 2 | 30 → 31 | 56b276e | Dockerd 重（holdout）も直った |
| 10 | 英単語の後ろの付属語が、次の語の頭と 1 つの語になっているとき（merge＋site＋kara の「解し｜てからで」で site が「し＋て」と見られず mergesite になる） | 合格 | 104 → 106 | 109 → 112 | 2 → 0 | 32 → 32 | e35928f | 「待って」（matte）も直った。新しい 4 文のうち 2 文は最初から一致（fixed 済み）。iOS＋no（異OS、holdout）は外れのまま |
| 11 | 「で」で終わる英単語の後ろの wo（code＋wo が「子でを」と読まれる。助詞「で」の後ろに「を」は来ない） | 合格 | 109 → 110 | 115 → 117 | 0 → 0 | 34 → 34 | 9618a12 | 新しい 4 文のうち 3 文は最初から一致（fixed 済み）。node＋wo も英字は直った。Jenkins＋de（J絵nkins）は、小文字の kins が先に英単語と見つかり、PR＋ni と同じ形で規則では分けられず外れのまま |
| 12 | 空白のすぐ後ろで助詞から始まる読み（release＋note が「release の手」になる） | 合格 | 113 → 115 | 120 → 123 | 0 → 0 | 36 → 38 | ef90c00 | 新しい 4 文のうち 3 文は最初から一致（fixed 済み）。holdout の release note も直った。Jenkins＋de は外れのまま（human-decisions 済み） |
| 13 | （直すものなし。非 holdout の英字の外れは Jenkins＋de のみで human-decisions 済み。残りは holdout か漢字の選び方） | 直すものなし | 119 → 119 | 127 → 127 | 0 → 0 | 40 → 40 | - | 新しい 4 文は最初から一致（fixed 済み） |
| 14 | ローマ字としても読める短い英単語が、途中から始まる長い英単語の頭にすぎないとき（no＋link の noli が英単語と見つかり noliンクォになる） | 合格 | 122 → 124 | 130 → 132 | 0 → 0 | 42 → 42 | 85d9fd3 | 最初の直す材料は note（入力の先頭の note は「の手」とも読める）で直せず human-decisions に記載し、2 文足し直した。新しい 6 文のうち 3 文は最初から一致（fixed 済み） |
| 15 | （直すものなし。非 holdout の英字の外れは Jenkins＋de と note＋ni（先頭の note）のみで human-decisions 済み。直す材料を 2 回足し直したが、4 文とも最初から一致） | 直すものなし | 131 → 131 | 139 → 139 | 0 → 0 | 43 → 43 | - | 新しい 8 文のうち 7 文は最初から一致（fixed 済み）。holdout の GitLab＋no＋CI＋ga（GitLabのCIg青地た）は外れのまま |
| 16 | 大文字の略語の後ろの助詞と小文字の英単語（CI＋de＋workflow が CId重workflow になる。cid が英単語と認められていた） | 合格 | 138 → 139 | 147 → 148 | 0 → 0 | 49 → 49 | add25d7 | 新しい 4 文のうち 3 文は最初から一致（fixed 済み）。holdout の GitHub＋no＋PR＋ni＋label（漢字の選び方のみ）は外れのまま |
| 17 | n で終わる長い英単語（4 文字以上）の後ろの no・ni（nn＋母音は「んお」になるので日本語の「んの」とは読めない。token＋no が都県お） | 合格 | 142 → 143 | 151 → 152 | 0 → 0 | 51 → 51 | e3ea04b | 新しい 4 文のうち 3 文は最初から一致（fixed 済み）。rebase＋force push は既存の文と同じ形（重複） |
| 18 | 大文字の略語のすぐ後ろの小文字を略語と 1 語の英単語にしない（CI＋ga が cig と見え CIg青地た になる） | 合格 | 144 → 146 | 153 → 155 | 0 → 0 | 50 → 51 | 6ff056a | 新しい 4 文のうち 3 文は最初から一致（fixed 済み）。同じ形の holdout（SlackのDM）も一致。CIga＋toottara（gato が英単語と見える）は外れのまま |
| 19 | 大文字で始まる英字の後ろの、ローマ字として読めない小文字から大文字へ続く名前（PostgreSQL の Post＋gre＋SQL が PostgれSQL になる） | 合格 | 148 → 149 | 157 → 158 | 0 → 0 | 52 → 52 | 1a9201d | 新しい 4 文のうち 2 文は最初から一致（fixed 済み）。mainbranch＋no（holdout、枚nbranch）は外れのまま |
| 20 | n で終わる長い英単語（5 文字以上）の後ろの wo（token＋wo が都県を。n の後ろの wo は「んを」とも読めるので短い語は除く） | 合格 | 153 → 154 | 162 → 163 | 0 → 0 | 54 → 54 | 00f9646 | 最初の直す材料 site（先頭の siteni、して＋に）は直せず human-decisions に記載し、2 文足し直した。新しい 6 文のうち 4 文は最初から一致（fixed 済み）。GitHub＋no＋Wiki＋no＋page（パげ）は外れのまま |
| 22 | 小文字 1 字で始まる名前の後ろが大文字の略語（iOS の OS が 2 字で足りず 異OS になる） | 合格 | 162 → 163 | 172 → 173 | 0 → 0 | 58 → 58 | a496a12 | 規則を広げた（＋語彙 os）。新しい 4 文のうち 3 文は最初から一致（fixed 済み）。holdout の branch protection（漢字の選び方のみ）は外れのまま |
| 23 | 大文字で始まる英単語の途中から小文字の英単語を探さない（Actions の s から snow が見つかり、Actionsnowor と取り違えて workflow を探せなかった） | 合格 | 166 → 167 | 177 → 178 | 0 → 0 | 60 → 60 | 347144a | 規則を広げた。新しい 4 文のうち 3 文は最初から一致（fixed 済み）。mergeしてからissueがcloseされたか確認する は英字一致だが「か」が落ちる（エンジン側）。holdout は変化なし |
| 24 | 語の頭が、辞書の語＋ひらがな 1 字の並びで読める英単語（page が「パ＋げ」と読まれ パげ になる）。末尾の 1 字が付属語（助詞・助動詞）のときだけ日本語とみなす | 合格 | 171 → 173 | 182 → 184 | 0 → 0 | 62 → 63 | f7ed467 | 規則を広げた。新しい 4 文は最初から一致（fixed 済み）。既存の pagewoscrollsuru（holdout）と GitHubのWikiのpage も同じ原因で直った |
| 25 | 英単語の終わりが辞書のひらがなだけの語の途中に当たるとき（request＋wo が two と読まれ、いれる が い｜れる に分かれて ire が英単語になり ireる になった） | 合格 | 176 → 177 | 187 → 188 | 0 → 0 | 65 → 65 | 8c69a7a | 個別の規則（cutsKanaWord を足した。語彙・不自然さ・既存の規則では直らなかった）。新しい 4 文のうち 3 文は最初から一致（fixed 済み）。MixedInputDetector は 852 行 |
| 26 | （直すものなし。非 holdout の英字の外れは Jenkins＋de・note＋ni・site＋ni・node＋no（先頭の node、のでの）のみで human-decisions 済み。直す材料を 2 回足し直し、新しい 4 文は最初から一致） | 直すものなし | 183 → 183 | 195 → 195 | 0 → 0 | 67 → 67 | - | 新しい 10 文のうち 9 文は最初から一致（fixed 済み）。nodenoversion は先頭の node が「のでの」と読めるので human-decisions に記載 |
| 27 | 略語の後ろに小文字が続いて 1 つの英単語になる形（VSCode が VSC＋odede と分けられ VSCオデterminal になった） | 合格 | 191 → 192 | 203 → 204 | 0 → 0 | 73 → 73 | a408172 | 規則を広げた（acronymBeforeParticle）。新しい 4 文は最初から一致（fixed 済み）。MixedInputDetector は 867 行 |
| 28 | 英単語の候補の後ろに、母音を足しても日本語にならない子音が 2 つ続く形（main＋branch の br。main が「マイン」に収まり 枚nbranch になった） | 合格 | 196 → 197 | 208 → 209 | 0 → 0 | 75 → 75 | 8497286 | 規則を広げた（readsUnnaturallyWithNext）。新しい 4 文は最初から一致（fixed 済み）。MixedInputDetector は 883 行 |
| 29 | 英単語の終わりが、重ねた子音の組の途中に当たるとき（backup＋wo＋off の woof が英単語と見つかり、f が残って backupwooff になる） | 合格 | 203 → 204 | 215 → 216 | 0 → 0 | 76 → 76 | 8692548 | 規則を広げた（lowercaseEnglishRanges）。最初の直す材料 codenonote（先頭の code、「子での」）は直せず human-decisions に記載し、2 回足し直した。新しい 10 文のうち 7 文は最初から一致（fixed 済み）。token＋ga＋なくなったので＋node は外れのまま。MixedInputDetector は 885 行 |
| 30 | （直すものなし。非 holdout の英字の外れは note＋ni・site＋ni・node＋no・code＋no・token＋ga のみで、すべて human-decisions 済み。直す材料を 2 回足し直し、新しい 12 文は英字がすべて最初から一致） | 直すものなし | 215 → 215 | 228 → 228 | 0 → 0 | 82 → 82 | - | 新しい 12 文のうち 11 文は完全一致、merge commitwoPRnireru の打ち間違いは直して一致（fixed 済み）。tokenganakunattanodelogoutsuru は先頭の token が「都県が」と読めるので human-decisions に記載。MixedInputDetector は 885 行のまま |
| 31 | 入力の先頭が助詞「の」で始まる読み（note＋ni が「の手」、node＋no が「のでの」になる。日本語の文は助詞から始まらない） | 合格 | 222 → 226 | 235 → 239 | 0 → 0 | 89 → 89 | HEAD | 規則を広げた（startsWithParticleAfterSpace を先頭にも当てた。先頭は「の」のみ。他の助詞も当てると tomatowokau が壊れた）。新しい 4 文のうち holdout 2 文は最初から一致。human-decisions の note・node 2 件が解決。MixedInputDetector は 886 行 |
| 32 | 入力の先頭が「の」で始まる読みで英単語のあとが助詞でない形（nota＋ri が「のたり」の頭なのに notaリとした になる。31 回の副作用） | 合格 | 228 → 229 | 242 → 243 | 1 → 0 | 91 → 91 | HEAD | 規則を広げた（startsWithParticleAfterSpace。先頭では後ろに助詞が続くときだけ英語。最初に試した「辞書の語の途中で終わるなら英語にしない」は note・node を壊し取り消した）。新しい 4 文のうち 3 文は最初から一致。MixedInputDetector は 890 行 |
| 33 | n で終わる 4 文字の英単語のあとに「を」が続く形（icon＋wo が「遺恨を」になる） | 合格 | 232 → 233 | 247 → 248 | 0 → 0 | 93 → 93 | 35e1887 | 規則を広げた（isFollowedByParticleWoAfterN の最小の長さを 5 から 4 に）。新しい 4 文のうち 3 文は最初から一致（fixed 済み）。forksitarepo（sitar＋epo）は語尾が母音と組む語を切る案を試したが gitignore を壊し取り消し。MixedInputDetector は 890 行 |
| 33 | （親が取り消し） | 取り消し | — | — | — | — | 1994b88 | n で終わる 4 文字の語＋を を英語にする直し（35e1887）が、ラインを引く（rainwo）を rainを引く にしたので取り消した。崩れた形を ja・fixed の例文に足した |
| 34 | 小文字 1 字で始まる名前（iTerm）の直前に、母音で終わる日本語の読み（macOSno）が続く形（意Term になる）。sidebar＋no＋icon（rain＋wo と同じ形）・forksitarepo は human-decisions に記載 | 合格 | 265 → 266 | 288 → 289 | 0 → 0 | 98 → 98 | 74f5b6c | 規則を広げた（lowercaseInitialWord の前の英字の条件。n で終わる読みは除く）。直す材料を 2 回足し直した（最初の 12 文は fixed 済みの一致）。母音と組む語尾を切る案（sitar）は test＋o を壊し取り消し。MixedInputDetector は 900 行 |
| 35 | 英単語のすぐ後ろ（空白なし）に続く語の頭の de（mock＋detest が mockdetest と 1 つの英語になる） | 合格 | 273 → 274 | 302 → 303 | 0 → 0 | 100 → 100 | HEAD | 個別の規則（trimmingLeadingParticleDe。語彙・不自然さ・既存の規則では扱えなかった：detest は英単語で、日本語として読んでも不自然な並びにならず、trimmingParticleDe は語末の d 用）。直す材料を 2 回足し直した（最初の 9 文は一致）。ja を 4 文足し（de を含む形）崩れなし。MixedInputDetector は 921 行 |
| 36 | なし（直せる外れなし。残る英字の外れは human-decisions に記載済みの 5 件だけ） | 直すものなし | 274 → 281 | 303 → 312 | 0 → 0 | 100 → 102 | HEAD | 新しい 9 文（GitHub の言葉を含む文を 6 文）のうち英字の外れは 0 文で、完全一致も 8 文（ピンを抜く＝ピンを貫く は漢字の違いだけ。ja）。直す材料を 2 回足し直したがすべて最初から一致。コードは変えていない |
| 37 | なし（直せる外れなし。残る英字の外れは human-decisions に記載済みの 5 件と、新しく足した pin＋suru） | 直すものなし | 285 → 289 | 316 → 320 | 1 → 1 | 104 → 104 | HEAD | 新しい 12 文（GitHub の言葉を含む文を多数）のうち、直す材料 6 文はすべて最初から一致（fixed）。直す材料を 2 回足し直した。holdout の外れ（merge＋sita＋branch、海に）は見て直さない。コードは変えていない。human-decisions が 10 件になった |
