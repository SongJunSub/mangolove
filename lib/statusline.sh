#!/usr/bin/env bash
# ─────────────────────────────────────────────
# MangoLove: status line
# settings.json 의 statusLine 로 주입된다(claude --settings). stdin=JSON.
# MangoLove 세션 표시, 모델, 작업 폴더, context 사용률을 한 줄로 보여 준다.
# (model.display_name, workspace.current_dir, context_window.used_percentage 는 claude 가 준다.)
#
# 비용(API 가격 환산이라 구독 요금제에서는 실제 청구가 아니다), 방법론 전달 방식, 완료 검사
# 켜짐 표시, 85% 에서 /clear 를 권하던 안내는 뺐다. context 는 자동으로 압축되므로 용량을 아끼라는
# 안내는 소음이고, 나머지는 사용자가 읽고 할 일이 없는 값이었다.
# ─────────────────────────────────────────────
set -uo pipefail

# 스크립트를 -c 로 전달한다: 이렇게 해야 python 의 stdin 이 (heredoc 이 아니라) 파이프된 JSON 이 된다.
# python3 로 파싱해 중첩 필드/null 을 견고하게 처리한다. MangoLove 는 python3 를 요구한다.
_ML_SL_PY=$(cat <<'PY'
import sys, os, json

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

model = g("model.display_name")
if model:
    parts.append(str(model))

cwd = g("workspace.current_dir") or g("cwd") or ""
proj = os.path.basename(cwd.rstrip("/")) if cwd else ""
if proj:
    parts.append(f"{DIM}{proj}{R}")

used = g("context_window.used_percentage")
if isinstance(used, (int, float)):
    col = G if used < 60 else (Y if used < 85 else RED)
    parts.append(f"Context {col}{used:.0f}%{R}")
elif g("exceeds_200k_tokens") is True:
    parts.append(f"Context {RED}>200k{R}")
else:
    parts.append(f"{DIM}Context -{R}")

print(" | ".join(parts))
PY
)

exec python3 -c "$_ML_SL_PY"
