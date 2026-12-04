#!/usr/bin/env bats
# ─────────────────────────────────────────────
# MangoLove: status line 렌더 + 세션 설정 주입 테스트
# ─────────────────────────────────────────────

setup() {
    REPO="$BATS_TEST_DIRNAME/.."
    SL="$REPO/lib/statusline.sh"
}

@test "statusline: MangoLove, 모델, 폴더, Context 를 | 로 잇는다" {
    json='{"model":{"display_name":"Opus"},"context_window":{"used_percentage":42.3},"cost":{"total_cost_usd":0.1234},"workspace":{"current_dir":"/x/myproj"}}'
    run bash -c "printf '%s' '$json' | '$SL' | sed 's/\x1b\[[0-9;]*m//g'"
    [ "$status" -eq 0 ]
    [ "$output" = "MangoLove | Opus | myproj | Context 42%" ]
}

@test "statusline: context 가 아직 없으면 'Context -'" {
    json='{"model":{"display_name":"Opus"},"context_window":{"used_percentage":null}}'
    run bash -c "printf '%s' '$json' | '$SL' | sed 's/\x1b\[[0-9;]*m//g'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Context -"* ]]
}

@test "statusline: invalid JSON → graceful fallback" {
    run bash -c "printf 'not json' | '$SL'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"MangoLove"* ]]
}

# 사용자가 읽고 할 일이 없는 값은 싣지 않는다: 비용(구독 요금제에서는 실제 청구가 아니다),
# 방법론 전달 방식, 완료 검사 켜짐, 85% 에서 /clear 를 권하던 안내(context 는 자동 압축된다).
@test "statusline: 비용, 전달 방식, 완료 검사, /clear 안내를 싣지 않는다" {
    json='{"model":{"display_name":"Opus"},"context_window":{"used_percentage":91.0},"cost":{"total_cost_usd":1.93}}'
    run bash -c "printf '%s' '$json' | MANGOLOVE_STATUSLINE_MODE=split MANGOLOVE_STATUSLINE_DOD=on '$SL'"
    [ "$status" -eq 0 ]
    [[ "$output" != *'$'* ]]
    [[ "$output" != *"split"* ]]
    [[ "$output" != *"dod"* ]]
    [[ "$output" != *"/clear"* ]]
}

@test "statusline: session-settings includes statusLine when on, omits when off, both valid JSON" {
    run bash -c '
      set +e
      MANGOLOVE_DIR="'"$REPO"'"
      source "$MANGOLOVE_DIR/bin/mangolove" 2>/dev/null
      on="$(mktemp)"; off="$(mktemp)"
      MANGOLOVE_STATUSLINE=on  generate_session_settings "$on"
      MANGOLOVE_STATUSLINE=off generate_session_settings "$off"
      python3 -c "import json; print(\"statusLine\" in json.load(open(\"$on\")))"
      python3 -c "import json; print(\"statusLine\" in json.load(open(\"$off\")))"
      rm -f "$on" "$off"
    '
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "True" ]
    [ "${lines[1]}" = "False" ]
}
