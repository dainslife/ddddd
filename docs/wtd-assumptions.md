# wtd에 대한 가정

12월 17일 설계 문서를 바탕으로 했어요. **실제 wtd 코드는 보지 못했어요.** 맥에서 하나씩 확인하고, 다르면 이 문서와 `lib/src/wtd_rules.dart`를 함께 고쳐요. 코드에서 wtd를 가정하는 곳은 그 파일뿐이에요.

## 설계 문서에 있던 것

| 가정 | 다르면 고칠 곳 |
|---|---|
| project: title, status, start_date, due_date | `wtdColumns` |
| heading: project_id, title | `wtdColumns` |
| task: project_id, heading_id, parent_task_id, title, notes, status, workflow_state, start_date, due_date, recurrence_rule, deleted_at | `wtdColumns`, `_taskColumnOf` |
| 하위 할 일은 한 단계만 | `plan_builder.dart`의 `_checkFamilies` |
| status는 open/completed/canceled, workflow_state 분류는 unstarted/started/completed | `_planStatusOf`, `_statusColumns` |
| task_dependency: finish_to_start, 뒤 시작일 = 앞 due_date + lag_days | `defaultLagDays`, `newDependencyColumns` |
| milestone: project_id, title, date | `wtdColumns` |
| 모든 쓰기는 change_log에 batch_id와 source를 남겨요 | `PlanStore` 구현 |
| 지우기는 deleted_at만 채워요 | `deletedAtColumn` |
| id는 UUIDv7, 날짜는 YYYY-MM-DD | `ids.dart`, `dates.dart` |

## 문서에 없어서 짐작한 것

이쪽을 먼저 확인해요.

- [ ] 열린 프로젝트의 status도 `open`이에요.
- [ ] project, heading, task_dependency, milestone에도 `deleted_at`이 있어요. 없으면 우리가 뺀 순서와 되돌리기로 없앤 것을 어떻게 지울지 정해야 해요.
- [ ] 순서의 종류를 담는 칸 이름은 `type`이고, 두 할 일을 가리키는 칸은 `predecessor_id`와 `successor_id`예요.
- [ ] `workflow_state`에 분류 이름이 그대로 들어가요. 실제로는 프로젝트마다 정한 상태의 id일 수 있어요. 그러면 분류를 찾아 견주고, 쓸 때는 그 분류의 기본 상태를 골라요.
- [ ] 완료할 때 status와 workflow_state를 함께 바꾸면 돼요. 완료 시각 같은 칸이 더 있으면 직접 쓰지 말고 wtd의 완료 명령을 써요.
- [ ] 부모를 휴지통에 보내도 하위는 따라가지 않아요. 그래서 하위가 남으면 빼기를 거절해요.
- [ ] 마일스톤의 date는 비울 수 없어요.
- [ ] 할 일을 옮겨도 뒤 할 일이 자동으로 밀리지 않아요. 자동으로 밀린다면, 밀린 날짜가 사용자가 고친 값으로 보여서 그다음부터 계획 날짜가 들어가지 않아요.
- [ ] 정렬 순서나 updated_at처럼 꼭 채워야 하는 칸은 wtd 명령이 알아서 채워요.
