# MangoLove

> **이름의 유래**
>
> 제가 키우는 두 마리 진돗개, 망고(Mango)와 사랑이(Love)의 이름에서 따왔습니다.

**Claude Code를 제대로 쓰는 방법.** `claude` 대신 `mangolove`를 실행하면 모든 세션에 위험도 기반 품질 방법론과 결정적 안전망이 함께 따라옵니다.

MangoLove는 Claude Code를 감쌉니다. 4-track 방법론을 시스템 프롬프트로 주입하고, 시크릿 커밋을 실행 전에 차단하며, 실제로 무엇을 잡았는지 측정합니다. 그래서 품질이 *희망*이 아니라 *기본값이자 숫자*가 됩니다.

## 하네스 위에 얹는 하네스

모델을 감싸 실제로 일하게 만드는 실행 골격을 **하네스**라고 합니다. 루프, 도구, 상태, 대화 이력, 장기 기억, 도메인 지식, 컨텍스트, 권한, 상한, 관측이 그 구성 요소입니다. Claude Code는 그 자체로 하네스이고, MangoLove는 그 위에 얹는 하네스 계층입니다. 새 도구는 더하지 않습니다.

| 구성 요소 | MangoLove가 더하는 것 |
|---|---|
| 도메인 지식 | 방법론(시스템 프롬프트), 필요할 때만 읽히는 스킬 |
| 권한 | 커밋 게이트, 리뷰 게이트: 코드가 종료 코드로 커밋과 push를 막습니다 |
| 루프와 상한 | DoD 게이트: 완료 기준 스크립트가 통과해야 턴이 끝나고, 시도 횟수에 상한이 있습니다 |
| 상태 | `.progress.md`, 완료 기준 스크립트, 리뷰 원장 |
| 관측 | `mangolove efficacy`, `cost`, `eval`, 상태줄 |

다음 순서를 코드가 정할 수 있는 일(트랙 계산, 리뷰 실행 여부, 완료 기준 통과)은 게이트가 맡고, 변경의 의미와 설계 판단만 모델이 맡습니다. 처음 보는 용어는 [용어집](docs/glossary.md)에 있습니다.

## `claude` vs `mangolove`

인자 없이 **`mangolove`**를 실행하면, 내부적으로 같은 `claude`지만, 방법론과 안전 게이트가 이미 연결된(`claude --settings`로 시작 시 주입) 대화형 세션이 뜹니다. 프로젝트에 설정 파일을 깔거나 스캐폴딩하는 단계는 없습니다. **그냥 `mangolove`를 실행하면 됩니다.**

| | `claude` (맨) | `mangolove` (bare, 대화형) |
|---|---|---|
| **방법론** | 없음: 프롬프트에 전적으로 의존 | `strict.md`(4-track Change Impact Score)에서 생성한 린 코어를 시스템 프롬프트로 주입 + 무거운 절차는 온디맨드 스킬 |
| **시크릿 커밋** | 미검사 | 커밋 시점에 시크릿 스캔 게이트로 **차단** |
| **작업 분류** | 없음 | **Trivial / Small / Medium / Large** 자동 분류, 비례 워크플로 |
| **코드 리뷰** | 요청해야 수행 | Large 트랙에서 서로 다른 방법으로 찾고(find) 따로 반증하는(verify) 멀티에이전트 리뷰 |
| **리뷰 누락** | 알 수 없음 | Medium 이상 변경에서 필수 리뷰 미실행이면 **push 차단**(PreToolUse 훅 + `.githooks/pre-push`). 로컬 커밋은 막지 않습니다 |
| **품질 측정** | 측정 안 됨 | `mangolove efficacy`(게이트가 막은 것 + 넘긴 것 + 트랙 과소 판정), `mangolove eval`(결정적 부품 점수) |
| **오버헤드** | 0 | 훅 몇 개 + 크고 위험한 변경에 더 무거운 절차(사소한 작업은 가볍게 유지) |

**`claude`**는 의견도 오버헤드도 0인 즉석 탐색에, **`mangolove`**는 안전망, 일관된 절차, 측정 가능한 품질이 중요한 실제 프로젝트 작업에 쓰세요.

