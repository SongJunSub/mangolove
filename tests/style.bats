#!/usr/bin/env bats
# ─────────────────────────────────────────────
# MangoLove: 문장부호 규약을 코드로 강제한다
#
# 사용자 규약은 em dash 와 가운뎃점을 금지한다. 한국어 실무 문서에서 쓰지 않는
# 문장부호라 AI 가 쓴 티가 나기 때문이다. 그런데 이 규칙이 프롬프트에만 있고
# 코드에 없어서, 한 세션이 500줄 넘게 다시 만들어 놓았다. 사람이 손으로 훑는
# 방식은 더 나쁘다. 확장자 필터를 쓴 정리는 .gitignore, .shellcheckrc,
# config.sh.default, tests/test_helper.bash 의 15건을 통째로 놓쳤다.
#
# 그래서 어조가 아니라 게이트로 옮긴다(strict.md 의 「신뢰성 게이트」).
# git grep 은 추적 파일 전수를 훑고 바이너리를 알아서 건너뛴다. 확장자 목록을
# 손으로 관리하지 않는 것이 핵심이다. 그 목록이 바로 지난번 누락의 원인이었다.
# ─────────────────────────────────────────────

setup() {
    REPO="$BATS_TEST_DIRNAME/.."
    # 금지 문자를 이 파일에 리터럴로 적으면 검사가 자기 자신을 잡는다.
    # UTF-8 바이트로 만든다 (bash 3.2 에도 \u 없이 동작).
    EM_DASH="$(printf '\xe2\x80\x94')"      # U+2014
    MIDDOT="$(printf '\xc2\xb7')"           # U+00B7
    # 용어집(docs/glossary.md)이 쓰지 않기로 한 표기. 낱말은 리터럴로 적고
    # 이 파일과 용어집을 검사 대상에서 뺀다(AI 저작 표기 검사와 같은 방식).
    OLD_TERMS='워크플로우|디렉토리|메서드러지'
}

@test "style: em dash 가 추적 파일 어디에도 없다" {
    local hits
    hits="$(git -C "$REPO" grep -n -- "$EM_DASH" || true)"
    [ -z "$hits" ] || {
        echo "em dash 는 금지된 문장부호다. 문맥에 맞게 바꿔라."
        echo "  제목이나 라벨과 설명을 잇는 자리 -> ':'"
        echo "  산문 삽입구 -> 앞이 문장으로 끝나면 '.', 아니면 ','"
        echo "  범위 표기 -> '~'   목록 구분 -> '-'"
        echo "$hits"
        false
    }
}

@test "style: 가운뎃점이 추적 파일 어디에도 없다" {
    # 상태줄과 배너의 구분자까지 2026-12-04 에 바꿔 예외가 없다.
    local hits
    hits="$(git -C "$REPO" grep -n -- "$MIDDOT" || true)"
    [ -z "$hits" ] || {
        echo "가운뎃점은 금지된 문장부호다. 문맥에 맞게 바꿔라."
        echo "  대등한 나열 -> ','   한 덩어리 개념 -> '과'/'와'/'나'   택일이나 구분 -> '/'"
        echo "  이름표와 값 -> ':'   화면 칸 구분 -> '|'"
        echo "$hits"
        false
    }
}

@test "style: 용어집이 정한 표기만 쓴다 (워크플로, 디렉터리, 방법론)" {
    # 2026-12-08 에 같은 말이 두 가지로 적힌 것(110건 넘게)을 한 번에 바로잡았다.
    # 프롬프트 규칙으로만 두면 em dash 처럼 다시 자라므로 여기서 막는다.
    local hits rc=0
    hits="$(git -C "$REPO" grep -n -E -- "$OLD_TERMS" \
        -- ':(exclude)tests/style.bats' ':(exclude)docs/glossary.md')" || rc=$?
    # git grep 은 찾지 못하면 1 로 끝난다. 그 밖의 실패를 "없음"으로 삼키면 검사가 조용히 꺼진다.
    [ "$rc" -le 1 ] || { echo "git grep 실패 (종료 $rc)"; false; }
    [ -z "$hits" ] || {
        echo "용어집(docs/glossary.md) 4절의 표기를 써라. 쓰지 않을 표기: $OLD_TERMS"
        echo "$hits"
        false
    }
}

@test "style: commit-msg 훅이 존재하고 금지 문자를 잡는다" {
    # 테스트는 추적 파일만 볼 수 있다. 커밋 메시지는 파일이 아니라서
    # 구조적으로 못 잡으므로, 그 자리는 훅이 맡는다.
    local hook="$REPO/.githooks/commit-msg"
    [ -x "$hook" ]

    local tmp; tmp="$(mktemp -d)"
    printf 'fix: 정상 메시지\n\n본문도 정상이다.\n' > "$tmp/ok.txt"
    run bash "$hook" "$tmp/ok.txt"
    [ "$status" -eq 0 ]

    printf 'fix: 제목에 %s 가 있다\n' "$EM_DASH" > "$tmp/bad1.txt"
    run bash "$hook" "$tmp/bad1.txt"
    [ "$status" -ne 0 ]

    printf 'fix: 정상 제목\n\n본문에 보안%s성능 이 있다.\n' "$MIDDOT" > "$tmp/bad2.txt"
    run bash "$hook" "$tmp/bad2.txt"
    [ "$status" -ne 0 ]

    # 주석 줄(#)은 커밋에 들어가지 않으므로 검사하지 않는다.
    printf 'fix: 정상 제목\n\n# 안내문에 %s 가 있어도 통과\n' "$EM_DASH" > "$tmp/ok2.txt"
    run bash "$hook" "$tmp/ok2.txt"
    [ "$status" -eq 0 ]

    rm -rf "$tmp"
}

