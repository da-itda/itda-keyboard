# keyboard-itda (키보드잇다)

한국어/영어처럼 문자 체계가 다른 두 언어를 오가며 타이핑할 때, 입력 소스 전환을 깜빡해 잘못 찍힌 단어를 올바른 언어로 바꾸고 입력 소스까지 전환하는 macOS 메뉴바 앱.

- 상태: M1 엔진 기초 완료 (두벌식 오토마타·조사 분할 후보), M2 PoC 앱 착수 전
- 사양: `docs/keyboard-itda-spec.md`
- 계획·진행 상황: `docs/PLAN.md`
- 앱 호환 기록: `docs/compat-matrix.md`
- 개인정보 원칙: `docs/privacy.md`

## 폴더

```
docs/        사양·계획·호환 매트릭스·개인정보
Packages/    KeyboardItdaEngine (OS 의존성 없는 Swift Package)
App/         SwiftUI 메뉴바 앱 — M2에서 생성
LangPacks/   언어팩 생성물 — M3에서 생성
Tools/       n-gram·위험 단어·eval 도구 — M3에서 생성
```

## 빌드·실행

엔진 테스트 (macOS 권한 불필요):

```
cd Packages/KeyboardItdaEngine
swift test
```

앱은 M2에서 만든다.