> **리뷰 게이트의 경계**: 게이트는 `git push` 에서 발화하고(`gh pr create` 는 내용을 올리지 않으므로 보지 않습니다), 판정 범위는 **이 push 로 원격에 처음 가는 커밋이 더하는 변경**입니다(`<rev> --not --remotes` 의 경계 기준). 기준 브랜치를 추정하지 않으므로 develop 이나 통합 브랜치에서 딴 작업에 남의 커밋이 섞이지 않고, rebase 뒤 force push 도 새 커밋만 봅니다. 원격 브랜치를 머지해 온 내용은 빠지고, 원격에 없는 브랜치를 머지하면 그 내용은 범위에 남습니다. `git -C <경로>`, `cd <경로> &&`, 서브셸, `sh -c`, 변수에 담은 경로로 다른 레포를 올리면 세션 위치가 아니라 그 레포를 판정하고, 한 리뷰 호출이 여러 작업 트리를 짚으면 각 트리에 기록합니다. 터미널에서 직접 push 하는 경로는 `.githooks/pre-push` 가 같은 판정을 재사용해 막습니다(레포당 1회 `git config core.hooksPath .githooks`).
>
> 커버리지는 스킬 호출의 `args` 로 범위를 좁히고, 신호를 세 층으로 봅니다. **원격 PR 을 가리키는 확정 신호**(PR 번호와 링크, `#번호`, 값을 품은 `--옵션`)가 있으면 그 호출은 어떤 트리도 커버하지 않습니다. **다른 대상 신호**(이 트리의 기준이 아닌 브랜치나 태그, 다른 git 작업 트리 안의 경로, `PR`/`MR` 낱말과 숫자의 조합)는 이 트리를 짚은 경로나 지시어("이 워크트리", "현재 브랜치" 등)가 없을 때만 커버를 막습니다. "origin/develop 대비" 처럼 이 트리의 기준 ref(HEAD, 현재 브랜치, upstream, 딴 지점, 조상)를 적은 것은 신호가 아닙니다. 이 트리의 실재하는 경로를 짚었으면 그 경로만 커버하고, 다른 작업 트리 경로는 그 트리에 따로 기록합니다. 경로에 붙은 괄호와 조사는 떼되 짚은 것보다 넓게(부모 디렉터리로) 인정하지 않습니다. 그 밖의 낱말(강도 지정, 산문)은 무시하고, 가리키는 것이 없으면 스킬 기본 범위대로 전체를 커버합니다.
>
> 한때 "모르는 토큰이 하나라도 있으면 아무 것도 인정하지 않는다"로 두었으나 실측이 뒤집었습니다. 실사용 args 35종 중 33종(94%)이 커버리지 0 이 됐습니다. 에이전트는 리뷰 스킬을 산문으로 부릅니다(`modules/.../X.sql 의 직전 커밋 변경분만`). 실재하는 경로를 짚었는데도 조사 하나 때문에 통째로 무효가 되어, 게이트가 충족 불가능해지고 모든 차단이 사용자 호출로 끝났습니다.
>
> 남는 한계를 분명히 적습니다. `lib 는 빼고` 같은 **부정문의 경로는 커버 대상으로 읽힙니다**. 로컬에 없는 브랜치 이름은 산문 낱말과 형태가 같아 구별되지 않습니다. 산문의 의미를 해석하지 않는 한 못 막습니다. 다만 그 과대 인정은 **짚은 경로로 제한**되고 범위의 나머지는 미검토로 남습니다.
>
> 차단 뒤의 우회는 **강제가 아니라 자기 인증**입니다. 근거 문자열을 아무도 검증하지 않고, 방금 그 코드를 쓴 에이전트가 자기 diff 를 사소하다고 판정합니다. 잊고 지나가는 것은 막지만 의도적 생략은 막지 못합니다. 대신 근거가 `mangolove efficacy` 에 남아 나중에 읽을 수 있습니다.
>
> 리뷰 게이트는 품질 장치이지 보안 경계가 아닙니다. 자유 서술로 호출한 리뷰가 실제로 어느 파일까지 읽었는지는 훅이 알 수 없으므로, 그 경우 커버리지는 여전히 넓게(느슨하게) 잡힙니다. `git push --no-verify` 는 pre-push 훅을 건너뜁니다(에이전트 경로인 PreToolUse 는 git 훅이 아니라 영향받지 않습니다). 리뷰 원장(어떤 리뷰 스킬이 어느 판본을 봤는지 남기는 기록)은 `PostToolUse(Skill)` 훅이 남기므로 "정말 스킬이 실행됐는가"는 결정적이지만, "그 스킬이 실제로 리뷰를 했는가"까지는 보장하지 않습니다. 프로젝트에 `simplify` 라는 이름의 빈 스킬을 두면 게이트는 통과합니다. 의도적 우회를 막는 장치가 아니라, 잊고 지나가는 것을 막는 장치입니다. 명시적 우회는 `MANGOLOVE_SKIP_REVIEW=1` 로 감사 가능하게 남기세요.

