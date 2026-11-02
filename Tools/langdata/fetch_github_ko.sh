#!/usr/bin/env bash
# Korean GitHub issues (title + body) for measuring how Korean developers mix English and
# Korean (docs/language-framework.md, step 1). Only counts derived from them are kept in the
# repo; the text stays in data/raw/github-ko (not committed).
#   Tools/langdata/fetch_github_ko.sh data/raw/github-ko
set -euo pipefail
out="${1:?output folder}"
mkdir -p "$out"
phrases=("했는데" "됩니다" "안됩니다" "발생합니다" "했습니다" "해주세요" "하면" "되지 않습니다" "추가했습니다" "수정했습니다"
         "에러가" "오류가" "설치" "실행하면" "빌드" "배포" "업데이트" "버전" "문제가" "질문")
for phrase in "${phrases[@]}"; do
  for page in 1 2 3; do
    file="$out/$(printf '%s' "$phrase" | shasum | cut -c1-10)-$page.json"
    [ -s "$file" ] && continue
    gh api -X GET search/issues -f q="\"$phrase\" in:body" -f per_page=100 -f page="$page" \
      --jq '[.items[] | {url: .html_url, title: .title, body: (.body // "")}]' > "$file" || rm -f "$file"
    sleep 2.2   # 30 searches a minute
  done
done
ls "$out" | wc -l
