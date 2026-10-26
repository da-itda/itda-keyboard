#!/bin/zsh
# Runs the replacement probe against a scratch TextEdit document.
# Needs a terminal that holds Accessibility and Input Monitoring; types real keys into
# TextEdit for about 15 seconds, so keep hands off the keyboard while it runs.
set -euo pipefail
root=${0:A:h:h}
swift build --package-path "$root/App" >/dev/null
scratch="$root/App/.build/probe"
mkdir -p "$scratch"
: > "$scratch/probe.txt"

was_running=$(pgrep -x TextEdit >/dev/null && echo yes || echo no)
open -a TextEdit "$scratch/probe.txt"
sleep 2
rc=0
"$root/App/.build/debug/keyboard-itda" "${@:---probe}" || rc=$?
# Only close TextEdit if the probe opened it; never touch someone's own documents.
if [[ $was_running == no ]]; then pkill -x TextEdit || true; fi
exit $rc
