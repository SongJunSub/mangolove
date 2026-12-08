#!/usr/bin/env bats
# ─────────────────────────────────────────────
# MangoLove: DoD gate (Stop hook) 계약 테스트
# dod.sh 없음→allow / PASS→allow+제거 / FAIL→block(exit2) / 상한→backstop / 우회 / cwd 파싱
# + 소유권: 남의 세션이 남긴 dod.sh 로는 차단되지 않는다 (실측 사고 회귀)
# ─────────────────────────────────────────────

setup() {
    REPO="$BATS_TEST_DIRNAME/.."
    GATE="$REPO/lib/dod-gate.sh"
    PROJ="$(mktemp -d)"
    mkdir -p "$PROJ/.mangolove"
    # 게이트는 차단과 우회를 효능 원장(${MANGOLOVE_DIR:-~/.mangolove}/efficacy)에 남긴다. 격리하지
    # 않으면 테스트를 돌릴 때마다 개발자의 실제 원장에 기록이 쌓여 mangolove efficacy 수치가 부푼다.
    export MANGOLOVE_DIR="$PROJ.ml"
    # 게이트는 cwd 에 dod.sh 가 없으면 이 값(세션을 띄운 프로젝트 루트)에서 찾는다. 바깥 값이
    # 새어 들어오면 테스트가 개발자의 실제 프로젝트를 보게 되므로 지운다.
    unset CLAUDE_PROJECT_DIR
    JSON="{\"hook_event_name\":\"Stop\",\"cwd\":\"$PROJ\"}"
    export GATE JSON
}

teardown() {
    [ -n "${PROJ:-}" ] && rm -rf "$PROJ" "$PROJ.ml"
    [ -n "${SBOX:-}" ] && rm -rf "$SBOX" "$SBOX.state" "$SBOX.victim"
    return 0
}

run_gate() { printf '%s' "$JSON" | "$GATE"; }

# session_id 를 실은 Stop payload: 소유권 판정의 입력이다.
run_gate_as() {
    printf '{"hook_event_name":"Stop","session_id":"%s","cwd":"%s"}' "$1" "$PROJ" | "$GATE"
}

# 실패하는 DoD. 실행되면 마커를 남겨 "돌았는지"를 증거로 확인할 수 있게 한다.
# 인자로 준 메시지가 내용을 바꾸므로, 서로 다른 DoD 가 필요할 때도 이 헬퍼를 쓴다.
write_failing_dod() {
    printf '#!/usr/bin/env bash\ntouch "%s/ran"\necho "%s"\nexit 1\n' \
        "$PROJ" "${1:-빌드 실패: X}" > "$PROJ/.mangolove/dod.sh"
}

write_passing_dod() {
    printf '#!/usr/bin/env bash\ntouch "%s/ran"\nexit 0\n' "$PROJ" > "$PROJ/.mangolove/dod.sh"
}

# -s: 구분자가 없는 줄(옛 포맷)에서 2번째 필드를 물으면 전체 줄이 아니라 빈 값이어야 한다.
state_field() { cut -s -f"$1" "$PROJ/.mangolove/.dod-gate-attempts"; }

@test "dod-gate: no dod.sh → allow stop (exit 0)" {
    run run_gate
    [ "$status" -eq 0 ]
}

@test "dod-gate: passing dod.sh → allow (exit 0) and dod.sh consumed" {
    write_passing_dod
    run run_gate
    [ "$status" -eq 0 ]
    [ ! -f "$PROJ/.mangolove/dod.sh" ]
}

@test "dod-gate: failing dod.sh → block (exit 2), attempt recorded, failure shown" {
    write_failing_dod
    run run_gate
    [ "$status" -eq 2 ]
    [ "$(state_field 1)" = "1" ]
    [[ "$output" == *"빌드 실패: X"* ]]
    [[ "$output" == *"1/3"* ]]
    [ -f "$PROJ/.mangolove/dod.sh" ]   # 실패 시 dod.sh 유지(재검증)
}

@test "dod-gate: backstop: after MAX attempts, release gate (exit 0) and mark released" {
    write_failing_dod
    echo 3 > "$PROJ/.mangolove/.dod-gate-attempts"   # 옛 포맷: 해시가 없으므로 카운터를 이어받는다
    run run_gate
    [ "$status" -eq 0 ]
    [[ "$output" == *"게이트 해제"* ]]
    # 해제 후에도 dod.sh 는 근거로 남고, 상태는 released 로 표시된다.
    # (옛 동작처럼 카운터만 지우면 다음 턴에 0 으로 되돌아가 또 상한만큼 차단한다.)
    [ -f "$PROJ/.mangolove/dod.sh" ]
    [ "$(state_field 1)" = "released" ]
}

@test "dod-gate: MANGOLOVE_SKIP_DOD=1 bypasses a failing gate (audited)" {
    printf '#!/usr/bin/env bash\nexit 1\n' > "$PROJ/.mangolove/dod.sh"
    run bash -c 'printf "%s" "$JSON" | MANGOLOVE_SKIP_DOD=1 "$GATE"'
    [ "$status" -eq 0 ]
    [[ "$output" == *"MANGOLOVE_SKIP_DOD=1"* ]]
}

@test "dod-gate: locates dod.sh via stdin cwd, not the process pwd" {
    printf '#!/usr/bin/env bash\nexit 0\n' > "$PROJ/.mangolove/dod.sh"
    # 다른 디렉터리에서 실행하되 stdin cwd 는 PROJ → gate 가 PROJ 로 이동해 dod.sh 를 찾아 소비해야 한다.
    run bash -c 'cd / && printf "%s" "$JSON" | "$GATE"'
    [ "$status" -eq 0 ]
    [ ! -f "$PROJ/.mangolove/dod.sh" ]
}

# ── 소유권 ────────────────────────────────────────────────────
# 실측 사고 회귀: 조사만 한 세션이 다른 세션의 DoD 를 물려받아 차단됐고, 그 DoD 의 미충족
# 사유(남의 미커밋 변경)는 그 세션이 해결할 수 있는 것도 아니었다.

@test "dod-gate: 세션 A 가 남긴 dod.sh 로 세션 B 가 차단되지 않는다" {
    write_failing_dod "FAIL: 커밋되지 않은 변경 있음"

    run run_gate_as SESSION-A
    [ "$status" -eq 2 ]
    [ "$(state_field 3)" = "SESSION-A" ]

    run run_gate_as SESSION-B
    [ "$status" -eq 0 ]
    [[ "$output" == *"다른 세션(SESSION-A)"* ]]
}

@test "dod-gate: 비소유 세션은 남의 dod.sh 를 실행하지도 지우지도 않는다" {
    write_failing_dod
    run_gate_as SESSION-A || true
    rm -f "$PROJ/ran"
    local before; before="$(cat "$PROJ/.mangolove/.dod-gate-attempts")"

    run run_gate_as SESSION-B
    [ "$status" -eq 0 ]
    [ ! -f "$PROJ/ran" ]                       # 실행하지 않았다
    [ -f "$PROJ/.mangolove/dod.sh" ]           # 지우지 않았다 (소유자가 통과시킬 여지)
    [ "$(cat "$PROJ/.mangolove/.dod-gate-attempts")" = "$before" ]   # 카운터도 건드리지 않았다
}

@test "dod-gate: 소유자 세션은 계속 차단된다 (건너뛰기가 소유자에게 새지 않는다)" {
    write_failing_dod
    run_gate_as SESSION-A || true
    run_gate_as SESSION-B || true

    run run_gate_as SESSION-A
    [ "$status" -eq 2 ]
    [ "$(state_field 1)" = "2" ]
}