> **정직한 경계**: 방법론은 *프롬프트*로 주입됩니다. 즉 모델에게 따르라고 *요청*하는 것입니다. **게이트는 결정적**(exit code로 실제 차단)이지만, 산문 규율은 확률적으로 지켜집니다. force-push나 파괴적 삭제 같은 위험 명령은 MangoLove가 따로 막지 않고 Claude Code 자체의 권한 검사에 맡깁니다. MangoLove는 그 규율을 기본값으로 만들고 단단한 결정적 안전망을 더하는 것이지, 모델을 무오류로 만들지는 않습니다. 실제로 무엇이 측정되고 무엇이 안 되는지는 `mangolove eval` 참조.

## Strict Mode: 위험도 기반 품질 워크플로

모든 작업이 **Change Impact Score**로 4개 트랙(**Trivial / Small / Medium / Large**)으로 자동 분류되고, 트랙별로 비례하는 워크플로가 적용됩니다. 방법론의 단일 출처는 [`methodology/strict.md`](methodology/strict.md)이며 **런타임에 시스템 프롬프트로 주입**됩니다(`CLAUDE.md`에 복제하지 않으므로 낡지 않음).

네 트랙은 위험도에 비례해 절차를 키웁니다. 무거운 트랙은 가벼운 단계를 **건너뛰지 않고 추가**합니다:

| 트랙 | 언제 | 워크플로 |
|---|---|---|
| **Trivial** | 오타, 설정값, 로그 레벨 | 구현 → 빌드/린트 → 보고 |
| **Small** | 필드 추가, 검증 보강, 버그 수정 | 분석 → 구현 → 셀프 리뷰 → 빌드/린트/테스트 → 보고 |
| **Medium** | 새 비즈니스 로직, API 수정, 서비스 연동 | + Spec → 승인 → `/simplify` + `/code-review` |
| **Large** | 신규 API, DB 스키마, 인증 변경, 대규모 리팩토링 | + 적대적 Spec 리뷰 → Product/Engineering 리뷰 → `/security-review` → 3인 탈상관 리뷰 |

트랙별 **필수 리뷰**는 [`methodology/strict.md`](methodology/strict.md)의 「트랙별 필수 리뷰」 표가 단일 출처이고, [`lib/review-gate.sh`](lib/review-gate.sh)가 같은 표를 push 경계에서 코드로 강제합니다(아래 안전 게이트). 커밋은 막지 않습니다: 리뷰가 의미를 갖는 단위는 작업이 머신을 떠나는 시점입니다. 트랙 판정도 모델의 암산이 아니라 `mangolove impact`가 계산한 `track_floor`를 씁니다. 산술은 코드가, 의미론은 모델이 맡습니다.

트랙은 파일 수 + 신호로 계산되고, [`lib/impact-score.sh`](lib/impact-score.sh)의 결정적 floor가 점수와 무관하게 **승격 트리거**를 강제합니다. DB 스키마 변경은 최소 **Medium**, 외부 API 연동은 최소 **Medium**, 인증 변경은 최소 **Large**. (`mangolove impact`로 임의 변경의 계산된 트랙 확인.)

### 멀티에이전트 리뷰 (Medium & Large): find → verify

