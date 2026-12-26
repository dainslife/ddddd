#!/usr/bin/env bash
# 형식, 분석, 시험, 예제 간트를 한 번에 확인해요. 하나라도 틀리면 실패해요.
set -uo pipefail
cd "$(dirname "$0")/.."
dart pub get >/dev/null || exit 1

logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT
names=(형식 분석 시험)
dart format --output=none --set-exit-if-changed . >"$logs/0" 2>&1 & pids[0]=$!
dart analyze --fatal-infos >"$logs/1" 2>&1 & pids[1]=$!
dart test >"$logs/2" 2>&1 & pids[2]=$!

failed=0
report() { # 이름, 결과, 로그
  if [ "$2" -eq 0 ]; then echo "통과  $1"; else echo "실패  $1"; cat "$3"; failed=1; fi
}
for i in 0 1 2; do
  wait "${pids[$i]}"
  report "${names[$i]}" $? "$logs/$i"
done
tail -n 1 "$logs/2" | tr '\r' '\n' | tail -n 1
# dart 명령 둘이 같은 빌드 폴더를 두고 다투지 않게 시험 뒤에 해요.
dart run tools/make_demo.dart --check >"$logs/3" 2>&1
report 예제 $? "$logs/3"
exit $failed