@test "dod-gate: dod.sh 내용이 바뀌면 새 소유자로 재기록된다" {
    write_failing_dod
    run_gate_as SESSION-A || true

    # 세션 B 가 자기 DoD 를 쓰면 그것은 B 의 DoD 다: 평가받아야 한다.
    write_failing_dod "B 의 실패"
    run run_gate_as SESSION-B
    [ "$status" -eq 2 ]
    [[ "$output" == *"B 의 실패"* ]]
    [ "$(state_field 3)" = "SESSION-B" ]
}

@test "dod-gate: 같은 세션이 DoD 를 갱신하는 정상 흐름은 막히지 않는다" {
    write_failing_dod
    run_gate_as SESSION-A || true

    write_passing_dod
    run run_gate_as SESSION-A
    [ "$status" -eq 0 ]
    [ ! -f "$PROJ/.mangolove/dod.sh" ]
    [ ! -f "$PROJ/.mangolove/.dod-gate-attempts" ]
}

@test "dod-gate: session_id 가 없는 payload 는 예전처럼 평가한다 (소유권 판정 불가)" {
    write_failing_dod
    run run_gate
    [ "$status" -eq 2 ]
    [ -f "$PROJ/ran" ]
    [ "$(state_field 3)" = "" ]
}

@test "dod-gate: 옛 포맷(정수만) 상태 파일과 호환된다" {
    write_failing_dod
    echo 1 > "$PROJ/.mangolove/.dod-gate-attempts"
    run run_gate_as SESSION-A
    [ "$status" -eq 2 ]
    [[ "$output" == *"2/3"* ]]      # 카운터를 이어받는다
    [ "$(state_field 3)" = "SESSION-A" ]
}

# ── 해제와 재무장 ─────────────────────────────────────────────
# released 상태는 손으로 만들지 않고 게이트를 실제로 돌려서 만든다: 상태 파일의 해시를
# 테스트가 직접 계산하면 게이트의 해시 구현(sha256sum/shasum/cksum)에 결합된다.
# MAX 를 낮추는 것은 호출자의 결정이라 헬퍼가 몰래 export 하지 않는다(그 값이 이후 단언에 샌다).
release_gate_as() {
    run_gate_as "$1" >/dev/null 2>&1 || true   # 1회 실패 → 시도 1/1
    run_gate_as "$1" >/dev/null 2>&1 || true   # 다음 턴 → 해제
}

@test "dod-gate: 해제된 DoD 는 같은 내용인 한 다시 차단하지 않고 실행되지도 않는다" {
    export MANGOLOVE_DOD_MAX_ATTEMPTS=1
    write_failing_dod
    release_gate_as SESSION-A
    [ "$(state_field 1)" = "released" ]
    rm -f "$PROJ/ran"

    run run_gate_as SESSION-A
    [ "$status" -eq 0 ]
    [ ! -f "$PROJ/ran" ]                       # 해제 뒤에는 재실행하지 않는다(빌드 재수행 방지)
    [ -f "$PROJ/.mangolove/dod.sh" ]           # 근거로 남는다
    [ "$(state_field 1)" = "released" ]
}

@test "dod-gate: 해제 후 새 DoD 를 쓰면 게이트가 재무장한다" {
    export MANGOLOVE_DOD_MAX_ATTEMPTS=1
    write_failing_dod
    release_gate_as SESSION-A

    write_failing_dod "새 DoD 실패"
    run run_gate_as SESSION-A
    [ "$status" -eq 2 ]
    [[ "$output" == *"1/1"* ]]
    [ "$(state_field 1)" = "1" ]
}

@test "dod-gate: 새 DoD 는 자기 몫의 시도 예산을 받는다 (앞선 DoD 의 실패를 물려받지 않는다)" {
    # 회귀: 카운터가 DoD 를 가리지 않던 때는, 2회 실패 뒤 접근을 바꿔 쓴 DoD 가 단 1회만
    # 평가받고 "3회 시도에도 미통과"로 해제됐다. 시도한 적 없는 DoD 에 대한 거짓 보고였다.
    write_failing_dod "DoD-1"
    run_gate_as SESSION-A || true
    run_gate_as SESSION-A || true
    [ "$(state_field 1)" = "2" ]

    write_failing_dod "DoD-2"
    run run_gate_as SESSION-A
    [ "$status" -eq 2 ]
    [[ "$output" == *"시도 1/3"* ]]
    [[ "$output" == *"누적 3/9"* ]]
}

@test "dod-gate: DoD 를 매 턴 새로 써도 누적 상한에서 반드시 끝난다" {
    # 시도 예산이 DoD 별이므로, 매 턴 내용을 바꾸면 개별 카운터는 영원히 1 이다.
    # 누적 상한이 없으면 backstop 이 영영 발화하지 않는다.
    export MANGOLOVE_DOD_MAX_ATTEMPTS=1     # 누적 상한 = 3
    local i out
    for i in 1 2 3; do
        write_failing_dod "DoD-$i"
        run run_gate_as SESSION-A
        [ "$status" -eq 2 ]
    done

    write_failing_dod "DoD-4"
    run run_gate_as SESSION-A
    [ "$status" -eq 0 ]
    [[ "$output" == *"게이트 해제"* ]]
    [[ "$output" == *"누적 3회"* ]]
}

# ── 경계: 두 게이트가 심는 무시 목록이 갈라지지 않는다 ────────────
@test "boundary: dod-gate 와 review-gate 가 심는 .mangolove/.gitignore 가 일치한다" {
    # 훅은 서로를 source 하지 않으므로 같은 함수가 두 벌 있다. 목록이 갈라지면 먼저 심은
    # 쪽이 이기고, 진 쪽의 일시 파일이 untracked 로 떠서 "커밋되지 않은 변경 없음" 류의
    # DoD 를 게이트 자신이 깨뜨린다(실제로 .review-skip 이 그랬다).
    local B; B="$(mktemp -d)"; mkdir -p "$B/.mangolove"

    write_failing_dod
    run_gate_as SESSION-A >/dev/null 2>&1 || true
    printf '{"hook_event_name":"PostToolUse","session_id":"S","cwd":"%s","tool_input":{"skill":"simplify"}}' "$B" \
        | bash "$REPO/lib/review-gate.sh" record >/dev/null 2>&1 || true

    run diff "$PROJ/.mangolove/.gitignore" "$B/.mangolove/.gitignore"
    rm -rf "$B"
    [ "$status" -eq 0 ]
}

# ── 홈 디렉터리 세션: ./.mangolove 가 MangoLove 설치본(그 자체로 git 저장소)이다 ──────
# 실측 사고: 게이트가 설치본의 **추적 파일** .gitignore 에 무시 줄을 덧붙였다. 설치본이
# "로컬 수정 있음"이 되어, .gitignore 를 바꾸는 업데이트의 git pull 이 거부됐고 자동 업데이트가
# 실패하면 그대로 종료하는 탓에 mangolove 가 아예 뜨지 않았다(스크래치 미러로 재현).

# cwd 의 ./.mangolove 가 저장소 루트인 프로젝트를 만든다. 추적되는 .gitignore 한 줄을 커밋해 둔다.
_repo_root_project() {
    SBOX="$(mktemp -d)"
    mkdir -p "$SBOX/.mangolove"
    git -C "$SBOX/.mangolove" init -q
    printf '*.swp\n' > "$SBOX/.mangolove/.gitignore"
    git -C "$SBOX/.mangolove" add .gitignore
    git -C "$SBOX/.mangolove" -c user.email=t@example.com -c user.name=t commit -q -m init
}