리뷰는 이슈를 *찾기만* 하지 않습니다. 각 발견은 수정 대상이 되기 전에 **적대적으로 검증**됩니다:

- **탈상관 렌즈**: 리뷰어를 도메인(보안 / 성능 / 비즈니스 로직)만이 아니라 *방법*(정독 / 적대적 반증 / 반례 생성)으로도 나눕니다. 같은 모델, 같은 프레임은 같은 맹점을 공유하기 때문.
- **find → verify**: 각 Critical/Major 발견은 별도 에이전트가 반증(기본값 refuted)을 시도해 살아남은 것만 수정 대상이 되고, 고위험 변경은 다수결 검증을 씁니다. 정밀도가 올라, 그럴듯하나 틀린 발견이 불필요한 수정을 유발하지 않습니다.
- 신뢰의 근거는 **검증을 통과한 발견**이지 "N명이 동의함"이 아닙니다(상관된 동의는 독립 검증이 아님).
- **모델도 섞습니다**: 반증/반례는 추론 깊이가 결과를 좌우해 opus, 정독과 검증자는 sonnet 입니다. 같은 모델 셋은 방법만 다를 뿐 모델 편향을 공유하므로, 모델 축의 혼합은 비용 절감인 동시에 두 번째 탈상관 축입니다. 배치는 `tests/methodology-split.bats` 가 고정하고, 각 에이전트 파일에 근거와 **알려진 갭**(정밀도 영향 미측정)을 남겨 뒀습니다.

### 완료 보고
무엇이 바뀌었는지, 빌드/린트/테스트 결과(산출물 경로 포함), Medium/Large는 **확정 vs 반증** 발견까지 보고합니다. 목표는 자동 코드 리뷰(Gemini, CodeRabbit 등)를 첫 제출에 통과하되(*왜 믿을 수 있는지의 근거와 함께*) "PASS"만 보고하지 않는 것입니다.

### 방법론 전달: split / monolith
방법론의 단일 출처는 [`methodology/strict.md`](methodology/strict.md)입니다. 전달 방식은 두 가지:

- **`split`** (기본): 린 [`methodology/core.md`](methodology/core.md)만 주입하고, 무거운 절차(Spec 템플릿, Large 리뷰, CI/CD, worktree)는 `cc-plugin` 네이티브 스킬로 **온디맨드 로드**(`--plugin-dir`, mangolove 세션 한정 → bare `claude`는 0 오버헤드). 안전 절차(dry-run, 메모리, 경계면)와 트랙 판정은 코어에 상주. 상시 주입 부피 **36% 감소**(69,659 → 44,315 문자).
- **`monolith`**: strict.md 전체를 시스템 프롬프트로 주입.

split 이 기본인 이유는 토큰 절감만이 아닙니다. 상시 주입이 길수록 개별 지시의 효력이 희석되고, 실제로 관측된 실패("Medium 트랙인데 리뷰를 돌리지 않았습니다")의 배경 원인이 그것입니다. `core.md`/스킬은 [`lib/gen-methodology.sh`](lib/gen-methodology.sh)가 strict.md에서 생성하며(손 편집 금지), `tests/methodology-split.bats`가 재생성 일치와 커버리지를 강제합니다. 되돌리기: `MANGOLOVE_METHODOLOGY_MODE=monolith`.

## 전체 기능

### 비용 추적
```bash
mangolove cost                # 이번 주 토큰 사용량, 비용
mangolove cost today          # 오늘
mangolove cost month          # 이번 달
mangolove cost all            # 전체 기간
mangolove cost sessions       # 세션별 비용 집중도 (어느 세션이 태웠나)
```

`cost` 는 프로젝트별로 합산하므로 **세션 하나가 얼마나 컸는지가 구조적으로 안 보입니다.**
`cost sessions` 는 세션 단위로 비용, 턴, cache read, peak context 를 내고 집중도를 함께 보여줍니다.
이 머신의 실측은 상위 10세션이 총비용의 64%, 턴 300+ 인 45세션이 95% 였고 상위 세션의 peak
context 는 전부 1M 천장이었습니다. 캐시 적중률은 97.9% 라 캐시가 아니라 **세션 크기**가 레버입니다.
(peak ctx 는 저장된 필드가 아니라 요청당 input+cache write+cache read 의 러닝 max 로 유도한 값입니다.)

