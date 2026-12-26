# wtd_plan

**AI와 나눈 대화를 할 일 앱 wtd의 계획으로 바꿔 넣는 MCP 서버예요.**

"지금까지 얘기한 것 계획으로 정리해서 wtd에 넣어 줘"라고 하면, AI가 프로젝트, 할 일, 기간, 순서를 데이터로 정리해 이 서버에 보내요. 서버는 무엇이 바뀔지 먼저 보여 주고, 확인을 받으면 한 번에 넣어요. 간트와 칸반은 wtd가 그려요.

> **지금 상태:** 첫 버전이에요. 시험용 저장소(파일 하나)에만 넣어요. **진짜 wtd에는 아직 연결되지 않아서, 넣어도 wtd 화면에는 나타나지 않아요.**

## 무엇이 좋은가요

- **다시 넣어도 두 벌이 안 돼요.** 같은 계획을 또 보내면 달라진 것만 고쳐요.
- **내가 고친 것을 지켜요.** 옮긴 날짜, 완료 표시, 버린 할 일을 AI가 덮어쓰지 않아요.
- **넣기 전에 볼 수 있어요.** 미리 본 뒤에 데이터가 바뀌었으면 넣지 않고 멈춰요.
- **한 번에 되돌려요.** 넣은 묶음을 통째로 없던 일로 할 수 있어요.

## 무엇이 필요한가요

| 필요한 것 | 왜 |
|---|---|
| [Dart SDK](https://dart.dev/get-dart) 3.14 이상 | 서버를 만들 때 써요. |
| 인터넷 | 처음 만들 때 패키지와 SQLite를 내려받아요. 만든 뒤에는 인터넷을 쓰지 않아요. |
| MCP를 쓰는 AI 앱 | Claude Code나 Claude Desktop 같은 것이에요. |

wtd는 아직 없어도 돼요. 계정, API 키, 비밀번호도 필요 없어요.

## 5분 안에 써 보기

```bash
git clone -b claude/keen-cray-ojwg23 https://github.com/dainslife/ddddd.git
cd ddddd
dart pub get
dart build cli -o build/cli
claude mcp add wtd-plan -- "$PWD/build/cli/bundle/bin/wtd_plan_mcp" --db "$PWD/test.sqlite" --mode read-write
```

Claude Code를 새로 열고 이렇게 말해 봐요.

> 이사 준비 계획을 세워서 wtd-plan에 넣어 줘. 넣기 전에 먼저 보여 줘.

Claude Desktop에 연결하는 방법과 자세한 사용법은 [사용 매뉴얼](docs/manual.md)에 있어요.

## 도구 네 개

| 이름 | 하는 일 | 데이터를 바꾸나요 |
|---|---|---|
| `preview_plan` | 넣으면 무엇이 바뀔지 보여 줘요 | 아니요 |
| `apply_plan` | 미리 본 그대로 넣어요 | 네 |
| `get_plan` | 지금 계획을 읽어요 | 아니요 |
| `undo_plan` | 넣은 묶음 하나를 되돌려요 | 네 |

## 문서

- [사용 매뉴얼](docs/manual.md): 설치, 쓰는 법, 규칙, 문제 해결
- [wtd 매뉴얼(초안)](docs/wtd-manual.md): 할 일 앱 wtd가 무엇이고 어떻게 움직이는지
- [예제 간트](docs/demo/gantt.html): 내려받아 브라우저로 열어요
- [wtd에 붙이기](docs/integration-guide.md): 맥에서 할 다음 작업
- [wtd에 대한 가정](docs/wtd-assumptions.md): 맥에서 확인할 것

## 개발할 때

`tools/check.sh`가 형식, 분석, 시험, 예제를 한 번에 확인해요. 예제 간트는 `dart run tools/make_demo.dart`로 다시 그려요.

## 코드 자리

- `lib/src/core/`: 검사, 날짜 계산, 짝짓기, 차이 계산. 파일, 시계, MCP를 직접 쓰지 않아요.
- `lib/src/plan_service.dart`: 도구 네 개의 동작.
- `lib/src/store/`: wtd와 닿는 인터페이스 `PlanStore`와 시험용 SQLite 구현.
- `lib/src/mcp/`: 도구 이름, 설명, 등록.
- `lib/src/wtd_rules.dart`: wtd에 대한 가정 전부.