@test "style: commit-msg 훅이 원본 파일 기준 줄번호를 보고한다" {
    # 주석을 걷어낸 본문에 번호를 매기면 주석 수만큼 밀려, 편집기에서 엉뚱한 줄을 가리킨다.
    local hook="$REPO/.githooks/commit-msg"
    local tmp; tmp="$(mktemp -d)"

    printf '# 안내 1\n# 안내 2\nfix: 정상 제목\n\n본문에 %s 가 있다\n' "$EM_DASH" > "$tmp/m.txt"
    run bash "$hook" "$tmp/m.txt"
    [ "$status" -ne 0 ]
    [[ "$output" == *"5:"* ]]      # 실제 5번째 줄
    [[ "$output" != *"3:"* ]]      # 주석을 뺀 뒤 번호가 아니다

    rm -rf "$tmp"
}

@test "style: commit-msg 훅이 git commit -v 의 diff 를 검사하지 않는다" {
    # scissors 아래는 커밋 메시지가 아니라 git 이 붙인 diff 다. 거기 있는 금지 문자로
    # 커밋이 막히면, 코드에서 em dash 를 지우는 커밋이 바로 그 이유로 막힌다.
    local hook="$REPO/.githooks/commit-msg"
    local tmp; tmp="$(mktemp -d)"

    {
        printf 'fix: 메시지에는 금지 문자 없음\n\n'
        printf '# ------------------------ >8 ------------------------\n'
        printf '# Do not modify or remove the line above.\n'
        printf 'diff --git a/f.txt b/f.txt\n'
        printf '+삭제되는 %s 와 %s\n' "$EM_DASH" "$MIDDOT"
    } > "$tmp/v.txt"
    run bash "$hook" "$tmp/v.txt"
    [ "$status" -eq 0 ]

    rm -rf "$tmp"
}

@test "style: commit-msg 훅이 AI 저작 표기를 잡는다" {
    # 사용자 지침: 어떤 산출물에도 AI 가 작업했다는 표시를 남기지 않는다.
    # 하네스 기본 지침이 커밋 footer 에 공저자/세션 링크를 붙이라고 해도 따르지 않는다.
    local hook="$REPO/.githooks/commit-msg"
    local tmp; tmp="$(mktemp -d)"

    printf 'fix: 제목\n\nCo-Authored-By: Claude Opus 5 <noreply@anthropic.com>\n' > "$tmp/a.txt"
    run bash "$hook" "$tmp/a.txt"
    [ "$status" -ne 0 ]

    printf 'fix: 제목\n\nClaude-Session: https://example.invalid/s\n' > "$tmp/b.txt"
    run bash "$hook" "$tmp/b.txt"
    [ "$status" -ne 0 ]

    printf 'fix: 제목\n\n本문\n\nGenerated with Claude Code\n' > "$tmp/c.txt"
    run bash "$hook" "$tmp/c.txt"
    [ "$status" -ne 0 ]

    # 사람 공저자는 정상이다. 이걸 막으면 훅이 쓸모없어진다.
    printf 'fix: 제목\n\nCo-Authored-By: 홍길동 <hong@example.com>\n' > "$tmp/ok.txt"
    run bash "$hook" "$tmp/ok.txt"
    [ "$status" -eq 0 ]

    rm -rf "$tmp"
}

@test "style: 추적 파일에 AI 저작 표기가 없다" {
    # 트레일러 형태(줄 시작)와 생성 표기만 잡는다. 방법론 문서가 금지 규칙을
    # 설명하며 그 이름을 문장 중간에 인용하는 것은 저작 표기가 아니다.
    local hits
    hits="$(git -C "$REPO" grep -nE '^Co-Authored-By:|^Claude-Session:|Generated with .*Claude Code' \
            -- . ':(exclude)tests/style.bats' ':(exclude).githooks/commit-msg' || true)"
    [ -z "$hits" ] || {
        echo "AI 저작 표기가 남아 있다:"
        echo "$hits"
        false
    }
}

# ─────────────────────────────────────────────
# 실패할 수 없는 단언
#
# bats 는 set -e 로 실패를 잡는데, `!` 로 뒤집은 명령은 errexit 대상이 아니다. 테스트의 마지막
# 명령이 아니면 실패해도 그냥 지나가 테스트가 초록으로 남는다. 이 형태의 단언 13개가 몇 달 동안
# 아무것도 검사하지 않고 있었다. `run 명령` 뒤에 `[ "$status" -eq 1 ]` 로 받아야 한다.
# (`! 명령 || { ...; false; }` 는 실패가 전파되므로 괜찮다.)
# ─────────────────────────────────────────────
@test "tests: 마지막 줄이 아닌 '! 명령' 단언이 없다" {
    run awk '
        FNR == 1 { held = "" }
        /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
        {
            if (held != "" && $0 !~ /^}/) print held
            held = ""
            if ($0 ~ /^[[:space:]]+! / && $0 !~ /\|\|[[:space:]]*\{.*false;[[:space:]]*\}[[:space:]]*$/)
                held = FILENAME ":" FNR ": " $0
        }
    ' "$REPO"/tests/*.bats
    [ "$status" -eq 0 ]
    [ -z "$output" ] || { echo "$output"; false; }
}
