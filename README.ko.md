<p align="center"><img src=".github/readme/icon.png" width="88" alt="키보드잇다 아이콘"></p>

<h1 align="center">키보드잇다</h1>

<p align="center"><b>Mac에서 한/영 키를 누르지 않고 한국어와 영어를 칩니다.</b></p>

<p align="center">
  <a href="#설치">설치</a> ·
  macOS 14 이상 ·
  <a href="#개인정보">개인정보</a> ·
  <a href="#문제-해결">도움말</a> ·
  <a href="README.md">English</a>
</p>

<p align="center"><img src=".github/readme/demo.webp" width="100%" alt="한글 상태로 둔 채 같은 키를 친 두 줄. 키보드잇다가 없으면 '님차에서 랴흠 링크 보낼게요'가 되고, 있으면 'slack에서 figma 링크 보낼게요'로 바뀌며 입력 소스도 저절로 바뀝니다."></p>

입력 소스가 무엇이든 그대로 치세요. 키보드잇다가 어느 언어로 치려던 것인지 알아보고, 단어를 고치고 입력 소스까지 바꿔 둡니다.

> **초기 버전(0.1.0)입니다.** 매일 쓰며 시험하는 중입니다.

## 왜 만들었나

두 언어를 오가며 쓰다 보면 겪는 일입니다. 고개를 들어 보니 `안녕하세요`가 `dkssudgktpdy`로, `hello`가 `ㅗ디ㅣㅐ`로 찍혀 있습니다. 지우고, 한/영 키를 누르고, 다시 칩니다.

- **또 하나의 한/영 키가 아닙니다.** 다른 도구는 전환을 빠르게 해 줍니다. 키보드잇다는 아예 전환하지 않으려고 만들었습니다.
- **치는 내용은 Mac 밖으로 나가지 않습니다.** 앱에 네트워크 코드가 없습니다.
- **마지막 결정은 사용자가 합니다.** 오른쪽 ⌘를 누르면 바뀐 것을 되돌리거나 놓친 단어를 고치고, 그 선택을 기억합니다.

## 할 수 있는 일

- **치는 동안 바로잡기.** 확실한 단어는 몇 글자 만에, 나머지는 스페이스를 누를 때 바뀝니다.
- **섞어 쓴 단어도 한 번에.** `slackdptj`는 `slack에서`가 됩니다. 영어 이름과 한국어 조사를 각각 맞는 글자로 씁니다.
- **앱 이름은 영어 그대로.** 설치된 앱과 명령줄 도구의 이름을 알아봅니다.
- **고친 것을 배웁니다.** 고친 단어는 바로 적용되고, 하루 한 번 정리하며 실수로 보이는 것은 버립니다. 모두 보고 지울 수 있습니다.
- **커서 옆 작은 말풍선.** 단어를 다른 언어로 읽으면 무엇인지 보여 줍니다. 필요할 때만, 항상, 끔 중에서 고릅니다.
- **Tab으로 한글 단어 끝내기.** 끝이 분명한 단어는 Tab으로 마저 칩니다.
- **원하는 곳에서는 끄기.** 메뉴 막대에서 앱마다 끄거나 ⌃⌥⌘P로 일시정지합니다.

## 설치