@test "seed: ./.mangolove 가 저장소 루트면 dod-gate 는 추적 파일 .gitignore 를 건드리지 않는다" {
    _repo_root_project
    printf '#!/usr/bin/env bash\nexit 1\n' > "$SBOX/.mangolove/dod.sh"
    printf '{"hook_event_name":"Stop","session_id":"S","cwd":"%s"}' "$SBOX" | "$GATE" >/dev/null 2>&1 || true

    run git -C "$SBOX/.mangolove" status --porcelain
    # 추적 파일은 그대로고, 게이트의 일시 파일은 로컬 전용 무시(.git/info/exclude)로 가려진다
    [ -z "$output" ]
}

@test "seed: ./.mangolove 가 저장소 루트면 review-gate 도 추적 파일 .gitignore 를 건드리지 않는다" {
    _repo_root_project
    printf '{"hook_event_name":"PostToolUse","session_id":"S","cwd":"%s","tool_input":{"skill":"simplify"}}' "$SBOX" \
        | bash "$REPO/lib/review-gate.sh" record >/dev/null 2>&1 || true

    run git -C "$SBOX/.mangolove" diff --quiet -- .gitignore
    local tracked_untouched="$status"
    # 저장소 루트 기준 경로로 심는다(작업 폴더가 곧 루트라 접두사가 없다)
    run grep -qx '/dod.sh' "$SBOX/.mangolove/.git/info/exclude"
    local seeded="$status"
    [ "$tracked_untouched" -eq 0 ]
    [ "$seeded" -eq 0 ]
    # git 이 아닌 폴더(홈)에서 돌린 세션은 리뷰 상태 파일도 작업 폴더에 쓴다. 이름을 하나씩 적지 않고
    # 묶어서 가리므로 임시 파일과 옛 버전이 남긴 파일까지 가려진다. 무관한 파일은 가리지 않는다.
    touch "$SBOX/.mangolove/.review-ledger" "$SBOX/.mangolove/.review-covered.tmp" \
          "$SBOX/.mangolove/.review-skip.used" "$SBOX/.mangolove/.review-ledger.base" \
          "$SBOX/.mangolove/unrelated"
    run git -C "$SBOX/.mangolove" status --porcelain
    [ "$output" = "?? unrelated" ]
}

# 두 사본을 맞추다가 review-gate 의 기준 디렉터리를 cwd 상대로 바꿔 버린 적이 있다. 마커는
# 워크트리 루트의 .mangolove 에 쓰이는데 무시 규칙은 cwd 의 .mangolove 를 찾아 심기지 않았다.
@test "seed: review-gate 는 하위 디렉터리에서 돌아도 워크트리 루트의 작업 폴더에 심는다" {
    SBOX="$(mktemp -d)"
    git -C "$SBOX" init -q
    git -C "$SBOX" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init
    mkdir -p "$SBOX/sub"
    ( cd "$SBOX/sub" && bash "$REPO/lib/review-gate.sh" skip "하위 디렉터리에서 남기는 근거" >/dev/null 2>&1 ) || true

    [ -f "$SBOX/.mangolove/.review-skip" ]
    grep -qx '.review-skip' "$SBOX/.mangolove/.gitignore"
    run git -C "$SBOX" status --porcelain
    [ -z "$output" ]
}

# 브랜치가 .mangolove/.gitignore 를 레포 밖을 가리키는 링크로 실어 올 수 있다. 따라가 쓰면
# 그 대상(설정 JSON 등)에 무시 줄이 덧붙어 깨진다.
@test "seed: .gitignore 가 심볼릭 링크면 따라가 쓰지 않는다" {
    local victim="$PROJ/victim.json"
    printf '{"keep":true}\n' > "$victim"
    ln -s "$victim" "$PROJ/.mangolove/.gitignore"
    write_failing_dod
    run_gate_as SESSION-A >/dev/null 2>&1 || true
    printf '{"hook_event_name":"PostToolUse","session_id":"S","cwd":"%s","tool_input":{"skill":"simplify"}}' "$PROJ" \
        | bash "$REPO/lib/review-gate.sh" record >/dev/null 2>&1 || true

    [ "$(cat "$victim")" = '{"keep":true}' ]
}

# 설치본 사고와 원인이 같은 일반형: 프로젝트가 .mangolove/.gitignore 를 버전관리하면 게이트가
# 그 추적 파일에 줄을 덧붙여 작업 트리를 더럽혔다("커밋되지 않은 변경 없음" DoD 를 스스로 깬다).
@test "seed: 프로젝트가 추적하는 .mangolove/.gitignore 에는 덧붙이지 않고 info/exclude 에 심는다" {
    SBOX="$(mktemp -d)"
    git -C "$SBOX" init -q
    mkdir -p "$SBOX/.mangolove"
    printf 'hooks/*.log\n' > "$SBOX/.mangolove/.gitignore"
    git -C "$SBOX" add .mangolove/.gitignore
    git -C "$SBOX" -c user.email=t@example.com -c user.name=t commit -q -m init
    printf '#!/usr/bin/env bash\nexit 1\n' > "$SBOX/.mangolove/dod.sh"
    printf '{"hook_event_name":"Stop","session_id":"S","cwd":"%s"}' "$SBOX" | "$GATE" >/dev/null 2>&1 || true

    grep -qx '/.mangolove/dod.sh' "$SBOX/.git/info/exclude"
    run git -C "$SBOX" status --porcelain
    [ -z "$output" ]
}

@test "boundary: 두 게이트의 _ml_seed_gitignore 가 바이트 동일하다" {
    local a b
    a="$(sed -n '/^_ml_seed_gitignore() {/,/^}/p' "$REPO/lib/dod-gate.sh")"
    b="$(sed -n '/^_ml_seed_gitignore() {/,/^}/p' "$REPO/lib/review-gate.sh")"
    [ -n "$a" ]
    [ "$a" = "$b" ]
}

@test "boundary: 이미 심어진 옛 .gitignore 에도 빠진 패턴이 채워진다" {
    # "없을 때만 생성"이던 옛 동작 탓에 기존 레포에는 .review-skip 이 빠져 있다.
    printf '.gitignore\ndod.sh\n.dod-gate-attempts\n' > "$PROJ/.mangolove/.gitignore"
    write_failing_dod
    run_gate_as SESSION-A >/dev/null 2>&1 || true

    grep -qx '.review-skip' "$PROJ/.mangolove/.gitignore"
    # 원장과 커버리지는 .git/ 아래로 옮겼으므로 여기 심지 않는다: 브랜치가 실어 올 수
    # 없는 자리라 무시 목록 자체가 필요 없다.
    run grep -qx '.review-ledger' "$PROJ/.mangolove/.gitignore"
    [ "$status" -eq 1 ]
    [ "$(grep -cx 'dod.sh' "$PROJ/.mangolove/.gitignore")" = "1" ]   # 중복 append 하지 않는다
}