### 생산성
```bash
mangolove stats               # git 기반 생산성 대시보드
mangolove stats today         # 오늘의 커밋, 파일, LOC
mangolove stats month         # 월간 유형별 분석
```

### 프로젝트 네비게이션
```bash
mangolove switch              # 등록된 프로젝트 목록
mangolove switch crs-be       # 그 프로젝트 폴더에서 mangolove 세션 시작 (게이트, 방법론 포함)
mangolove projects            # 프로젝트 프로필 목록
```

### 세션 메모리
```bash
mangolove resume              # 이전 세션 컨텍스트 이어가기
mangolove sessions            # 저장된 세션 목록
```

### 측정, 자가평가
```bash
mangolove impact [sha]        # 변경의 결정적 트랙/영향도 (워킹트리 또는 커밋)
mangolove efficacy            # 게이트가 막은 것 + 강제하지 않고 넘긴 것 + 트랙 under-triage
mangolove eval                # 자가평가: impact-score 보정도 (정직한 known-gap 포함)
mangolove ab                  # A/B 비교 실험 (방법론 vs 맨 claude): 채점 엔진 자체검증
mangolove ab live             # cc-plugin eval 을 플러그인 있는/없는 arm 으로 실세션 실행 (과금, 상한 $3)
mangolove audit-methodology   # 방법론 파일 감사: 섹션별 부피, 강제표현 밀도, 발동 0건 (삭제 후보)
```
세션 중 타이핑하는 명령이 아니라, 프로젝트에서 시스템을 점검할 때 쓰는 ops/CI용 명령입니다.

`audit-methodology`는 **컨텍스트 파일이 단조 증가하는 것을 막기 위한** 명령입니다. 방법론은 줄이 늘수록 개별 지시의 효력이 희석되는데, "어떤 줄이 값을 못 내는가"를 볼 수 없으면 삭제 결정을 내릴 수 없습니다. 부피(줄/문자), 강제표현 밀도, 최종수정일, 게이트 발동 건수만 결정적으로 산출하고(합성 점수 없음), 삭제/유지/코드 이관 **판정은 세션에 넘깁니다**. 수치는 코드가, 판단은 모델이 합니다. 읽기 전용이라 어떤 파일도 고치지 않습니다.

