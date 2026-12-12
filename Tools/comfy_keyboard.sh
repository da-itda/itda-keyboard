#!/usr/bin/env bash
# 윈도우 PC의 컴피키보드 저장소(Documents\software\comfy-keyboard)로 맥의 기준을 보낸다.
#   Tools/comfy_keyboard.sh langpacks      LangPacks/ 를 보내고 "언어팩 동기화 (맥 <커밋>)" 로 커밋
#   Tools/comfy_keyboard.sh note "<한 줄>"  docs/from-mac.md 에 미반영 규칙 한 줄을 더하고 커밋
#   Tools/comfy_keyboard.sh status         그 저장소의 최근 커밋과 미반영 목록
# 윈도우판 코드는 이제 그 저장소가 기준이다. 여기 windows/ 는 옮기기 전 사본(windows/MOVED.md).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/Tools/windows_pc.env"
REPO='C:\Users\R\Documents\software\comfy-keyboard'
ps() { "$ROOT/Tools/windows_pc.sh" ps; }
mac=$(git -C "$ROOT" rev-parse --short HEAD)

case "${1:-}" in
  langpacks)
    git -C "$ROOT" diff --quiet HEAD -- LangPacks || { echo "LangPacks 에 커밋 안 된 변경이 있습니다. 먼저 커밋하세요." >&2; exit 1; }
    cd "$ROOT"
    git ls-files LangPacks | COPYFILE_DISABLE=1 tar --no-mac-metadata -czf - -T - \
      | ssh -o BatchMode=yes "$WINDOWS_PC" "tar -xzf - -C C:/Users/R/Documents/software/comfy-keyboard"
    ps <<PS
Set-Location '$REPO'
git add LangPacks
git diff --cached --quiet
if (\$LASTEXITCODE -eq 0) { 'LangPacks 바뀐 것 없음' } else { git commit -q -m "언어팩 동기화 (맥 $mac)"; git log --oneline -1 }
PS
    ;;
  note)
    line="${2:?한 줄을 주세요}"
    encoded=$(printf '%s' "- [ ] $line (맥 $mac)" | base64)
    ps <<PS
Set-Location '$REPO'
\$line = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$encoded'))
Add-Content -Path docs\from-mac.md -Value \$line -Encoding utf8
git add docs\from-mac.md; git commit -q -m "맥에서 온 변경 기록 (맥 $mac)"; git log --oneline -1
PS
    ;;
  status)
    ps <<PS
Set-Location '$REPO'
git log --oneline -5
'--- 미반영'
Select-String -Path docs\from-mac.md -Pattern '^- \[ \]' -Encoding utf8 | ForEach-Object { \$_.Line.Substring(0, [Math]::Min(120, \$_.Line.Length)) }
PS
    ;;
  *) sed -n '2,6p' "$0"; exit 1 ;;
esac