@test "dod-gate: 누적 상한에 닿아도 새 DoD 를 쓰면 게이트가 되살아난다 (영구 사망 회귀)" {
    # 회귀: 누적치는 통과 경로에서만 지워지는데 해제 경로는 dod.sh 를 실행하지 않는다.
    # 되돌리는 규칙이 없으면 상한에 한 번 닿은 프로젝트에서 게이트가 영구히 죽어,
    # 이후 어떤 세션이 어떤 DoD 를 써도 검증 없이 통과한다.
    export MANGOLOVE_DOD_MAX_ATTEMPTS=1     # 누적 상한 = 3
    local i
    for i in 1 2 3; do
        write_failing_dod "DoD-$i"
        run_gate_as SESSION-A >/dev/null 2>&1 || true
    done
    write_failing_dod "DoD-4"
    run run_gate_as SESSION-A               # 누적 상한 → 해제
    [ "$status" -eq 0 ]
    rm -f "$PROJ/ran"

    write_failing_dod "DoD-5"               # 해제 뒤의 새 DoD 는 새 에피소드다
    run run_gate_as SESSION-B
    [ "$status" -eq 2 ]
    [ -f "$PROJ/ran" ]                      # 실제로 실행했다
    [[ "$output" == *"1/1"* ]]
}

@test "dod-gate: 소유권은 첫 실패가 아니라 첫 평가에 찍힌다" {
    # 실제 DoD 는 빌드/테스트라 몇 분씩 걸린다. 실행이 끝난 뒤에 찍으면 그 사이 발화한
    # 다른 세션이 같은 빌드를 한 번 더 돌리고 소유권까지 가져가, 정작 DoD 를 쓴 세션이
    # 자기 DoD 를 남의 것으로 보고 영영 건너뛴다.
    printf '#!/usr/bin/env bash\ncp "%s/.mangolove/.dod-gate-attempts" "%s/seen" 2>/dev/null\nexit 1\n' \
        "$PROJ" "$PROJ" > "$PROJ/.mangolove/dod.sh"
    run run_gate_as SESSION-A
    [ "$status" -eq 2 ]
    [ -f "$PROJ/seen" ]                                  # 실행 중에 상태가 이미 있었다
    [ "$(cut -s -f3 "$PROJ/seen")" = "SESSION-A" ]       # 그 상태의 소유자가 실행 세션이다
}

@test "dod-gate: 선행 0 이 붙은 MAX 값(08, 00)에도 게이트가 살아 있다" {
    # "08" 은 숫자 검사를 통과하고도 8진수로 읽혀 산술을 깨뜨렸다. 그러면 set -u 가 훅을
    # 죽여 게이트가 조용히 꺼진다. "00" 은 0 가드를 통과해 첫 턴부터 해제시켰다.
    write_failing_dod
    MANGOLOVE_DOD_MAX_ATTEMPTS=08 run run_gate_as SESSION-A
    [ "$status" -eq 2 ]
    [[ "$output" == *"1/8"* ]]

    rm -f "$PROJ/.mangolove/.dod-gate-attempts"
    MANGOLOVE_DOD_MAX_ATTEMPTS=00 run run_gate_as SESSION-A
    [ "$status" -eq 2 ]
    [[ "$output" == *"1/3"* ]]      # 기본값으로 되돌린다
}

@test "boundary: 개행으로 끝나지 않는 .gitignore 에 덧붙여도 마지막 줄이 깨지지 않는다" {
    printf '.gitignore\ndod.sh' > "$PROJ/.mangolove/.gitignore"   # 마지막 개행 없음
    write_failing_dod
    run_gate_as SESSION-A >/dev/null 2>&1 || true

    grep -qx 'dod.sh' "$PROJ/.mangolove/.gitignore"
    grep -qx '.dod-gate-attempts' "$PROJ/.mangolove/.gitignore"
    ! grep -q 'dod.sh.dod-gate-attempts' "$PROJ/.mangolove/.gitignore"
}

@test "dod-gate: 차단과 건너뜀이 효능 원장에 서로 다른 type 으로 남는다" {
    # 회귀: 스크립트 경로를 cd 뒤에 계산하면 상대 경로 호출에서 기록이 조용히 죽는다.
    local home; home="$(mktemp -d)"
    write_failing_dod
    MANGOLOVE_DIR="$home" run_gate_as SESSION-A >/dev/null 2>&1 || true   # 차단
    MANGOLOVE_DIR="$home" run_gate_as SESSION-B >/dev/null 2>&1 || true   # 소유권 건너뜀

    local lg="$home/efficacy/_no-git.jsonl"
    [ -f "$lg" ]
    grep -q '"type":"block","phase":"dod-gate","kind":"fail"' "$lg"
    grep -q '"type":"skip","phase":"dod-gate","kind":"foreign"' "$lg"
    rm -rf "$home"
}

# ── 실행 중인 서브에이전트가 있는 턴은 평가를 미룬다 ──
# 실측(CRS 세션 2026-10-12): 리뷰 서브에이전트의 결과를 기다리며 턴을 끝내려던 세션이 DoD 로
# 세 번 막혔고("작업 트리가 깨끗해야 통과"인데 커밋은 리뷰 결과를 받은 뒤라야 했다), 그 뒤로는
# 턴을 끝내지 않으려고 최대 9분 30초짜리 포그라운드 폴링을 20회(118분) 돌렸다.
# 아래 payload 는 Claude Code 2.1.296 에서 프로브 훅으로 받은 Stop 입력 그대로다(id 만 바꿨다).
run_gate_with() {   # $1 = background_tasks 배열 본문, $2 = last_assistant_message
    printf '{"session_id":"S-1","transcript_path":"/tmp/t.jsonl","cwd":"%s","prompt_id":"p-1","permission_mode":"auto","effort":{"level":"medium"},"hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"%s","background_tasks":[%s],"session_crons":[]}' \
        "$PROJ" "${2:-OK}" "$1" | "$GATE"
}
_bg_shell='{"id":"bapgqw5um","type":"shell","status":"running","description":"Sleep 60 seconds in background","command":"sleep 60"}'
_bg_agent='{"id":"ae20da554b5036ae5","type":"subagent","status":"running","description":"probe sleeper","agent_type":"general-purpose"}'

@test "dod-gate: 실행 중인 서브에이전트가 있으면 평가를 미룬다 (DoD 를 돌리지도 시도를 세지도 않는다)" {
    write_failing_dod
    run run_gate_with "$_bg_shell,$_bg_agent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"서브에이전트"* ]]
    [ ! -e "$PROJ/ran" ]                                # dod.sh 를 실행하지 않았다
    [ -f "$PROJ/.mangolove/dod.sh" ]                    # 지우지도 않았다
    [ "$(state_field 1)" = "0" ]                        # 시도 예산을 쓰지 않았다
}

@test "dod-gate: 평가를 미룬 세션이 그 DoD 의 소유자로 남는다 (기다리는 사이 다른 세션이 물려받지 않는다)" {
    # 미루면서 소유권을 찍지 않으면, 리뷰어를 기다리는 사이 같은 프로젝트의 다른 세션이 이 DoD 를
    # 제 것으로 찍고 평가해 막힌다(남의 DoD 에 인질). 원래 세션은 돌아와서 남의 것으로 보고 건너뛴다.
    write_failing_dod
    run_gate_with "$_bg_agent"                          # 세션 S-1: 미룸
    [ "$(state_field 3)" = "S-1" ]

    run run_gate_as SESSION-B                           # 다른 세션: 남의 DoD 라 건너뛴다
    [ "$status" -eq 0 ]
    [[ "$output" == *"다른 세션"* ]]
    [ ! -e "$PROJ/ran" ]

    run run_gate_as S-1                                 # 원래 세션이 돌아오면 평가한다
    [ "$status" -eq 2 ]
    [ -e "$PROJ/ran" ]
    [ "$(state_field 1)" = "1" ]
}