### 안전 게이트 (모든 `mangolove` 세션에서 활성)
훅이 자동 동작합니다. 설정이나 설치는 필요 없습니다:
- **커밋 게이트**: 스테이징된 변경에서 시크릿(+선택적 lint/test)을 스캔해 발견 시 **커밋을 차단**.
- **DoD 게이트**(기본 on): Stop 훅이 완료 직전 `./.mangolove/dod.sh`(모델이 외부화한 실행형 DoD)를 검증해, **통과 전에는 턴을 끝내지 못하게** 차단. 자기채점이 아니라 코드로 닫는 검증 루프. DoD 를 외부화하지 않은 턴은 즉시 통과하므로 idle 비용이 없습니다. DoD 는 **그것을 쓴 세션의 소유**라(세션 트랜스크립트의 쓰기 기록으로 판정), 같은 프로젝트의 다른 세션은 남의 `dod.sh` 로 차단되지 않습니다(안내 한 줄 내고 통과). `dod.sh` 는 셸의 현재 폴더에서 찾고, 없으면 세션을 띄운 프로젝트 루트에서 찾으며, 첫 줄 셔뱅의 인터프리터로 실행합니다. 같은 DoD 를 `MANGOLOVE_DOD_MAX_ATTEMPTS`(기본 3) 회, DoD 를 바꿔 가며 그 3배를 시도해도 미통과면 무한루프 방지로 해제되고, 해제 뒤에도 `dod.sh` 는 근거로 남습니다(재실행 없음). 새 DoD 를 쓰면 재무장합니다. 실행 중인 서브에이전트가 있는 턴은 결과를 기다리는 턴이라 평가를 미루고, 서브에이전트가 끝나 세션이 다시 깨어난 턴에 평가합니다(백그라운드 셸만 떠 있으면 미루지 않습니다). 끄기: `MANGOLOVE_DOD_GATE=off`.
- **리뷰 게이트**(기본 on): `git push` 시점에 이 push 로 원격에 처음 가는 커밋이 더하는 변경의 `track_floor`를 코드로 계산해, **Medium 이상인데 트랙별 필수 리뷰가 그 내용을 보지 않았으면 push를 차단**. 실행 여부의 근거는 모델의 자기보고가 아니라 PostToolUse(Skill) 훅이 남긴 원장, 즉 도구 호출 사실입니다. Trivial/Small 은 아무 것도 요구하지 않아 사소한 작업에는 무비용. 리뷰 뒤에 고친 내용은 리뷰가 본 판본과의 차이만 따로 재서, 그 차이가 Trivial/Small 이면 다시 요구하지 않고 Medium 이상이면 그 변경만 담은 커밋을 알려 줍니다(그 커밋만 다시 리뷰). `simplify` 는 코드를 고치는 스킬이라 한 작업에서 한 번 본 파일의 이후 변경은 다시 요구하지 않고(그 변경은 `code-review` 가 봅니다), 그 뒤에 처음 손댄 파일만 따로 잽니다. 끄기: `MANGOLOVE_REVIEW_GATE=off`, 우회(감사됨): `MANGOLOVE_SKIP_REVIEW=1`.
- **리뷰 답변 게이트**(기본 on): 에이전트가 워크플로 단계로 부른 `security-review`의 보고서만으로 턴을 끝내지 못하게 합니다. 이 스킬은 "최종 답변에는 보고서만"이라고 지시해서, 작업 중간에 부르면 판정과 다음 단계 없이 보고서 하나로 턴이 끝났습니다. Stop 훅이 보안 리뷰 제목으로 시작하는 답변을 한 번 돌려보내 판정, 남은 리뷰의 상태, 다음 단계를 먼저 쓰게 합니다. 사용자가 `/security-review`를 직접 친 경우는 막지 않습니다. 답변이 그 제목으로 시작할 때만 트랜스크립트를 읽으므로 평소 비용은 없습니다. 끄기: `MANGOLOVE_REVIEW_REPLY_GATE=off`.

차단된 건은 로컬 효능 원장에 기록돼 `mangolove efficacy`가 무엇을 잡았는지 보고합니다. 게이트가 강제하지 않고 넘긴 건(1회 우회, 다른 세션 소유의 DoD, 시도 상한 해제, 서브에이전트 대기 중이라 미룬 평가)도 따로 집계돼 게이트가 얼마나 자주 손을 떼는지 함께 보여줍니다. 두 수치는 합산하지 않습니다: 통과를 차단으로 세면 효능이 부풀어 판단 근거가 사라집니다.

### 상태줄 (기본 on)
모든 `mangolove` 세션의 상태줄에 **모델, 생각 깊이, 작업 폴더와 브랜치, context 사용률, PR 리뷰 상태, 구독 사용 한도**를 보여 줍니다(`MangoLove | Opus 5.5 | High | crs (CRS-1436) | Context 42% | PR #2030 리뷰 대기 | 5시간 사용량 23% | 주간 사용량 41%`). 값이 없는 칸은 빠집니다. context 는 자동으로 압축되므로 용량을 아끼라는 안내는 붙이지 않습니다. 자체 statusLine 을 쓰면 `MANGOLOVE_STATUSLINE=off`.

### 재개 안내 (기본 on)
프롬프트 캐시가 만료된 큰 대화를 `-c`/`-r` 로 재개하면 첫 요청이 컨텍스트 전체를 다시 캐시에 씁니다. 그 예상 비용이 1달러 이상이면 재개 직후 한 줄로 보여줍니다(`MangoLove: 마지막 응답 후 1시간 30분, 프롬프트 캐시가 만료됐습니다. 첫 요청이 컨텍스트 182K 토큰을 다시 캐시에 씁니다 (예상 $1.14).`). Claude Code 가 SessionStart 훅에 넘기는 값을 그대로 보여줄 뿐이고, 사용자에게만 보이며 모델에는 닿지 않습니다. 이어갈지 끊을지는 묻지도 권하지도 않습니다. 끄기: `MANGOLOVE_RESUME_NOTICE=off`. Claude Code v2.1.251 이상에서 동작합니다.

