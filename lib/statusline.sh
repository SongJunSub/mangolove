#!/usr/bin/env bash
# ─────────────────────────────────────────────
# MangoLove: status line
# settings.json 의 statusLine 로 주입된다(claude --settings). stdin=JSON.
# MangoLove 세션 표시, 모델과 생각 깊이, 작업 폴더와 브랜치, context 사용률, PR 상태,
# 구독 사용 한도를 한 줄로 보여 준다. 브랜치만 git 에 묻고 나머지는 claude 가 stdin 으로 준다.
# 값이 없는 칸은 통째로 빠진다(PR 이 없을 때, API 키 사용자라 한도가 없을 때 등).
#
# 비용(API 가격 환산이라 구독 요금제에서는 실제 청구가 아니다), 방법론 전달 방식, 완료 검사
# 켜짐 표시, 85% 에서 /clear 를 권하던 안내는 뺐다. context 는 자동으로 압축되므로 용량을 아끼라는
# 안내는 소음이고, 나머지는 사용자가 읽고 할 일이 없는 값이었다.
# ─────────────────────────────────────────────
set -uo pipefail

# 스크립트를 -c 로 전달한다: 이렇게 해야 python 의 stdin 이 (heredoc 이 아니라) 파이프된 JSON 이 된다.
# python3 로 파싱해 중첩 필드/null 을 견고하게 처리한다. MangoLove 는 python3 를 요구한다.
_ML_SL_PY=$(cat <<'PY'
import sys, os, json, subprocess

O="\033[38;5;208m"; DIM="\033[2m"; G="\033[38;5;113m"; Y="\033[38;5;220m"; RED="\033[38;5;203m"; R="\033[0m"

try:
    d = json.load(sys.stdin)
except Exception:
    print(f"{O}MangoLove{R}")
    sys.exit(0)

def g(path, default=None):
    cur = d
    for k in path.split("."):
        if isinstance(cur, dict) and cur.get(k) is not None:
            cur = cur[k]
        else:
            return default
    return cur

parts = [f"{O}MangoLove{R}"]

def pct_color(v):
    return G if v < 60 else (Y if v < 85 else RED)

# 생각 깊이는 모델 바로 다음 칸이다. 모델이 effort 를 지원하지 않으면 claude 가 필드를 빼고 보낸다.
model = g("model.display_name")
if model:
    parts.append(str(model))
effort = g("effort.level")
if effort:
    parts.append({"xhigh": "XHigh"}.get(effort, str(effort).capitalize()))

# 폴더 이름만으로는 develop 인지 티켓 브랜치인지 모른다. 티켓 worktree 처럼 폴더와 브랜치가
# 같으면 겹치므로 하나만 쓴다. git 이 느리거나 실패하면 브랜치 없이 그린다(상태줄은 막히면 안 된다).
cwd = g("workspace.current_dir") or g("cwd") or ""
proj = os.path.basename(cwd.rstrip("/")) if cwd else ""
branch = ""
if cwd and os.path.isdir(cwd):
    try:
        branch = subprocess.run(["git", "-C", cwd, "branch", "--show-current"],
                                capture_output=True, text=True, timeout=1).stdout.strip()
    except Exception:
        branch = ""
if proj:
    place = proj if not branch or branch == proj else f"{proj} ({branch})"
    parts.append(f"{DIM}{place}{R}")

used = g("context_window.used_percentage")
if isinstance(used, (int, float)):
    parts.append(f"Context {pct_color(used)}{used:.0f}%{R}")
elif g("exceeds_200k_tokens") is True:
    parts.append(f"Context {RED}>200k{R}")
else:
    parts.append(f"{DIM}Context -{R}")

# 지금 브랜치에 열린 PR. claude 가 찾아 주고, 머지되거나 닫히면 필드가 사라진다.
pr_num = g("pr.number")
if isinstance(pr_num, int):
    label = f"MR !{pr_num}" if g("pr.kind") == "mr" else f"PR #{pr_num}"
    state = {"approved": (G, "승인됨"), "pending": (Y, "리뷰 대기"),
             "changes_requested": (RED, "수정 요청"), "draft": (DIM, "초안")}.get(g("pr.review_state"))
    parts.append(f"{label} {state[0]}{state[1]}{R}" if state else label)

# 구독 요금제(Pro, Max, Ultra)의 사용 한도. 차면 작업이 막히므로 미리 보인다. 창마다 따로 빠질 수 있다.
limits = []
for key, name in (("five_hour", "5시간"), ("seven_day", "주간")):
    v = g(f"rate_limits.{key}.used_percentage")
    if isinstance(v, (int, float)):
        limits.append(f"{name} {pct_color(v)}{v:.0f}%{R}")
if limits:
    parts.append("한도 " + " ".join(limits))

print(" | ".join(parts))
PY
)

exec python3 -c "$_ML_SL_PY"