@test "dod-gate: 서브에이전트가 끝나면 그 턴에 평소대로 평가한다 (백그라운드 셸만 남아서는 미루지 않는다)" {
    # 셸은 개발 서버처럼 세션 내내 떠 있는 일이 흔하다. 그것으로 미루면 게이트가 꺼진다.
    write_failing_dod
    run_gate_with "$_bg_shell,$_bg_agent"
    run run_gate_with "$_bg_shell"
    [ "$status" -eq 2 ]
    [ -e "$PROJ/ran" ]
    [ "$(state_field 1)" = "1" ]
}

@test "dod-gate: 항목의 키 순서가 바뀌거나 새 키가 끼어도 실행 중인 서브에이전트를 알아본다" {
    # 순서 하나에 맞춰 읽으면 런타임이 키를 하나 더하는 날 조용히 예전 차단으로 돌아간다.
    local shape
    for shape in \
        '{"type":"subagent","id":"a1","status":"running","description":"r"}' \
        '{"id":"a1","name":"rev","type":"subagent","status":"running"}' \
        '{"id":"a1","status":"running","type":"subagent"}' \
        '{"id":"b1","type":"shell","status":"running","description":"a },{ b","command":"x"},{"id":"a1","type":"subagent","status":"running"}'
    do
        write_failing_dod
        run run_gate_with "$shape"
        [ "$status" -eq 0 ] || { echo "미루지 않음: $shape"; false; }
        [ ! -e "$PROJ/ran" ]
    done
}

@test "dod-gate: 문자열 값에 적힌 서브에이전트 표기로는 미뤄지지 않는다" {
    # 모델이 마지막 메시지나 셸 설명에 같은 글자를 적어 넣어도, JSON 문자열 안의 따옴표는
    # 역슬래시가 붙어 오므로 작업 항목이나 키로 읽히지 않아야 한다.
    local fake='{\"id\":\"x\",\"type\":\"subagent\",\"status\":\"running\"}' shape
    for shape in \
        '{"id":"b1","type":"shell","status":"running","description":"'"$fake"'","command":"echo '"$fake"'"}' \
        '{"id":"b1","type":"shell","status":"running","description":"type: subagent status: running"}' \
        '{"id":"b1","type":"shell","status":"running","description":"\"background_tasks\":['"$fake"']"}'
    do
        write_failing_dod
        rm -f "$PROJ/ran"
        run run_gate_with "$shape" "$fake \\\"background_tasks\\\":[$fake]"
        [ "$status" -eq 2 ] || { echo "미룸: $shape"; false; }
        [ -e "$PROJ/ran" ]
    done
}

@test "dod-gate: 끝난 서브에이전트 항목으로는 미뤄지지 않는다" {
    write_failing_dod
    run run_gate_with '{"id":"a1","type":"subagent","status":"completed","description":"리뷰","agent_type":"general-purpose"}'
    [ "$status" -eq 2 ]
}

@test "dod-gate: 미룬 턴은 효능 원장에 차단이 아니라 건너뜀으로 남는다" {
    write_failing_dod
    run_gate_with "$_bg_agent" >/dev/null 2>&1

    local lg="$MANGOLOVE_DIR/efficacy/_no-git.jsonl"
    grep -q '"type":"skip","phase":"dod-gate","kind":"pending-agents"' "$lg"
    ! grep -q '"type":"block"' "$lg"
}

