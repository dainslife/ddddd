# wtd에 붙이기 (맥 세션용)

`wtd_plan`은 시험용 저장소에서 끝까지 돌아가요. 맥에서 할 일은 **`PlanStore` 하나를 wtd로 구현하고, 기존 MCP 서버에 도구 네 개를 등록하는 것**이에요. 진짜 DB는 4번까지 끝난 뒤에만 써요.

## 1. 먼저 읽기

- `apps/wtd_mcp`: 어떤 MCP 패키지를 쓰는지, 도구를 어떻게 등록하는지, 켜고 끄는 설정이 있는지
- 기존 되돌리기: change_log의 batch_id로 묶음을 되돌리는 명령이 있는지
- [wtd-assumptions.md](wtd-assumptions.md)의 "짐작한 것"을 하나씩 확인

**겹치면 wtd 것을 써요.** 읽기 전용 설정, 되돌리기, id 만들기, 로그가 이미 있으면 이 패키지 것을 버려요. wtd가 `mcp_dart`를 쓰고 있으면 `lib/src/mcp/`만 다시 쓰면 돼요. 나머지는 MCP를 몰라요.

## 2. 복사하기

`packages/wtd_plan`으로 `lib/`, `test/`, `docs/`, `pubspec.yaml`, `analysis_options.yaml`을 옮겨요. `bin/`과 `tools/`는 시험용이라 없어도 돼요. 복사한 자리에서 `dart test`가 통과하는지 먼저 봐요(`process_test.dart`는 `bin/`이 있어야 돌아요).

앱에 들어갈 코드가 `lib/sqlite_store.dart`를 가져오지 않게 해요. 시험에서만 써요. 그러면 `sqlite3`를 dev_dependencies로 옮길 수 있어요.

## 3. `PlanStore` 구현하기

쓰기는 SQL이 아니라 **wtd의 명령**을 거쳐요. 그래야 change_log, 알림, 완료 시각이 함께 맞아요. `SqliteStore`가 본보기예요.

| 함수 | 꼭 지킬 것 |
|---|---|
| `read` | 한 트랜잭션에서 읽어요. 살아 있는 것은 모두, 휴지통에 있는 것은 연결됐거나 `ids`로 물은 것만 담아요. 순서는 다른 프로젝트까지 따라가며 이어진 것을 모두 담아요. |
| `fingerprint` | `read` 결과의 `fingerprint`와 같아야 해요. 제목이 들어 있으니 로그에 남기지 않아요. |
| `writeBatch` | 한 트랜잭션 안에서 ① 같은 `requestId`가 있으면 그 결과를 돌려주고 ② 지문을 다시 견주고 ③ `rows`를 순서대로, 그다음 `links`를 써요. |
| `findBatch` | 껐다 켜도 찾을 수 있어야 해요. |
| `undoBatch` | 먼저 전부 견주고, 하나라도 바뀌었으면 손대지 않아요. 만든 구획이나 프로젝트에 사용자가 넣은 것이 있어도 거절해요. 연결도 함께 되돌려요. |

기존 되돌리기가 연결을 모르면, 연결 변경도 같은 batch_id로 change_log에 남겨서 함께 되돌아가게 해요. wtd 화면에서 되돌려도 연결이 맞아야 하기 때문이에요.

등록은 한 줄이에요.

```dart
registerPlanTools(server, PlanService(store: wtdStore, now: DateTime.now,
    newId: newUuidV7, canWrite: isWriteEnabled), log: log);
```

## 4. 연결을 저장할 자리

담을 것은 `source_key`, 종류, `key`, wtd id, 마지막에 넣은 값(JSON)이에요. 앞의 셋을 합쳐 하나뿐이어야 해요.

- **`sync_link` 확장:** 바깥 id와 wtd id를 잇는 표가 이미 있고, 마지막 값을 담을 칸을 더할 수 있으면 이쪽이에요. 다른 동기화 코드가 이 줄을 자기 것으로 읽지 않는지 꼭 확인해요.
- **새 표 `plan_link`:** 위 조건이 하나라도 애매하면 이쪽이 안전해요. 모양은 `sqlite_store.dart`에 있어요.

`requestId`와 결과를 남길 자리도 필요해요(`plan_batch`). 어느 쪽이든 DB 구조가 바뀌니 wtd의 이전(migration) 절차를 따라요.

## 5. DB 사본으로 시험하기

1. wtd를 끄고 DB를 `-wal`, `-shm` 파일까지 함께 복사해요.
2. `replan_test.dart`와 `safety_test.dart`가 새 구현으로도 통과하게 `test/support/harness.dart`의 저장소를 바꿔요.
3. 사본에 [예제](demo/plan.json)를 넣고, 다시 넣어 변경 0개를 보고, 되돌려요.
4. 사본을 wtd로 열어 간트와 칸반이 맞는지, wtd의 되돌리기로도 돌아오는지 봐요.

## 6. 맥에서 확인할 것

- [ ] 서버가 샌드박스 안의 wtd DB를 열 때 macOS가 접근을 묻는지, 거절하면 어떤 오류가 나는지
- [ ] 서버를 앱에 넣고 서명한 뒤에도 켜지는지. `dart build cli`로 만들면 실행 파일 옆 `lib/`에 라이브러리가 따로 생겨요. **함께 넣고 함께 서명해요.**
- [ ] Claude Desktop에 연결해 네 도구가 보이는지, 읽기 전용에서 쓰기가 거절되는지
- [ ] Claude Code에 연결해 같은 것을 확인: `claude mcp add wtd -- <실행 파일> <옵션>`
- [ ] wtd가 열린 채로 넣으면 화면이 바로 바뀌는지. 안 바뀌면 다른 프로세스의 쓰기를 알아채는 방법이 필요해요.
- [ ] wtd와 서버가 동시에 쓸 때 "DB가 잠겼어요" 오류가 나지 않는지