### 프로젝트 당겨 오기 (기본 on)
세션을 띄우기 전에 지금 폴더의 브랜치를 같은 이름의 원격 브랜치로 fast-forward 합니다(`develop` 이면 `origin/develop`). 세션을 여는 메인 폴더는 아무도 당겨 오지 않아, 원격에 머지가 쌓이는 만큼 옛 CLAUDE.md 와 스킬로 세션이 뜨기 때문입니다. 추적 파일에 변경이 있거나 로컬에만 있는 커밋이 있으면 당기지 않고 몇 커밋 뒤처졌는지 한 줄로 알립니다. upstream 이름이 다른 브랜치(`origin/develop` 을 추적하는 기능 브랜치 등)는 건드리지 않습니다. 받아 오기는 최대 8초 기다리고, 실패해도 세션은 그대로 뜹니다. 끄기: `MANGOLOVE_PROJECT_SYNC=off`.

### 커밋 트레일러: `Change-Track:`
방법론은 에이전트가 사용한 트랙을 커밋 footer에 기록하도록 요청합니다:
```
Change-Track: <Trivial|Small|Medium|Large>
```
`mangolove efficacy`가 이 선언값을 코드가 계산한 floor와 대조해 **under-triage**(영향도보다 가볍게 선언된 변경, 리뷰 누락 신호)를 보고합니다. 미기재 시 측정에서만 빠질 뿐 동작에는 영향 없습니다.

### 기타
```bash
mangolove doctor              # 헬스 체크
mangolove update              # MangoLove 업데이트
mangolove help                # 전체 명령 목록
```

## 지원 기술 스택

- **Java/Kotlin**: Gradle, Maven, Spring Boot, JPA, QueryDSL, WebFlux
- **Node.js**: npm, yarn, pnpm, bun, TypeScript, React, Next.js, Vue, NestJS, Express
- **Python**: pip, Django, FastAPI, Flask, pytest, ruff, mypy
- **Go**: go modules, golangci-lint
- **Rust**: Cargo, clippy
- **Databases**: MySQL, PostgreSQL, MongoDB, Redis, ElasticSearch
- **Infrastructure**: Docker, Kubernetes, GitHub Actions, Jenkins, Terraform

(impact-score의 결정적 트랙 분류는 위에 더해 C#/.NET, PHP/Laravel, Ruby/Elixir의 일부 관용구도 커버합니다. 정확한 커버리지는 `mangolove eval`이 known-gap과 함께 보고.)

## 요구사항

- [Claude Code](https://claude.ai/claude-code): `claude` 명령이 PATH에 있어야 함
- [GitHub CLI](https://cli.github.com/) (`gh`): 선택(작업 로깅용)
- Git
- python3: 비용 추적에 필요

## 설치

```bash
curl -fsSL https://raw.githubusercontent.com/SongJunSub/mangolove/main/install.sh | bash
```

또는 수동으로:

```bash
git clone https://github.com/SongJunSub/mangolove.git ~/.mangolove
chmod +x ~/.mangolove/bin/mangolove
ln -sf ~/.mangolove/bin/mangolove ~/.local/bin/mangolove
```

확인:

```bash
mangolove --version
mangolove doctor
```

## 테스트

```bash
tests/run.sh                             # 전체 스위트 (파일 단위 병렬)
bats tests/dod-gate.bats                 # 파일 하나만
shellcheck -x bin/mangolove lib/*.sh install.sh uninstall.sh tests/run.sh   # 린트
```

## 기여

1. 이 저장소를 Fork
2. 기능 브랜치 생성
3. `tests/run.sh`와 위 린트 명령 통과 확인
4. Pull Request 생성

## 라이선스

MIT License, 자세한 내용은 [LICENSE](LICENSE) 참조.

---

**MangoLove** v0.7.0
