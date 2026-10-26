#!/bin/zsh
# Runs the replacement probe against a scratch TextEdit document, or with --terminal a
# Terminal.app window at a bare `zsh -f` prompt (nothing typed there is ever run: the probe
# never presses Return). Not `cat`: the tty's own line editing erases one column per wide
# character, so Korean leaves stale glyphs on screen.
# Needs a terminal that holds Accessibility and Input Monitoring; types real keys for
# about 15 seconds, so keep hands off the keyboard while it runs.
set -euo pipefail
root=${0:A:h:h}
swift build --package-path "$root/App" >/dev/null
scratch="$root/App/.build/probe"
mkdir -p "$scratch"

title=keyboard-itda-probe
if [[ ${@[(Ie)--terminal]} -gt 0 || ${@[(Ie)--ghostty]} -gt 0 ]]; then
  app=Terminal
  [[ ${@[(Ie)--ghostty]} -gt 0 ]] && app=Ghostty
  rm -f "$scratch/shell.pid"
  # The window title is what the probe checks before every key.
  printf '#!/bin/zsh\nprintf "\\033]0;%s\\007"\nclear\necho $$ > "%s/shell.pid"\nPS1="> " exec zsh -f -i\n' "$title" "$scratch" > "$scratch/probe.command"
  chmod +x "$scratch/probe.command"
  target="$scratch/probe.command"
else
  app=TextEdit
  : > "$scratch/probe.txt"
  target="$scratch/probe.txt"
fi

was_running=$(pgrep -x $app >/dev/null && echo yes || echo no)
if [[ $app == Ghostty ]]; then
  # A separate instance with its own window, so this session's Ghostty is never touched.
  open -na Ghostty --args -e "$target"
  was_running=separate
else
  open -a $app "$target"
fi
sleep 3
rc=0
"$root/App/.build/debug/keyboard-itda" "${@:---probe}" || rc=$?
# End the probe's own shell (its pid was recorded before exec), nothing else.
if [[ $app == Terminal && -f "$scratch/shell.pid" ]]; then
  kill -HUP "$(cat "$scratch/shell.pid")" 2>/dev/null || true
  sleep 1
  "$root/App/.build/debug/keyboard-itda" --probe-close-terminal
fi
if [[ $app == Ghostty ]]; then
  # Only the instance started above: the one whose command line names probe.command.
  pkill -f "ghostty.*probe.command" 2>/dev/null || true
fi
# Only close the app if the probe opened it; never touch someone's own windows.
if [[ $was_running == no ]]; then pkill -x $app || true; fi
exit $rc
