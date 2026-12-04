#!/bin/bash
# 英単語の自動判定のモデルの設定を探すループ（LLM を使わない。docs/mixed-input-model/plan.md の「探すループ」）
#
#   Tools/mixed_input_model_search.sh <書き出すフォルダ> [試す数（既定 10000）] [何回ごとに答え合わせを回すか（既定 500）]
#
# 学習の道具（mixed-input-trainer search）で設定を変えては学習し、確かめ用の文で点を付けて、いちばん良いものを
# <書き出すフォルダ>/best-model.json に残す。区切りごとに、いちばん良いモデルでエンジンを通した答え合わせを回し、
# 規則の結果（docs/mixed-input-model/rules-baseline.json）と比べて <書き出すフォルダ>/report.md に書く。
# 止めてもよい。同じフォルダを渡すと、記録（log.jsonl）の続きから試す
# 学習データのフォルダは MIXED_INPUT_DATA で変えられる（既定 docs/mixed-input-model/data。記事のデータを足すときは plan.md の「記事から作るデータ」）
set -u -o pipefail

if [ "$#" -lt 1 ]; then
    echo "使い方：$0 <書き出すフォルダ> [試す数] [何回ごとに答え合わせを回すか]" >&2
    exit 2
fi
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
TOTAL="${2:-10000}"
CHUNK="${3:-500}"
DATA="${MIXED_INPUT_DATA:-docs/mixed-input-model/data}"

cd "${REPO_ROOT}"
swift build -c release --package-path Core --product mixed-input-trainer > "${OUT}/build.log" 2>&1 || {
    echo "学習の道具のビルドに失敗した。ログ：${OUT}/build.log" >&2
    exit 1
}
TRAINER="$(swift build -c release --package-path Core --show-bin-path)/mixed-input-trainer"

done_count=0
while [ "${done_count}" -lt "${TOTAL}" ]; do
    n=$(( TOTAL - done_count < CHUNK ? TOTAL - done_count : CHUNK ))
    "${TRAINER}" search "${DATA}" docs/mixed-input-eval/corpus.tsv "${OUT}" "${n}" >> "${OUT}/search.log" 2>&1 || {
        echo "探すのが止まった。ログ：${OUT}/search.log" >&2
        exit 1
    }
    done_count=$(( done_count + n ))
    # いちばん良いモデルが変わったときだけ、エンジンを通した答え合わせを回す
    if [ ! -f "${OUT}/evaluated.json" ] || ! cmp -s "${OUT}/best.json" "${OUT}/evaluated.json"; then
        MARGIN="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["config"]["margin"])' "${OUT}/best.json")"
        MIXED_INPUT_MODEL="${OUT}/best-model.json" MIXED_INPUT_MARGIN="${MARGIN}" Tools/mixed_input_eval.sh "${OUT}/eval.json" > /dev/null 2>&1
        {
            echo "# 探すループ：${done_count} 回まで（$(date '+%Y-%m-%d %H:%M')）"
            echo
            echo '```json'
            cat "${OUT}/best.json"
            echo
            echo '```'
            echo
            # 漢字への変換はスコープ外なので、英単語の自動判定の指標だけを載せる
            python3 -I Tools/mixed_input_eval_compare.py docs/mixed-input-model/rules-baseline.json "${OUT}/eval.json" | sed -n '1,10p' | grep -E '^\| (指標|---|英字一致|日本語の文を英語と誤った|holdout の英字一致|文の数)'
        } > "${OUT}/report.md"
        cp "${OUT}/best.json" "${OUT}/evaluated.json"
    fi
    echo "${done_count} / ${TOTAL} 回：$(tail -1 "${OUT}/search.log")"
done
