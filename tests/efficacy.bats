#!/usr/bin/env bats
# ─────────────────────────────────────────────
# MangoLove: Efficacy Ledger (Phase 2 / D5)
# 게이트 차단이 실시간 기록되고, report가 결정적 효능을 집계하는지 검증한다.
# ─────────────────────────────────────────────

load test_helper

setup() {
    setup_test_env
}

teardown() {
    teardown_test_env
}

REC() { echo "$MANGOLOVE_DIR/lib/efficacy-recorder.sh"; }

_git_repo() {
    local r="$TEST_DIR/$1"; mkdir -p "$r"
    git -C "$r" init -q
    echo seed > "$r/seed.txt"
    git -C "$r" -c user.email=t@t.com -c user.name=t add -A
    git -C "$r" -c user.email=t@t.com -c user.name=t commit -qm seed >/dev/null
    echo "$r"
}

@test "efficacy: record-block appends to the project ledger" {
    local r; r=$(_git_repo "eff-rec")
    cd "$r"
    bash "$(REC)" record-block gate secret
    bash "$(REC)" record-block guard "git push --force"
    [ -f "$MANGOLOVE_DIR/efficacy/eff-rec.jsonl" ]
    grep -q '"phase":"gate"' "$MANGOLOVE_DIR/efficacy/eff-rec.jsonl"
    grep -q '"kind":"secret"' "$MANGOLOVE_DIR/efficacy/eff-rec.jsonl"
    grep -q '"phase":"guard"' "$MANGOLOVE_DIR/efficacy/eff-rec.jsonl"
}

@test "efficacy: report aggregates blocks + impact distribution" {
    local r; r=$(_git_repo "eff-report")
    cd "$r"
    bash "$(REC)" record-block gate secret
    bash "$(REC)" record-block guard "rm -rf /"
    run bash "$(REC)" report
    [ "$status" -eq 0 ]
    [[ "$output" == *"방법론 효능"* ]]
    [[ "$output" == *"시크릿 커밋 차단"* ]]
    [[ "$output" == *"리스크 분포"* ]]
}

# 비가역 명령 가드는 없앴다. 과거 원장에 남은 그 차단은 기타 차단에 섞지 않고 따로 보이고,
# 그런 기록이 없는 원장에서는 그 줄 자체가 나오지 않는다.
@test "efficacy: 과거 가드 차단은 있을 때만 따로 보인다" {
    local r; r=$(_git_repo "eff-legacy-guard")
    cd "$r"
    bash "$(REC)" record-block gate secret
    run bash "$(REC)" report
    [[ "$output" != *"위험 명령 차단(과거)"* ]]
    bash "$(REC)" record-block guard "git push --force"
    run bash "$(REC)" report
    [[ "$output" == *"위험 명령 차단(과거):    1"* ]]
    [[ "$output" != *"기타 차단"* ]]
}

@test "efficacy: gate block is recorded (and gate still blocks)" {
    local r; r=$(_git_repo "eff-gate")
    cp "$MANGOLOVE_DIR/lib/quality-gate.sh" "$MANGOLOVE_DIR/lib/efficacy-recorder.sh" "$r/"
    printf '%s\n' 'GATE_LINT=block' 'LINT_CMD=false' 'GATE_TEST=off' 'GATE_SECRET=off' > "$r/gate.conf"
    cd "$r"
    run bash "$r/quality-gate.sh" precommit
    [ "$status" -eq 1 ]
    [ -f "$MANGOLOVE_DIR/efficacy/eff-gate.jsonl" ]
    grep -q '"phase":"gate"' "$MANGOLOVE_DIR/efficacy/eff-gate.jsonl"
    grep -q '"kind":"lint"' "$MANGOLOVE_DIR/efficacy/eff-gate.jsonl"
}

@test "efficacy: mangolove efficacy dispatches to a report" {
    cp "$BATS_TEST_DIRNAME/../bin/mangolove" "$MANGOLOVE_DIR/bin/mangolove"
    chmod +x "$MANGOLOVE_DIR/bin/mangolove"
    local r; r=$(_git_repo "eff-cli")
    cd "$r"
    run bash "$MANGOLOVE_DIR/bin/mangolove" efficacy
    [ "$status" -eq 0 ]
    [[ "$output" == *"방법론 효능"* ]]
}

