# keyboard-itda (키보드잇다)

한국어/영어처럼 문자 체계가 다른 두 언어를 오가며 타이핑할 때, 입력 소스 전환을 깜빡해 잘못 찍힌 단어를 올바른 언어로 바꾸고 입력 소스까지 전환하는 macOS 메뉴바 앱.

- 상태: M3 자동 변환 + 스위치(학습) 사용자 테스트 중 — `docs/testing.md`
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
