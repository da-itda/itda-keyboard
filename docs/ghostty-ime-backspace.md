# Ghostty 버그 보고 초안 (올리지 않음, 사용자 결정 대기)

조합 중인 한글 자모 하나에 Backspace를 누르면 지워지지 않고 남는다. 2026-12-03, macOS 27.0.1, Ghostty(사용 중인 버전), 입력 소스 "2-Set Korean".

---

**Title:** macOS IME: Backspace on a single-jamo Korean preedit leaves the jamo in the terminal

**Steps**
1. Select the macOS "2-Set Korean" input source.
2. At a shell prompt (`zsh -f`), type `l` (preedit shows `ㅣ`), then press Backspace.

**Expected:** the preedit is removed and nothing is inserted, as in Terminal.app and TextEdit.

**Actual:** `ㅣ` stays and is committed to the line.

The same happens whenever Backspace ends a composition that has one jamo left:

| Keys (2-Set Korean) | Terminal.app / TextEdit | Ghostty |
|---|---|---|
| `l` ⌫ (ㅣ) | (empty) | `ㅣ` |
| `r` `k` ⌫ ⌫ (가 → ㄱ → ) | (empty) | `ㄱ` |
| `l` `o` ⌫ (ㅣㅐ → ㅣ) | `ㅣ` | `ㅣㅐ` |
| `d` `k` `s` ⌫ ⌫ ⌫ (안 → 아 → ㅇ → ) | (empty) | `ㅇ` |

A Backspace that leaves a partial syllable works (`가` ⌫ gives `ㄱ`). Only the step from one jamo to nothing fails. That step is likely when the input method clears the marked text (`setMarkedText` with an empty string, or `unmarkText`), and the preedit is committed instead of dropped.

Reproduced with keys sent by a test tool and by hand at a typing pace (120 ms between keys).
