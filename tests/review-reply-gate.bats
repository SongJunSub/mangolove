#!/usr/bin/env bats
# ─────────────────────────────────────────────
# MangoLove: 리뷰 답변 게이트 (Stop hook) 계약 테스트
# 모델이 부른 security-review의 보고서로 턴을 끝내면 한 번 돌려보내고, 그 밖에는 통과한다.
# 트랜스크립트 줄 형태는 실제 세션 기록(Claude Code 2.1.329)에서 옮겼다.
# ─────────────────────────────────────────────

setup() {
    GATE="$BATS_TEST_DIRNAME/../lib/review-reply-gate.sh"
    T="$(mktemp -d)"
    TR="$T/t.jsonl"
    # 차단은 효능 원장에 남는다. 격리하지 않으면 개발자의 실제 원장에 쌓인다.
    export MANGOLOVE_DIR="$T/ml"
    : > "$TR"
}

teardown() {
    [ -n "${T:-}" ] && rm -rf "$T"
    return 0
}

# 모델이 Skill 도구로 security-review를 부른 줄과, 그 결과로 들어오는 메타 줄(실측 형태)
model_call() {
    cat >> "$TR" << 'EOF'
{"parentUuid":"a","isSidechain":false,"message":{"model":"claude","id":"m","type":"message","role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"Skill","input":{"skill":"security-review"},"caller":{"type":"direct"}}]},"type":"assistant","uuid":"b"}
{"parentUuid":"b","isSidechain":false,"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu_1","type":"tool_result","content":"Launching skill: security-review"}]},"uuid":"c"}
{"parentUuid":"c","isSidechain":false,"type":"user","message":{"role":"user","content":"(Re-invocation of /security-review: the skill instructions were previously loaded; the arguments or dynamic output below are new.)"},"isMeta":true,"uuid":"d"}
EOF
}

# 사용자가 /security-review를 직접 친 줄
user_slash() {
    printf '%s\n' '{"parentUuid":"e","isSidechain":false,"type":"user","message":{"role":"user","content":"<command-message>security-review</command-message>\n<command-name>/security-review</command-name>"},"uuid":"f"}' >> "$TR"
}

# 사람이 친 입력. $1 = origin 종류(human, task-notification, peer), $2 = 본문
prompt_line() {
    printf '{"parentUuid":"g","isSidechain":false,"type":"user","message":{"role":"user","content":"%s"},"origin":{"kind":"%s"},"uuid":"h"}\n' "$2" "$1" >> "$TR"
}

# API 요청 본문의 사본. 지난 대화가 통째로 들어 있어 순서 판정에서 빠져야 한다.
api_blob() {
    printf '%s\n' '{"type":"api-request-blob","sessionId":"s","blob":{"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"Skill","input":{"skill":"security-review"}}]}]}}' >> "$TR"
}

# $1 = 마지막 답변(JSON 문자열 안에 그대로 들어간다: 줄바꿈은 \n으로 적는다), $2 = stop_hook_active
run_gate() {
    run bash "$GATE" <<< "{\"hook_event_name\":\"Stop\",\"session_id\":\"s\",\"transcript_path\":\"$TR\",\"stop_hook_active\":${2:-false},\"last_assistant_message\":\"$1\"}"
}

@test "모델이 부른 security-review의 보고서로 끝나면 막는다" {
    model_call
    run_gate '# Security Review: BKO-2953\n\n이번 PR 범위에서 새로 생긴 보안 취약점은 없습니다.\n\nNo findings.'
    [ "$status" -eq 2 ]
    [[ "$output" == *"리뷰 답변 게이트"* ]]
    [[ "$output" == *"다음 단계"* ]]
}

@test "실측된 제목 형태를 모두 잡는다" {
    model_call
    local h
    for h in '# Security Review: CRS-1247 (crs 브랜치)' '# 보안 리뷰 결과: HUB2-541' \
             '# Security review: HUB2-534 ~ HUB2-538' '# CRS-1358 보안 리뷰 결과' \
             '## 보안 리뷰' '\n\n  # security review'; do
        run_gate "${h}\n\n**발견 없음.**"
        [ "$status" -eq 2 ] || { echo "놓침: $h"; false; }
    done
}