1. [최신 버전](https://github.com/da-itda/itda-keyboard/releases/latest)에서 `keyboard-itda-0.1.0.dmg`를 내려받습니다. 열어서 keyboard-itda를 **Applications**로 끌어다 놓고, 그 폴더에서 엽니다. Apple의 공증을 받은 파일입니다.

2. 열리는 안내를 따라 시스템 설정에서 **손쉬운 사용**과 **입력 모니터링**을 허용합니다. 키를 따라가고 단어를 고쳐 쓰는 데 필요합니다.

3. 아무 앱에서나 쳐 봅니다. 영문 상태에서 `dkssudgktpdy`를 쳐 보세요.

로그인할 때 자동으로 열리는 것이 기본이고, 설정에서 바꿀 수 있습니다.

<details>
<summary><b>필요한 것</b></summary>

- macOS 14 이상. macOS 27에서 만들고 쓰고 있으며, 14와 15에서는 시험하지 않았습니다.
- Apple 칩 또는 Intel Mac. Intel Mac에서는 아직 써 보지 않았습니다.
- **두벌식** 한국어 입력 소스와 **ABC** 또는 **미국**. 세벌식과 구름 같은 다른 입력기는 지원하지 않습니다.

</details>

<details>
<summary><b>업데이트와 삭제</b></summary>

새 버전을 스스로 확인하지는 않습니다. 업데이트하려면 메뉴에서 키보드잇다를 종료하고, 새 파일을 내려받아 다시 Applications로 끌어다 놓습니다. 설정과 학습한 단어는 그대로 남습니다.

삭제하려면 종료한 뒤 Applications에서 지웁니다. 저장한 내용은 `~/Library/Application Support/keyboard-itda`에 있습니다.

</details>

<details>
<summary><b>직접 빌드하기</b></summary>

Xcode 16 이상(Swift 6)과 Python 3이 필요합니다. 앱은 `~/Applications`에 들어갑니다.

```sh
git clone https://github.com/da-itda/itda-keyboard.git
cd itda-keyboard
python3 Tools/build_app.py --sign-identity - --install --open
```

이 빌드는 사용자의 Mac에서만 쓰는 서명이라, 다시 빌드할 때마다 두 권한을 새로 물어볼 수 있습니다.

</details>

## 문제 해결

<details>
<summary><b>쳐도 아무것도 바뀌지 않아요</b></summary>

메뉴 막대 아이콘을 눌러 일시정지했거나 이 앱에서 꺼 두지 않았는지 봅니다. 그다음 시스템 설정 → 개인정보 보호 및 보안에서 두 권한이 켜져 있는지 확인합니다.

켜져 있는데도 안 되면 권한을 지우고 다시 허용합니다.

```sh
tccutil reset Accessibility com.keyboarditda.mac
tccutil reset ListenEvent com.keyboarditda.mac
```

</details>

<details>
<summary><b>맞게 친 단어를 바꿔 버려요</b></summary>

오른쪽 ⌘만 한 번 누르세요. 원래대로 돌아가고 그 선택을 기억합니다. 나중에 잊게 하려면 메뉴의 학습한 단어 목록에서 지웁니다.

</details>

<details>
<summary><b>게임, 원격 데스크톱, 비밀번호 칸에서 동작하지 않아요</b></summary>

일부러 그렇게 했습니다. 게임, 원격 데스크톱, 가상 머신, 비밀번호 칸, 잠금 화면에서는 키를 건드리지 않습니다.

</details>

<details>
<summary><b>입력이 막히거나 언어가 어긋나요</b></summary>

⌃⌥⌘R을 누르면 처음 상태로 돌아갑니다.

</details>

<details>
<summary><b>커서 옆에 뜨던 macOS의 한/A 표시가 사라졌어요</b></summary>

전환이 잦으면 이 표시를 그리는 macOS 서비스가 CPU를 많이 쓰는 일이 있어, 키보드잇다가 켜져 있는 동안 숨깁니다. 앱을 정상 종료하면 돌아옵니다.

</details>

해결되지 않으면 https://github.com/da-itda/itda-keyboard/issues 에 macOS 버전, 치던 앱, 친 글자와 나온 글자를 적어 주세요. 개인적인 내용은 빼 주세요.

## 개인정보

앱은 아무것도 밖으로 보내지 않습니다. 지금 치는 줄은 메모리에만 두고, 단어를 바꾸기 전에는 화면이 맞는지 보려고 커서 근처 글자를 조금 읽습니다.

직접 고친 단어는 저장합니다. `sms`와 `는`처럼 두 언어로 다 읽히는 단어는 옆 단어도 함께 저장합니다. 자동완성을 위해 친 한글 단어를 모으는 기능은 선택이고, 기본으로 꺼져 있습니다. 무엇을 쳤는지는 따로 기록하지 않습니다. 개발할 때 쓰는 기록 기능은 내려받는 앱에 들어 있지 않습니다.

파일별 내용은 [docs/privacy.md](docs/privacy.md)에 있습니다.

## 더 보기

[개발 안내](docs/development.md) · [계획과 진행 상황](docs/PLAN.md) · [외부 자료 고지](docs/THIRD_PARTY_NOTICES.md)

[MIT 라이선스](LICENSE)로 누구나 자유롭게 쓰고, 고치고, 나눌 수 있습니다. `LangPacks`의 언어 자료와 그것으로 만든 `docs`, `windows/tests`의 단어 표는 CC BY-SA 4.0입니다([출처](LangPacks/ko-en/SOURCES.md)).
