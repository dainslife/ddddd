# wtd_plan

AI가 대화에서 정리한 계획(프로젝트, 할 일, 기간, 순서)을 할 일 앱 wtd에 한 번에 넣는 MCP 도구예요. 같은 계획을 다시 넣으면 할 일이 두 벌 생기지 않고 갱신돼요. 간트와 칸반은 wtd가 그려요.

지금은 시험용 저장소로만 돌아가요. 진짜 wtd에는 아직 연결하지 않았어요.

- 예제 간트: [docs/demo/gantt.html](docs/demo/gantt.html) (내려받아 브라우저로 열어요)
- wtd에 붙이는 방법: [docs/integration-guide.md](docs/integration-guide.md)
- wtd에 대한 가정: [docs/wtd-assumptions.md](docs/wtd-assumptions.md)

## 도구

| 이름 | 하는 일 | 쓰기 |
|---|---|---|
| `preview_plan` | 무엇이 바뀔지 보여 줘요 | 안 해요 |
| `apply_plan` | 미리 본 그대로 한 묶음으로 넣어요 | 해요 |
| `get_plan` | 지금 계획을 읽어요 | 안 해요 |
| `undo_plan` | 넣은 묶음 하나를 통째로 되돌려요 | 해요 |

입력 예는 [docs/demo/plan.json](docs/demo/plan.json)에 있어요.

## 돌려 보기

Dart 3.14 이상이 필요해요.

```bash
tools/check.sh                      # 형식, 분석, 시험, 예제를 한 번에 확인
dart run bin/wtd_plan_mcp.dart --db test.sqlite --mode read-write
dart run tools/make_demo.dart       # 예제 간트 다시 그리기
```

`--mode`를 안 적으면 읽기 전용이에요. 다른 앱이 만든 DB 파일은 열지 않아요.

## 기획에 없어서 정한 것

- **마일스톤도 같은 제목이면 멈춰요.** 그래서 마일스톤도 `id`와 `allow_duplicate`를 받아요. 빼는 기능은 없어요.
- **key는 할 일과 마일스톤을 통틀어 하나씩만 써요.**
- **우리가 `remove`로 뺀 할 일을 다시 넣으면 되살려요.** 사용자가 버린 것은 되살리지 않아요.
- **사용자가 끊은 순서와 지운 구획도 다시 만들지 않아요.** 구획 이름을 바꾸면 새 이름을 따라가요.
- **앞 할 일 가운데 하나라도 날짜가 없으면** 시작일을 계산하지 않고 비워 둬요.
- **사용자가 날짜 한쪽만 옮겨서** 계획을 넣으면 앞뒤가 뒤집힐 때는 사용자 날짜를 지켜요.
- **취소된 할 일도** 완료된 것처럼 다시 열지 않아요.
- **적용 결과는 저장소에 남아요.** 서버를 껐다 켠 뒤 같은 `preview_id`로 불러도 두 번 쓰지 않아요. 적용하지 않은 미리 보기는 서버를 끄면 사라져요.
- **바꿀 것이 없으면** 묶음을 만들지 않아요. 이때 `batch_id`는 null이에요.
- **미리 보기에는 메모 내용 대신 글자 수만 나와요.**

## 코드 자리

- `lib/src/core/`: 검사, 날짜 계산, 짝짓기, 차이 계산. 파일, 시계, MCP를 직접 쓰지 않아요.
- `lib/src/plan_service.dart`: 도구 네 개의 동작.
- `lib/src/store/`: wtd와 닿는 인터페이스 `PlanStore`와 시험용 SQLite 구현.
- `lib/src/mcp/`: 도구 이름, 설명, 등록.
- `lib/src/wtd_rules.dart`: wtd에 대한 가정 전부.