@test "판정과 다음 단계를 먼저 쓰고 보고서를 뒤에 두면 통과한다" {
    model_call
    run_gate 'security-review는 발견 0건이라 고칠 것이 없습니다. code-review 결과를 받으면 푸시하고 PR을 만듭니다.\n\n# Security Review: BKO-2953\n\nNo findings.'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "판정을 먼저 쓴 제목은 보안 리뷰라는 말이 들어 있어도 통과한다" {
    model_call
    run_gate '## 리뷰 결과: code-review와 보안 리뷰 모두 발견 없음, 푸시합니다\n\n다음 단계: PR 생성'
    [ "$status" -eq 0 ]
    run_gate '# 다음 단계: 보안 리뷰 발견 1건을 고칩니다'
    [ "$status" -eq 0 ]
}

@test "보안 리뷰가 아닌 제목은 보지 않는다" {
    model_call
    run_gate '# Code review: BKO-2953\n\n발견 없음.'
    [ "$status" -eq 0 ]
    run_gate '# 작업 결과\n\n보안 리뷰는 발견 0건입니다.'
    [ "$status" -eq 0 ]
}

@test "사용자가 /security-review를 직접 쳤으면 보고서만 내도 통과한다" {
    user_slash
    run_gate '# Security Review: X\n\nNo findings.'
    [ "$status" -eq 0 ]
}

@test "나중에 시작한 쪽이 정한다: 모델 호출 뒤의 사용자 실행은 통과, 그 반대는 차단" {
    model_call; user_slash
    run_gate '# Security Review: X\n\nNo findings.'
    [ "$status" -eq 0 ]
    model_call
    run_gate '# Security Review: X\n\nNo findings.'
    [ "$status" -eq 2 ]
}

@test "모델 호출 뒤에 사용자가 말로 보고서를 달라고 했으면 통과한다" {
    model_call
    prompt_line human '보안 리뷰 결과만 다시 정리해줘'
    run_gate '# 보안 리뷰 결과\n\n발견 없음.'
    [ "$status" -eq 0 ]
}

@test "작업 알림, 다른 에이전트 메시지, 압축 요약은 사용자 입력으로 세지 않는다" {
    model_call
    prompt_line task-notification '<task-notification><task-id>x</task-id></task-notification>'
    prompt_line peer 'Another Claude session sent a message: /security-review 끝'
    printf '%s\n' '{"type":"user","message":{"role":"user","content":"This session is being continued from a previous conversation. /security-review 를 돌렸다"},"isCompactSummary":true}' >> "$TR"
    run_gate '# Security Review: X\n\nNo findings.'
    [ "$status" -eq 2 ]
}

@test "API 요청 사본에 든 지난 호출은 순서 판정에 쓰지 않는다" {
    user_slash; api_blob
    run_gate '# Security Review: X\n\nNo findings.'
    [ "$status" -eq 0 ]
}

@test "security-review 호출 기록이 없으면 통과한다" {
    printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill":"code-review"}}]}}' >> "$TR"
    run_gate '# Security Review: X\n\nNo findings.'
    [ "$status" -eq 0 ]
}

@test "트랜스크립트를 읽을 수 없으면 통과한다" {
    model_call
    rm -f "$TR"
    run_gate '# Security Review: X\n\nNo findings.'
    [ "$status" -eq 0 ]
}

@test "한 번 돌려보낸 턴(stop_hook_active)은 같은 답이어도 놓아준다" {
    model_call
    run_gate '# Security Review: X\n\nNo findings.' true
    [ "$status" -eq 0 ]
}

@test "차단을 효능 원장에 review-reply로 남긴다" {
    model_call
    run_gate '# Security Review: X\n\nNo findings.'
    [ "$status" -eq 2 ]
    grep -rq "review-reply" "$MANGOLOVE_DIR/efficacy"
}
