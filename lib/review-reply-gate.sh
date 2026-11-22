#!/usr/bin/env bash
# ─────────────────────────────────────────────
# MangoLove: 리뷰 답변 게이트 (Stop hook)
#
# 에이전트가 워크플로우 단계로 부른 security-review의 보고서로 턴을 끝내지 못하게 한다.
#
# 내장 security-review 스킬의 마지막 지시는 "최종 답변에는 보고서만 담고 다른 것은 쓰지 마라"다.
# 사용자가 /security-review를 직접 쳐서 보고서를 받는 용도에는 맞지만, 에이전트가 작업 중간에
# 부르면 판정, 남은 리뷰의 상태, 다음 단계가 모두 빠진 보고서 하나로 턴이 끝난다. 특히 code-review
# 와 병렬로 돌다가 보안 탐색이 먼저 끝나면, 할 일이 없어 그대로 멈춘다.
# 실측(2026-10-30 ~ 11-20): 5개 세션에서 6번, 보고서로 끝난 턴 다음 사용자 입력이 "그래서 어떡하라고",
# "그래서?"였다. 두 리뷰 결과를 판정 메시지 하나로 묶어 답한 턴에서는 이런 반문이 없었다.
#
# 판정(전부 결정적이다):
#   1. 턴의 마지막 답변(last_assistant_message)의 첫 줄이 보안 리뷰 제목인가
#      (#, ##, ### 뒤에 "security review" 또는 "보안 리뷰". 대소문자 무시, 앞쪽 빈 줄은 건너뛴다)
#   2. 이 세션에서 security-review를 마지막으로 시작한 것이 모델의 Skill 도구 호출인가
#      사용자가 /security-review를 친 기록이 그 뒤에 있으면 사용자가 보고서를 원한 것이라 막지 않는다.
#   둘 다 맞으면 exit 2로 한 번 돌려보낸다. 보고서 앞에 판정과 다음 단계를 쓰면 1이 거짓이 되어 통과한다.
#
# 막지 않는 경우(애매하면 통과한다. 게이트의 오탐은 용납되지 않는다):
#   - stop_hook_active가 true: 이미 한 번 돌려보낸 턴이다. 같은 답을 또 내도 놓아준다(무한 루프 방지)
#   - 트랜스크립트를 읽을 수 없거나 security-review 호출 기록이 없다
#   - 사용자 쪽 신호: 메타가 아니고 도구 결과도 아닌 user 줄에 /security-review가 적혀 있다.
#     사용자가 직접 친 스킬의 기록 형태는 실측하지 못해 넓게 잡았다. 사용자가 그 이름을 말하기만 해도
#     막지 않는 쪽으로 틀린다
#
# 우회: MANGOLOVE_REVIEW_REPLY_GATE=off (세션 설정에 아예 싣지 않는다)
# ─────────────────────────────────────────────
set -uo pipefail

case "${BASH_SOURCE[0]}" in
    /*)  GATE_DIR="${BASH_SOURCE[0]%/*}" ;;
    */*) GATE_DIR="$PWD/${BASH_SOURCE[0]%/*}" ;;
    *)   GATE_DIR="$PWD" ;;
esac

# stdin JSON에서 문자열 필드 하나를 꺼낸다(jq 비의존). dod-gate.sh의 같은 함수와 한 벌이다. 사본이 같은지는 tests/dod-gate.bats의 경계 테스트가 본다.
_json_str() {
    local re="\"$2\"[[:space:]]*:[[:space:]]*\"(([^\"\\\\]|\\\\.)*)\""
    [[ "$1" =~ $re ]] && printf '%s' "${BASH_REMATCH[1]}"
    return 0
}

IFS= read -r -d '' input || true

# 루프 가드. stop_hook_active는 따옴표 없는 boolean이라 _json_str 로는 읽히지 않는다.
[[ "$input" =~ \"stop_hook_active\"[[:space:]]*:[[:space:]]*true ]] && exit 0

# 1. 첫 줄이 보안 리뷰 제목인가. 값은 JSON 이스케이프된 채라 줄바꿈이 역슬래시 n 두 글자다.
#    매 턴 도는 훅이라 이 아래(트랜스크립트 읽기)는 제목이 맞을 때만 간다. 여기까지는 포크가 없다.
#    제목은 앞부분에만 있으므로 값의 앞 255자(bash 정규식의 반복 상한)만 꺼낸다. 답변 전체를
#    다루면 줄바꿈 없는 긴 답변에서 첫 줄 자르기가 길이의 제곱으로 느려진다(실측: 50KB 한 줄에 284ms).
shopt -s extglob nocasematch
re='"last_assistant_message"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.){0,255})'
[[ "$input" =~ $re ]] || exit 0
reply="${BASH_REMATCH[1]##*([[:space:]]|\\[nrt])}"
heading='^#{1,3}[[:space:]].*(security review|보안 리뷰)'
[[ "${reply%%\\n*}" =~ $heading ]] || exit 0

# 2. security-review를 마지막으로 시작한 쪽이 모델인가. 트랜스크립트를 못 읽으면 빈 값이라 통과한다.
#    api-request 줄은 API 요청 본문의 사본이라 지난 대화가 통째로 들어 있다. 순서를 흐리므로 뺀다.
tp="$(_json_str "$input" transcript_path)"
last="$(grep -F 'security-review' "$tp" 2>/dev/null | grep -v '^{"type":"api-request' | awk '
    index($0, "\"name\":\"Skill\",\"input\":{\"skill\":\"security-review\"") { k = "model"; next }
    index($0, "\"type\":\"user\"") && !index($0, "\"isMeta\":true") \
        && !index($0, "\"tool_use_id\"") && index($0, "/security-review") { k = "user" }
    END { print k }
')"
[ "$last" = "model" ] || exit 0

{
    echo "MangoLove 리뷰 답변 게이트: 보안 리뷰 보고서로 답변을 시작했습니다."
    echo "  security-review를 워크플로우 단계로 불렀다면 \"보고서만 출력\" 지시는 보고서 본문에만 적용됩니다."
    echo "  보고서는 이미 화면에 나갔으니 다시 쓰지 말고, 이어서 다음만 짧게 쓰세요."
    echo "  - 판정: 발견을 고칠지 기각할지(없으면 없다고)"
    echo "  - 아직 도는 리뷰나 작업이 있으면 그 상태"
    echo "  - 다음 단계: 이어서 무엇을 하는지, 사용자가 할 일이 있는지"
    echo "  다음부터는 이 내용을 답변 첫머리에 쓰고 보고서를 그 뒤에 두세요."
} >&2
rec="$GATE_DIR/efficacy-recorder.sh"
[ -f "$rec" ] && bash "$rec" record-block review-reply "report-only" 2>/dev/null
exit 2
