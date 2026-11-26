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
if [[ $app == Ghostty ]]; then
  # The new instance does not always take the focus from the person's own Ghostty window;
  # bring that one process forward, by the pid whose command line names probe.command.
  probe_pid=$(pgrep -nf "ghostty.*probe.command" || true)
  [[ -n $probe_pid ]] && osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $probe_pid) to true" >/dev/null 2>&1
  sleep 1
fi
# Going through the installed app teaches it words (the switch learns); keep the person's
# own list and put it back afterwards, restarting the app so it reads it again.
learned="$HOME/Library/Application Support/keyboard-itda/learned.json"
via_app=$([[ ${@[(Ie)--via-app]} -gt 0 ]] && echo yes || echo no)
if [[ $via_app == yes ]]; then
  if [[ -f "$learned" ]]; then cp "$learned" "$scratch/learned.backup"; else rm -f "$scratch/learned.backup"; fi
  # Cases are written for an app that has learned nothing yet.
  rm -f "$learned"
  pkill -x keyboard-itda || true
  sleep 0.5
  open "$HOME/Applications/keyboard-itda.app"
  sleep 3
fi
# Calling the converter directly races the installed app's own automatic conversion, so
# that app is quit for the run and started again afterwards.
app_was_running=$(pgrep -x keyboard-itda >/dev/null && echo yes || echo no)
if [[ $via_app == no && $app_was_running == yes ]]; then pkill -x keyboard-itda || true; sleep 0.5; fi
rc=0
# Without --probe the binary starts as the ordinary app (its first-run window), so it is
# always passed, whatever else was given.
args=("$@")
[[ ${args[(Ie)--probe]} -eq 0 ]] && args=(--probe "${args[@]}")
"$root/App/.build/debug/keyboard-itda" "${args[@]}" || rc=$?
if [[ $via_app == no && $app_was_running == yes ]]; then open "$HOME/Applications/keyboard-itda.app"; fi
if [[ $via_app == yes ]]; then
  pkill -x keyboard-itda || true
  sleep 0.5
  if [[ -f "$scratch/learned.backup" ]]; then cp "$scratch/learned.backup" "$learned"; else rm -f "$learned"; fi
  open "$HOME/Applications/keyboard-itda.app"
fi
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
