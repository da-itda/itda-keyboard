# 개발 안내

앱을 고치거나 시험할 때 보는 문서다. 처음 방문한 사람을 위한 소개는 `README.md`(영어)와 `README.ko.md`에 있다.

- 상태: 사용자 테스트 중 — `docs/testing.md`
- 사양: `docs/keyboard-itda-spec.md`
- 계획·진행 상황: `docs/PLAN.md`
- 앱 호환 기록: `docs/compat-matrix.md`
- 개인정보 원칙: `docs/privacy.md`

## 폴더

```
docs/        사양·계획·호환 매트릭스·개인정보
Packages/    KeyboardItdaEngine (OS 의존성 없는 Swift Package)
App/         SwiftUI 메뉴바 앱
LangPacks/   언어 데이터 (ko-en, CC BY-SA 4.0, 출처 SOURCES.md)
Tools/       앱 빌드·시험 스크립트, (M3) n-gram·위험 단어·eval 도구
```

## 빌드·실행

엔진 테스트 (macOS 권한 불필요):

```
cd Packages/KeyboardItdaEngine
swift test
```

앱 빌드·설치 (Developer ID 서명, `~/Applications/keyboard-itda.app`):

```
python3 Tools/build_app.py --install --open
```

점검용 입력 기록이 든 빌드는 `--dev-log`를 붙인다(이 맥에 설치하는 빌드). 붙이지 않으면 기록 코드가 아예 들어가지 않는다.

```
python3 Tools/build_app.py --dev-log --install --open
```

처음 실행 때 손쉬운 사용·입력 모니터링 권한을 허용한다. 사용법과 테스트 순서는 `docs/testing.md`.

개발용 자가 시험 (터미널에 손쉬운 사용 권한 필요, TextEdit에 실제로 키를 입력하므로 실행 중 키보드를 만지지 않는다):

```
Tools/probe.sh                               # TextEdit, 변환 함수 직접
Tools/probe.sh --probe --via-app             # TextEdit, 설치된 앱 + 오른쪽 ⌘
Tools/probe.sh --probe --via-app --terminal  # Terminal.app (zsh -f, Return 안 누름)
Tools/probe.sh --probe --via-app --ghostty   # 별도 Ghostty 인스턴스
Tools/probe.sh --probe --via-app --auto      # 자동 변환 (--terminal, --ghostty와 함께)
Tools/probe.sh --probe-switch                # 입력 소스 전환 방식 비교
Tools/probe.sh --probe-inject                # 텍스트 주입 키코드 비교
```

언어 데이터 평가: `swift run -c release --package-path Tools/langpack langpack eval LangPacks/ko-en data/raw` (원본 데이터 만들기는 `LangPacks/ko-en/SOURCES.md`).
문장 시뮬레이션: `swift run -c release --package-path Tools/langpack langpack simulate LangPacks/ko-en Tools/langpack/scenarios.tsv [--verbose] [--app ax|terminal] [--policy 전부]` — 시나리오 문장을 여러 입력 습관으로 쳐 보고 맞은 비율을 냄. 위키 평가 문장은 `python3 -I Tools/langdata/sample_kowiki_sentences.py <dump> data/raw/ko/sentences_eval.tsv`.
개발용 입력 기록 다시 판정: `swift run -c release --package-path Tools/langpack langpack replay LangPacks/ko-en ~/Library/Logs/keyboard-itda/typing-dev.jsonl [--programs 이름목록] [--skip HH:MM-HH:MM]` — 기록된 단어를 지금 엔진으로 다시 판정해 그때와 달라진 것과 지금 바꾸는 것을 보여 줌(시각은 UTC).

터미널 시험은 창 제목이 `keyboard-itda-probe`인 창에 포커스가 있을 때만 키를 보낸다.

Developer ID가 없는 컴퓨터에서는 `--sign-identity -`를 붙여 임시 서명으로 빌드한다. 임시 서명은 다시 빌드할 때마다 권한을 새로 허용해야 한다.

## 배포 파일 만들기

```
python3 Tools/build_app.py --release --notary-profile <notarytool 키체인 프로필>
```

Apple 칩·Intel용을 한 앱으로 빌드해 개발 기록 코드가 없는지 확인하고, 앱과 디스크 이미지를 각각 공증·스테이플해 `App/.build/dist/`에 둔다. 공개하지는 않는다. 공개는 GitHub 릴리스에 올리는 것으로, 사용자가 요청할 때만 한다.

## README 데모 다시 만들기

데모는 엔진이 키 하나마다 실제로 보여 주는 글자(`trace.jsonl`)로 그린다. `playwright-core`와 Chrome, `img2webp`가 필요하다.

```
swift build -c release --package-path Tools/langpack
Tools/langpack/.build/release/langpack trace LangPacks/ko-en "slack에서 figma 링크 보낼게요" --from ko > docs/readme-demo/trace.jsonl
NODE_PATH=<playwright-core가 있는 node_modules> node docs/readme-demo/render.js <프레임 폴더>
```

프레임 폴더의 PNG를 한 장에 0.1초씩 `img2webp`로 묶어 `.github/readme/demo.webp`에 둔다. 아이콘은 `sips -s format png Assets/AppIcon.icns --out .github/readme/icon.png -Z 256`.
