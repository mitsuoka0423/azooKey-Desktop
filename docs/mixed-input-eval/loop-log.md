# 改善サイクルの記録

1 サイクル 1 行。行を足すだけにする（docs/mixed-input-eval/cycle.md）。指標は「前 → 後」。

| 回 | 選んだ外れ | 合否 | 完全一致 | 英字一致 | 日本語を英語と誤った | holdout 英字一致 | コミット | メモ |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 英単語の後ろの wo（config＋wo、bug＋wo が「ぐぉ」と読まれる） | 合格 | 51 → 53 | 54 → 55 | 2 → 2 | 9 → 9 | 9cdc0f9 | Tools/mixed_input_eval.sh が macOS の bash 3.2 で FILTER[@] unbound になるため、修正した写しで測った |