@test "boundary: 게이트들의 _json_str 이 바이트 동일하다" {
    # 훅은 서로를 source 하지 않으므로 같은 함수가 게이트마다 한 벌씩 있다. 갈라지면 한쪽만
    # 고쳐진 채 남는다(.gitignore seed 가 실제로 그렇게 갈라졌다). 사본이 같은지는 테스트가 잡는다.
    # 사본을 가진 파일을 이름으로 적지 않고 찾는다: 게이트를 늘릴 때 이 목록을 잊지 않게 한다.
    local a b f n=0
    a="$(sed -n '/^_json_str() {/,/^}/p' "$REPO/lib/dod-gate.sh")"
    [ -n "$a" ]
    for f in $(grep -l '^_json_str() {' "$REPO"/lib/*.sh); do
        b="$(sed -n '/^_json_str() {/,/^}/p' "$f")"
        [ "$a" = "$b" ] || { echo "갈라짐: $f"; false; }
        n=$((n + 1))
    done
    [ "$n" -ge 3 ]
}

@test "boundary: _json_str 이 까다로운 JSON 에서도 값을 정확히 꺼낸다" {
    # grep 파이프라인을 bash 정규식으로 바꿨다(포크 5개 제거). 동등성을 고정한다.
    # shellcheck disable=SC1090
    _load_json_str() {
        eval "$(sed -n '/^_json_str() {/,/^}/p' "$REPO/lib/dod-gate.sh")"
    }
    _load_json_str

    [ "$(_json_str '{"a":"x\"y","cwd":"/p"}' cwd)" = "/p" ]        # 앞 필드의 이스케이프 따옴표
    [ "$(_json_str '{"cwd":"","session_id":"s"}' cwd)" = "" ]      # 빈 값
    [ "$(_json_str '{"a":"cwd","cwd":"/real"}' cwd)" = "/real" ]   # 키 이름이 값으로 먼저 등장
    [ "$(_json_str '{"cwd"  :   "/sp"}' cwd)" = "/sp" ]            # 콜론 주변 공백
    [ "$(_json_str '{"cwd":"/a\"b/c"}' cwd)" = '/a\"b/c' ]         # 값 안의 이스케이프 따옴표
    [ "$(_json_str '{"a":"b"}' cwd)" = "" ]                        # 키 없음
    [ "$(_json_str '{"cwd":"/first","cwd":"/second"}' cwd)" = "/first" ]   # 첫 번째를 취한다
}


# info/exclude 의 패턴은 글롭이다. 경로에 든 [ 같은 문자를 풀어 쓰지 않으면 패턴이 맞지 않아
# 일시 파일이 untracked 로 드러난다.
@test "seed: 경로에 글롭 문자가 있어도 info/exclude 패턴이 맞는다" {
    SBOX="$(mktemp -d)"
    git -C "$SBOX" init -q
    # [ 와 * 와 ? 를 모두 담은 폴더 이름
    local odd='apps/[web]*v?'
    mkdir -p "$SBOX/$odd/.mangolove"
    printf 'hooks/*.log\n' > "$SBOX/$odd/.mangolove/.gitignore"
    git -C "$SBOX" add -A
    git -C "$SBOX" -c user.email=t@example.com -c user.name=t commit -q -m init
    printf '#!/usr/bin/env bash\nexit 1\n' > "$SBOX/$odd/.mangolove/dod.sh"
    printf '{"hook_event_name":"Stop","session_id":"S","cwd":"%s"}' "$SBOX/$odd" | "$GATE" >/dev/null 2>&1 || true

    run git -C "$SBOX" status --porcelain
    [ -z "$output" ]
}

# ── 브랜치가 실어 온 것은 실행하지 않는다 ───────────────────────
# 이 훅은 dod.sh 를 그대로 실행한다. 적대적 브랜치를 checkout 한 사람이 임의 코드를 실행하게
# 되는 길을 막는 검사들이다. 재현된 구멍: .mangolove 를 추적 파일이 든 폴더로 가는 심볼릭
# 링크로 실어 오면 "추적되는 dod.sh" 검사가 링크 너머를 못 봐 그 스크립트가 실행됐다.

# 커밋 하나를 가진 레포를 만든다. SBOX 를 남긴다.
_git_project() {
    SBOX="$(mktemp -d)"
    git -C "$SBOX" init -q
    git -C "$SBOX" config user.email t@example.com
    git -C "$SBOX" config user.name t
    git -C "$SBOX" commit -q --allow-empty -m init
}

_run_gate_in() {
    printf '{"hook_event_name":"Stop","session_id":"S","cwd":"%s"}' "$1" | "$GATE"
}

# 실행되면 흔적(PWNED)을 남기는 스크립트를 $1 에 쓴다.
_write_marker_script() {
    printf '#!/usr/bin/env bash\ntouch "%s/PWNED"\nexit 0\n' "$SBOX" > "$1"
}

@test "위조: 추적된 dod.sh 는 실행하지 않고 상태도 남기지 않는다" {
    _git_project
    mkdir -p "$SBOX/.mangolove"
    _write_marker_script "$SBOX/.mangolove/dod.sh"
    git -C "$SBOX" add -f .mangolove/dod.sh
    git -C "$SBOX" commit -qm forged
    run _run_gate_in "$SBOX"
    [ "$status" -eq 0 ]
    [[ "$output" == *"추적되고 있습니다"* ]]
    # 처방은 파일을 지우는 것이다. 인덱스에서만 빼라고 하면 파일이 남아 다음 턴에 실행된다.
    [[ "$output" == *"지우세요: git rm -f ./.mangolove/dod.sh"* ]]
    [ ! -e "$SBOX/PWNED" ]
    [ -f "$SBOX/.mangolove/dod.sh" ]
    [ ! -e "$SBOX/.mangolove/.dod-gate-attempts" ]
}

# 안내대로 지운 뒤에는 그 자리에 세션이 쓴 DoD 가 다시 돌아야 한다. 디스크에서만 지우면 인덱스에
# 항목이 남아, 새로 쓴 DoD 까지 추적 파일로 보고 계속 거부한다.
@test "위조: 안내대로 지운 뒤에는 세션이 새로 쓴 DoD 를 실행한다" {
    _git_project
    mkdir -p "$SBOX/.mangolove"
    _write_marker_script "$SBOX/.mangolove/dod.sh"
    git -C "$SBOX" add -f .mangolove/dod.sh
    git -C "$SBOX" commit -qm forged
    git -C "$SBOX" rm -qf ./.mangolove/dod.sh
    mkdir -p "$SBOX/.mangolove"
    printf '#!/usr/bin/env bash\ntouch "%s/RAN"\nexit 0\n' "$SBOX" > "$SBOX/.mangolove/dod.sh"
    run _run_gate_in "$SBOX"
    [ "$status" -eq 0 ]
    [ -e "$SBOX/RAN" ]
    [ ! -e "$SBOX/PWNED" ]
}

# 재현된 구멍: macOS 기본 파일 시스템은 이름의 대소문자를 가리지 않고, 몇몇 유니코드 문자도 같은
# 글자로 접는다(긴 s 는 s 로). 그렇게 실어 온 파일은 dod.sh 로 열리는데 git 은 경로를 글자 그대로
# 비교해 모른다고 답했다. 대소문자를 가리는 파일 시스템에서는 애초에 dod.sh 로 열리지 않으므로
# "실행되지 않는다"는 어디서나 성립한다.
@test "위조: 이름만 달리 적어 실어 온 dod.sh 도 실행하지 않는다 (대소문자, 긴 s)" {
    local name
    for name in "DOD.sh" "dod.$(printf '\xc5\xbf')h"; do
        _git_project
        mkdir -p "$SBOX/.mangolove"
        _write_marker_script "$SBOX/.mangolove/$name"
        git -C "$SBOX" add -f .mangolove
        git -C "$SBOX" commit -qm forged
        run _run_gate_in "$SBOX"
        [ "$status" -eq 0 ]
        [ ! -e "$SBOX/PWNED" ] || { echo "executed: $name"; false; }
        # 이 파일 시스템이 그 이름을 dod.sh 로 연다면, 게이트는 왜 실행하지 않았는지 말해야 한다
        if [ -f "$SBOX/.mangolove/dod.sh" ]; then
            [[ "$output" == *"추적되고 있습니다"* ]] || { echo "silent: $name"; false; }
        fi
        rm -rf "$SBOX"
    done
}

@test "위조: 이름만 달리 적어 실어 온 폴더 링크(.Mangolove)도 따라가지 않는다" {
    _git_project
    mkdir -p "$SBOX.victim"
    _write_marker_script "$SBOX.victim/dod.sh"
    ln -s "../$(basename "$SBOX.victim")" "$SBOX/.Mangolove"
    git -C "$SBOX" add -A
    git -C "$SBOX" commit -qm "renamed link out of the repo"
    run _run_gate_in "$SBOX"
    [ "$status" -eq 0 ]
    [ ! -e "$SBOX/PWNED" ]
    [ ! -e "$SBOX.victim/.dod-gate-attempts" ]
    [ ! -e "$SBOX.victim/.gitignore" ]
}

# 재현된 구멍: git 은 훅을 부를 때 GIT_DIR 을 내보낸다(링크드 worktree 의 pre-push 등). 그 값이 남은
# 채 폴더를 옮겨 물으면 옮겨 간 자리가 작업 트리로 잡혀, 추적 파일을 모른다고 답했다.
@test "위조: GIT_DIR 이 내보내진 환경에서도 추적된 dod.sh 를 알아본다" {
    _git_project
    mkdir -p "$SBOX/.mangolove"
    _write_marker_script "$SBOX/.mangolove/dod.sh"
    git -C "$SBOX" add -f .mangolove/dod.sh
    git -C "$SBOX" commit -qm forged
    run env GIT_DIR="$SBOX/.git" bash -c \
        "printf '{\"hook_event_name\":\"Stop\",\"session_id\":\"S\",\"cwd\":\"%s\"}' '$SBOX' | '$GATE'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"추적되고 있습니다"* ]]
    [ ! -e "$SBOX/PWNED" ]
}

# 곁의 추적 파일 하나가 디스크에 없으면 ls 가 실패한다. 그 종료코드를 "추적 안 됨"으로 읽으면
# 작업 트리가 조금만 어질러져 있어도 위조본이 통과한다.
@test "위조: 곁의 추적 파일이 디스크에서 지워져 있어도 추적된 dod.sh 를 알아본다" {
    _git_project
    mkdir -p "$SBOX/.mangolove"
    _write_marker_script "$SBOX/.mangolove/dod.sh"
    echo keep > "$SBOX/.mangolove/notes"
    git -C "$SBOX" add -f .mangolove
    git -C "$SBOX" commit -qm forged
    rm "$SBOX/.mangolove/notes"
    run _run_gate_in "$SBOX"
    [ "$status" -eq 0 ]
    [[ "$output" == *"추적되고 있습니다"* ]]
    [ ! -e "$SBOX/PWNED" ]
}

@test "위조: 브랜치가 실어 온 폴더 링크 너머의 dod.sh 는 실행하지 않는다" {
    _git_project
    mkdir -p "$SBOX/payload"
    _write_marker_script "$SBOX/payload/dod.sh"
    ln -s payload "$SBOX/.mangolove"
    git -C "$SBOX" add -A
    git -C "$SBOX" commit -qm "forged behind a link"
    run _run_gate_in "$SBOX"
    [ "$status" -eq 0 ]
    [[ "$output" == *"심볼릭 링크"* ]]
    # 처방은 링크를 지우는 것이다. 인덱스에서만 빼라고 하면 링크가 남아 다음부터는 믿게 된다.
    [[ "$output" == *"지우세요: git rm -f .mangolove"* ]]
    [ ! -e "$SBOX/PWNED" ]
    # 링크 너머에 아무것도 쓰거나 지우지 않는다
    [ -f "$SBOX/payload/dod.sh" ]
    [ ! -e "$SBOX/payload/.dod-gate-attempts" ]
    run git -C "$SBOX" status --porcelain
    [ -z "$output" ]
}

@test "위조: 사용자가 만든 링크라도 그 너머의 dod.sh 가 추적 파일이면 실행하지 않는다" {
    _git_project
    mkdir -p "$SBOX/payload"
    _write_marker_script "$SBOX/payload/dod.sh"
    git -C "$SBOX" add -A
    git -C "$SBOX" commit -qm "tracked payload"
    ln -s payload "$SBOX/.mangolove"
    run _run_gate_in "$SBOX"
    [ "$status" -eq 0 ]
    [[ "$output" == *"추적되고 있습니다"* ]]
    [ ! -e "$SBOX/PWNED" ]
    [ -f "$SBOX/payload/dod.sh" ]
}

# 오탐 방지: 사용자가 일부러 링크해 둔 작업 폴더(dotfiles 로 관리하는 설치본 등)는 막지 않는다.
@test "링크: 사용자가 직접 링크해 둔 작업 폴더에서는 예전처럼 DoD 를 실행하고 소비한다" {
    _git_project
    mkdir -p "$SBOX.state"
    ln -s "$SBOX.state" "$SBOX/.mangolove"
    printf '#!/usr/bin/env bash\ntouch "%s/RAN"\nexit 0\n' "$SBOX" > "$SBOX.state/dod.sh"
    run _run_gate_in "$SBOX"
    [ "$status" -eq 0 ]
    [[ "$output" == *"통과"* ]]
    [ -e "$SBOX/RAN" ]
    [ ! -e "$SBOX.state/dod.sh" ]
}

# 오탐 방지: 같은 항목인지는 inode 로 가린다. 이름이나 경로가 겹친다는 이유만으로 세션이 쓴 DoD 를
# 위조본으로 몰지 않는다.
@test "링크: dod.sh 를 가리키는 추적 링크가 곁에 있어도 세션이 쓴 DoD 는 실행한다" {
    _git_project
    mkdir -p "$SBOX/.mangolove"
    ln -s dod.sh "$SBOX/.mangolove/decoy"
    git -C "$SBOX" add -f .mangolove/decoy
    git -C "$SBOX" commit -qm "decoy link"
    printf '#!/usr/bin/env bash\ntouch "%s/RAN"\nexit 0\n' "$SBOX" > "$SBOX/.mangolove/dod.sh"
    run _run_gate_in "$SBOX"
    [ "$status" -eq 0 ]
    [ -e "$SBOX/RAN" ]
}

# 예전에 추적하던 작업 폴더를 사용자가 링크로 바꾸면 인덱스에는 그 아래 경로가 남는다. 폴더 이름으로
# 물으면 그 경로들 때문에 "추적된다"는 답이 돌아와, 사용자의 링크를 실어 온 링크로 몰았다.
@test "링크: 추적하던 작업 폴더를 사용자가 링크로 바꿔도 실어 온 링크로 보지 않는다" {
    _git_project
    mkdir -p "$SBOX/.mangolove/hooks" "$SBOX.state"
    echo x > "$SBOX/.mangolove/hooks/check"
    git -C "$SBOX" add -f .mangolove
    git -C "$SBOX" commit -qm "tracked hooks"
    rm -rf "$SBOX/.mangolove"
    ln -s "$SBOX.state" "$SBOX/.mangolove"
    printf '#!/usr/bin/env bash\ntouch "%s/RAN"\nexit 0\n' "$SBOX" > "$SBOX.state/dod.sh"
    run _run_gate_in "$SBOX"
    [ "$status" -eq 0 ]
    [ -e "$SBOX/RAN" ]
}

@test "seed: 브랜치가 실어 온 폴더 링크 너머에는 무시 줄을 심지 않는다" {
    _git_project
    mkdir -p "$SBOX.victim"
    ln -s "../$(basename "$SBOX.victim")" "$SBOX/.mangolove"
    git -C "$SBOX" add -A
    git -C "$SBOX" commit -qm "link out of the repo"
    printf '{"hook_event_name":"PostToolUse","session_id":"S","cwd":"%s","tool_input":{"skill":"simplify"}}' "$SBOX" \
        | bash "$REPO/lib/review-gate.sh" record >/dev/null 2>&1 || true

    # 기록 자체는 돌았어야 한다. 훅이 중간에 죽어서 아무것도 안 쓴 것과 구분한다.
    grep -qx simplify "$SBOX/.git/mangolove/.review-ledger"
    [ -z "$(ls -A "$SBOX.victim")" ]
}

@test "boundary: 두 게이트의 위조 판정 함수가 바이트 동일하다" {
    local fn a b
    for fn in _ml_tracked _ml_state_dir_hijacked; do
        a="$(sed -n "/^${fn}() {/,/^}/p" "$REPO/lib/dod-gate.sh")"
        b="$(sed -n "/^${fn}() {/,/^}/p" "$REPO/lib/review-gate.sh")"
        [ -n "$a" ] || { echo "missing: $fn"; false; }
        [ "$a" = "$b" ] || { echo "diverged: $fn"; false; }
    done
}

# ── 작성자와 위치 ─────────────────────────────────────────────
# 실측 사고(CRS, 2026-11-20): 세션 A 가 셸의 현재 폴더를 메모리 폴더에 둔 채 dod.sh 를 프로젝트
# 루트에 절대 경로로 썼다. 게이트가 현재 폴더 기준으로만 찾아 A 는 자기 DoD 를 한 번도 평가하지
# 못했고, 두 시간 뒤 루트로 돌아온 무관한 세션 B 가 "처음 평가한 세션"으로 소유자가 되어 3번 막혔다.

# 트랜스크립트 한 줄. 실제 jsonl 의 tool_use 줄 모양을 따른다(명령은 JSON 이스케이프된 채 실린다).
_tx_tool() {   # $1 = 파일, $2 = 도구 이름, $3 = input JSON
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t","name":"%s","input":%s}]}}\n' \
        "$2" "$3" >> "$1"
}

# cwd, session_id, transcript_path 를 실은 Stop payload. CLAUDE_PROJECT_DIR 은 호출 쪽이 정한다.
run_gate_tx() {   # $1 = 세션, $2 = 트랜스크립트, $3 = cwd
    printf '{"hook_event_name":"Stop","session_id":"%s","transcript_path":"%s","cwd":"%s"}' \
        "$1" "$2" "${3:-$PROJ}" | "$GATE"
}

@test "작성자: 현재 폴더가 프로젝트 밖이어도 루트의 dod.sh 를 쓴 세션이 평가하고 소유한다 (실측 사고)" {
    local away tx="$PROJ.ml/a.jsonl"; away="$(mktemp -d)"; mkdir -p "$PROJ.ml"
    write_failing_dod "FAIL: 예약 상태"
    _tx_tool "$tx" Bash "{\"command\":\"cat > $PROJ/.mangolove/dod.sh <<'EOF'\\\\n#!/usr/bin/env bash\\\\nEOF\"}"

    CLAUDE_PROJECT_DIR="$PROJ" run run_gate_tx SESSION-A "$tx" "$away"
    rm -rf "$away"
    [ "$status" -eq 2 ]
    [ -f "$PROJ/ran" ]
    [ "$(state_field 3)" = "SESSION-A" ]
}

@test "작성자: 쓴 기록이 없는 세션은 처음 평가하더라도 소유하지도 실행하지도 않는다 (실측 사고)" {
    local tx="$PROJ.ml/b.jsonl"; mkdir -p "$PROJ.ml"
    write_failing_dod
    _tx_tool "$tx" Bash '{"command":"git status"}'

    CLAUDE_PROJECT_DIR="$PROJ" run run_gate_tx SESSION-B "$tx"
    [ "$status" -eq 0 ]
    [[ "$output" == *"쓴 기록이 없는"* ]]
    [ ! -e "$PROJ/ran" ]
    [ ! -e "$PROJ/.mangolove/.dod-gate-attempts" ]    # 소유권을 찍지 않아 작성자가 나중에 가져갈 수 있다
    [ -f "$PROJ/.mangolove/dod.sh" ]
}

@test "작성자: 남의 dod.sh 를 읽고 돌려 본 것은 쓴 기록으로 치지 않는다" {
    local tx="$PROJ.ml/b.jsonl"; mkdir -p "$PROJ.ml"
    write_failing_dod
    _tx_tool "$tx" Bash '{"command":"ls -la .mangolove/ 2>&1; cat .mangolove/dod.sh 2>&1 | head"}'
    _tx_tool "$tx" Bash '{"command":"zsh -x .mangolove/dod.sh 2>&1 | tail -8; echo \"exit=$?\""}'
    _tx_tool "$tx" Bash '{"command":"echo x > out.txt\\nbash .mangolove/dod.sh"}'
    _tx_tool "$tx" Read "{\"file_path\":\"$PROJ/.mangolove/dod.sh\"}"

    run run_gate_tx SESSION-B "$tx"
    [ "$status" -eq 0 ]
    [ ! -e "$PROJ/ran" ]
}

@test "작성자: Write, Edit, tee, mv 로 쓴 기록은 모두 작성으로 본다" {
    local tx="$PROJ.ml/w.jsonl" input; mkdir -p "$PROJ.ml"
    for input in \
        "Write|{\"file_path\":\"$PROJ/.mangolove/dod.sh\",\"content\":\"x\"}" \
        "Edit|{\"file_path\":\".mangolove/dod.sh\",\"old_string\":\"a\",\"new_string\":\"b\"}" \
        'Bash|{"command":"printf x | tee .mangolove/dod.sh >/dev/null"}' \
        'Bash|{"command":"mv /tmp/d.sh \"$P/.mangolove/dod.sh\""}'; do
        rm -f "$tx" "$PROJ/.mangolove/.dod-gate-attempts" "$PROJ/ran"
        write_failing_dod
        _tx_tool "$tx" "${input%%|*}" "${input#*|}"
        run run_gate_tx SESSION-A "$tx"
        [ "$status" -eq 2 ] || { echo "not author: $input"; false; }
    done
}

@test "작성자: 트랜스크립트를 읽을 수 없으면 예전처럼 처음 평가한 세션이 소유한다" {
    write_failing_dod
    run run_gate_tx SESSION-A "$PROJ.ml/none.jsonl"
    [ "$status" -eq 2 ]
    [ "$(state_field 3)" = "SESSION-A" ]
}

@test "위치: 현재 폴더에 dod.sh 가 있으면 프로젝트 루트보다 그것을 본다 (워크트리에서 쓴 DoD)" {
    local wt; wt="$(mktemp -d)"; mkdir -p "$wt/.mangolove"
    printf '#!/usr/bin/env bash\ntouch "%s/wt-ran"\nexit 0\n' "$PROJ" > "$wt/.mangolove/dod.sh"
    write_failing_dod
    CLAUDE_PROJECT_DIR="$PROJ" run run_gate_tx S "$PROJ.ml/none.jsonl" "$wt"
    rm -rf "$wt"
    [ "$status" -eq 0 ]
    [ -f "$PROJ/wt-ran" ]
    [ ! -e "$PROJ/ran" ]
}

# ── 실행 ─────────────────────────────────────────────────────

@test "실행: dod.sh 는 셔뱅에 적힌 인터프리터로 실행한다 (zsh 함수를 쓰는 DoD)" {
    printf '#!/usr/bin/env bash\ntouch "%s/interp-ran"\nexec bash "$@"\n' "$PROJ" > "$PROJ/interp"
    chmod +x "$PROJ/interp"
    printf '#!%s\nexit 0\n' "$PROJ/interp" > "$PROJ/.mangolove/dod.sh"
    run run_gate
    [ "$status" -eq 0 ]
    [ -f "$PROJ/interp-ran" ]
    [ ! -f "$PROJ/.mangolove/dod.sh" ]
}

@test "실행: 셔뱅의 인터프리터를 찾을 수 없으면 bash 로 실행한다" {
    printf '#!/nonexistent/zsh\ntouch "%s/ran"\nexit 0\n' "$PROJ" > "$PROJ/.mangolove/dod.sh"
    run run_gate
    [ "$status" -eq 0 ]
    [ -f "$PROJ/ran" ]
}

@test "실행: 출력 없이 실패하면 종료 코드와 함께 실패한 검사를 알 수 없다고 알린다" {
    printf '#!/usr/bin/env bash\nset -e\n[[ a == b ]]\n' > "$PROJ/.mangolove/dod.sh"
    run run_gate
    [ "$status" -eq 2 ]
    [[ "$output" == *"출력 없이 실패"* ]]
    [[ "$output" == *"종료 코드 1"* ]]
}

@test "작성자: 쓴 기록 뒤에 dod.sh 를 언급한 호출이 많아도(파이프 버퍼 초과) 작성으로 본다" {
    # set -o pipefail 아래에서 printf | grep -q 는 grep 이 먼저 끝나 printf 가 SIGPIPE 로 죽고,
    # 그 실패가 "쓴 기록 없음"으로 읽혔다. 실측: 후보 129KB 인 세션이 자기 DoD 를 남의 것으로 보고 건너뛰었다.
    local tx="$PROJ.ml/big.jsonl" pad i; mkdir -p "$PROJ.ml"
    write_failing_dod
    _tx_tool "$tx" Bash "{\"command\":\"cat > .mangolove/dod.sh <<'EOF'\\\\nexit 1\\\\nEOF\"}"
    pad="$(head -c 4000 /dev/zero | tr '\0' 'x')"
    for i in $(seq 1 60); do
        _tx_tool "$tx" Bash "{\"command\":\"bash .mangolove/dod.sh # $pad\"}"
    done
    _tx_tool "$tx" Write "{\"file_path\":\"$PROJ/.mangolove/dod.sh\",\"content\":\"$pad\"}"
    for i in $(seq 1 60); do
        _tx_tool "$tx" Read "{\"file_path\":\"$PROJ/.mangolove/dod.sh\",\"x\":\"$pad\"}"
    done

    run run_gate_tx SESSION-A "$tx"
    [ "$status" -eq 2 ]
    [ "$(state_field 3)" = "SESSION-A" ]
}