# ── 적대적 리뷰 회귀 (실설치 배선, cwd, 게이트 비차단, invariant, JSON) ──

@test "efficacy: recorder failure never breaks the gate (exit codes preserved)" {
    local r; r=$(_git_repo "eff-gate-robust")
    cp "$MANGOLOVE_DIR/lib/quality-gate.sh" "$r/"
    printf '#!/usr/bin/env bash\nexit 99\n' > "$r/efficacy-recorder.sh"; chmod +x "$r/efficacy-recorder.sh"
    printf '%s\n' 'GATE_LINT=block' 'LINT_CMD=false' 'GATE_TEST=off' 'GATE_SECRET=off' > "$r/gate.conf"
    cd "$r"
    run bash "$r/quality-gate.sh" precommit
    [ "$status" -eq 1 ]
    run bash "$r/quality-gate.sh" pretooluse <<< "{\"tool_input\":{\"command\":\"git commit -m x\"},\"cwd\":\"$r\"}"
    [ "$status" -eq 2 ]
}

@test "efficacy: report bucket counts sum to total (no double-count)" {
    local r; r=$(_git_repo "eff-invariant")
    cd "$r"
    bash "$(REC)" record-block gate secret
    bash "$(REC)" record-block gate lint
    bash "$(REC)" record-block guard "rm -rf /"
    bash "$(REC)" record-block guard "git push --force"
    run bash "$(REC)" report
    [[ "$output" == *"총 4회"* ]]
    [[ "$output" != *"기타 차단"* ]]
}

@test "efficacy: record-block with special chars stays valid JSON" {
    command -v python3 >/dev/null 2>&1 || skip "needs python3"
    local r; r=$(_git_repo "eff-json")
    cd "$r"
    bash "$(REC)" record-block guard 'weird"quote\back'
    python3 -c "import json; [json.loads(l) for l in open('$MANGOLOVE_DIR/efficacy/eff-json.jsonl')]"
}

# ── under-triage (Phase 2 잔여): 선언 트랙 vs 코드 floor 갭, 분모=선언된 커밋만 ──

# 트레일러 포함 커밋 (현재 cwd 레포에 add+commit)
_commit_track() {
    local subject="$1" track="$2"
    git add -A
    git -c user.email=t@t.com -c user.name=t \
        commit -qm "$(printf '%s\n\nChange-Track: %s\n' "$subject" "$track")" >/dev/null
}

@test "efficacy: report shows under-triage rate over declared commits" {
    local r; r=$(_git_repo "eff-under")
    cd "$r"
    # auth 변경을 Small 로 선언 → under_triage (floor Large)
    mkdir -p src/security; printf '@Secured("ADMIN")\n' > src/security/S.kt
    _commit_track "sec" "Small"
    # trivial 을 Trivial 로 선언 → ok
    echo x > a.txt; _commit_track "tweak" "Trivial"
    run bash "$(REC)" report
    [ "$status" -eq 0 ]
    [[ "$output" == *"under-triage"* ]]
    # seed(미선언) + 2선언 → n=3, 분모는 선언된 2개만, under 1건
    [[ "$output" == *"3커밋 중 2건 선언"* ]]
    [[ "$output" == *"under-triage: 선언 2건 중 1건"* ]]
    # 선언은 자기보고임을 정직하게 표기
    [[ "$output" == *"자기보고"* ]]
}

@test "efficacy: report reports zero coverage when no Change-Track declared" {
    local r; r=$(_git_repo "eff-nocover")
    cd "$r"
    echo x > a.txt; git add -A
    git -c user.email=t@t.com -c user.name=t commit -qm "no trailer here" >/dev/null
    run bash "$(REC)" report
    [ "$status" -eq 0 ]
    [[ "$output" == *"coverage 0"* ]]
}

