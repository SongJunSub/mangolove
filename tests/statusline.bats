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

# 색 코드를 지우고 한 줄을 그대로 비교한다. $1=JSON
_render() { printf '%s' "$1" | "$SL" | sed 's/\x1b\[[0-9;]*m//g'; }

# 폴더 이름과 브랜치가 다른 git 레포를 만든다. $1=폴더 이름 $2=브랜치
_git_dir() {
    local d="$BATS_TEST_TMPDIR/$1"
    mkdir -p "$d"
    git -C "$d" init -q -b "$2"
    printf '%s' "$d"
}

@test "statusline: 생각 깊이, 브랜치, PR, 사용 한도를 모두 실은 한 줄" {
    local d; d="$(_git_dir crs CRS-1436)"
    run _render '{"model":{"display_name":"Opus 5.5"},"effort":{"level":"high"},"context_window":{"used_percentage":39},"workspace":{"current_dir":"'"$d"'"},"pr":{"number":2030,"review_state":"pending"},"rate_limits":{"five_hour":{"used_percentage":23.4},"seven_day":{"used_percentage":41.2}}}'
    [ "$status" -eq 0 ]
    [ "$output" = "MangoLove | Opus 5.5 | High | crs (CRS-1436) | Context 39% | PR #2030 리뷰 대기 | 5시간 사용량 23% | 주간 사용량 41%" ]
}

@test "statusline: 폴더와 브랜치가 같으면(티켓 worktree) 하나만 쓴다" {
    local d; d="$(_git_dir CRS-1436 CRS-1436)"
    run _render '{"model":{"display_name":"Opus"},"workspace":{"current_dir":"'"$d"'"}}'
    [ "$output" = "MangoLove | Opus | CRS-1436 | Context -" ]
}

@test "statusline: git 레포가 아니면 브랜치 없이 폴더만 쓴다" {
    mkdir -p "$BATS_TEST_TMPDIR/plain"
    run _render '{"model":{"display_name":"Opus"},"workspace":{"current_dir":"'"$BATS_TEST_TMPDIR/plain"'"}}'
    [ "$status" -eq 0 ]
    [ "$output" = "MangoLove | Opus | plain | Context -" ]
}

@test "statusline: PR 리뷰 상태를 한국어로, 상태가 없으면 번호만, GitLab 은 MR" {
    local base='"model":{"display_name":"Opus"}'
    run _render "{$base,\"pr\":{\"number\":7,\"review_state\":\"approved\"}}"
    [[ "$output" == *"| PR #7 승인됨" ]]
    run _render "{$base,\"pr\":{\"number\":7,\"review_state\":\"changes_requested\"}}"
    [[ "$output" == *"| PR #7 수정 요청" ]]
    run _render "{$base,\"pr\":{\"number\":7,\"review_state\":\"draft\"}}"
    [[ "$output" == *"| PR #7 초안" ]]
    run _render "{$base,\"pr\":{\"number\":7}}"
    [[ "$output" == *"| PR #7" ]]
    run _render "{$base,\"pr\":{\"number\":7,\"kind\":\"mr\"}}"
    [[ "$output" == *"| MR !7" ]]
}

@test "statusline: 값이 없는 칸은 통째로 빠진다 (생각 깊이, PR, 한도 창 하나)" {
    run _render '{"model":{"display_name":"Opus"},"rate_limits":{"seven_day":{"used_percentage":80}}}'
    [ "$output" = "MangoLove | Opus | Context - | 주간 사용량 80%" ]
}

@test "statusline: 생각 깊이는 첫 글자를 대문자로, xhigh 는 XHigh" {
    run _render '{"model":{"display_name":"Opus"},"effort":{"level":"xhigh"}}'
    [ "$output" = "MangoLove | Opus | XHigh | Context -" ]
    run _render '{"model":{"display_name":"Opus"},"effort":{"level":"max"}}'
    [ "$output" = "MangoLove | Opus | Max | Context -" ]
}