@test "efficacy: record-skip 은 별도 type 으로 적히고 차단 집계에 섞이지 않는다" {
    # 통과를 차단으로 세면 효능 수치가 부풀고, 그 수치로는 게이트가 느슨한지 알 수 없다.
    local r; r=$(_git_repo "eff-skip")
    cd "$r"
    bash "$(REC)" record-block gate secret
    bash "$(REC)" record-skip gate secret      # 같은 phase/kind 라도 버킷이 갈라져야 한다
    bash "$(REC)" record-skip dod-gate foreign

    local lg="$MANGOLOVE_DIR/efficacy/eff-skip.jsonl"
    [ "$(grep -c '"type":"block"' "$lg")" = "1" ]
    [ "$(grep -c '"type":"skip"' "$lg")" = "2" ]

    run bash "$(REC)" report
    [ "$status" -eq 0 ]
    [[ "$output" == *"시크릿 커밋 차단:        1"* ]]     # skip 이 더해지지 않았다
    [[ "$output" == *"총 1회 게이트/가드 차단"* ]]
    [[ "$output" == *"넘긴 것"* ]]
    [[ "$output" == *"dod-gate/foreign"* ]]
}

@test "efficacy: 넘긴 기록의 근거를 남기고 보고서에 최근 근거를 보여 준다" {
    local r; r=$(_git_repo "eff-note")
    cd "$r"
    # 따옴표, 역슬래시, 탭이 섞여도 한 줄짜리 유효한 JSON 이어야 한다.
    bash "$(REC)" record-skip review bypassed $'델타는 "테스트"뿐\\경로\t끝'
    bash "$(REC)" record-skip review delta       # 근거 없는 기록은 예전 형식 그대로다
    # 게이트는 근거를 바이트 수로 자른다. 한글 한 글자가 반쯤 잘려도 원장이 깨지면 안 된다.
    bash "$(REC)" record-skip review bypassed $'잘린 근거\xed\x95'

    local lg="$MANGOLOVE_DIR/efficacy/eff-note.jsonl"
    [ "$(wc -l < "$lg" | tr -d ' ')" = "3" ]
    grep -qF '"note":"잘린 근거"}' "$lg"
    grep -qF '"kind":"bypassed","note":"델타는 \"테스트\"뿐\\경로 끝"}' "$lg"
    grep -qF '"kind":"delta"}' "$lg"
    python3 -c 'import json,sys; [json.loads(l) for l in open(sys.argv[1])]' "$lg"

    run bash "$(REC)" report
    [ "$status" -eq 0 ]
    [[ "$output" == *"review/bypassed"* ]]       # 집계는 근거와 무관하게 phase/kind 로 묶인다
    [[ "$output" == *"최근 우회 근거"* ]]
    [[ "$output" == *'델타는 "테스트"뿐'* ]]
}

@test "efficacy: 넘긴 기록이 없으면 그 섹션은 '기록 없음' 이다" {
    local r; r=$(_git_repo "eff-noskip")
    cd "$r"
    bash "$(REC)" record-block gate secret
    run bash "$(REC)" report
    [ "$status" -eq 0 ]
    [[ "$output" == *"넘긴 것"* ]]
    [[ "$output" == *"기록 없음"* ]]
}

@test "efficacy: 리뷰 답변 게이트의 차단은 기타 차단에 섞지 않고 따로 센다" {
    # 기타에 섞이면 이 게이트가 얼마나 자주 막는지(오탐이 늘었는지) 볼 수 없다.
    local r; r=$(_git_repo "eff-rr")
    cd "$r"
    bash "$(REC)" record-block review-reply report-only
    bash "$(REC)" record-block review missing
    run bash "$(REC)" report
    [ "$status" -eq 0 ]
    [[ "$output" == *"보고서만 남긴 답변 차단: 1"* ]]
    [[ "$output" == *"리뷰 미실행 push 차단:   1"* ]]   # review 패턴이 review-reply를 세지 않는다
    [[ "$output" != *"기타 차단"* ]]
    [[ "$output" == *"총 2회"* ]]
}
