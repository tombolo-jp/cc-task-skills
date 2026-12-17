#!/usr/bin/env bash
# check_consistency.py の回帰テスト（FR-3 / design §11.2(a)）。
#
# 方針:
#   1. 正常リポジトリ（このリポジトリ自身）を --root で検査 → exit 0 を確認。
#   2. 9検査それぞれについて、リポジトリのコピーを作り該当箇所を1点だけ壊した fixture を
#      生成 → exit 1 かつ期待する検査ID（[check-id]）が出力に含まれることを確認。
#      検査によっては観点ごとに複数の fixture を持つ（例: frontmatter は model 再混入と
#      argument-hint 例外の差し戻し3件（task-dev / task-init / task-verify）の計4件、
#      flow-checklist は廃止ツール名／起動名の再混入2件・ステップ0 節の欠落2件・
#      ステップ0 からの Task 記述欠落の5件、meta-format は3値表記崩し2件、
#      no-workflow は SKILL.md / CLAUDE.md / テンプレートへの再混入3件）。
#   3. 検査対象ファイルの実体欠落は不整合（exit 1）ではなく実行エラー（exit 2）になる。
#      TEMPLATE_FILES の消し忘れ退行を検出するため、これを独立したケースで確認する。
#
# 依存: bash / python3 / 標準コマンドのみ（テストフレームワーク不使用）。
# CI 組込み可: このスクリプトの終了コードが 0 なら全テスト合格。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
CHECKER="${REPO_ROOT}/scripts/check_consistency.py"

PASS_COUNT=0
FAIL_COUNT=0

# テンポラリ作業領域（終了時に必ず掃除）。
WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/cc-consistency-test.XXXXXX")"
cleanup() { rm -rf "${WORKDIR}"; }
trap cleanup EXIT

# 正常リポジトリのスナップショットを作る（.git は除外し git 解決を切る → --root 明示）。
SNAPSHOT="${WORKDIR}/snapshot"
mkdir -p "${SNAPSHOT}"
# 検査対象（skills / docs / CLAUDE.md / README.md）のみコピー。
# skills/ 配下には SKILL.md のほか references/ と templates/ が含まれる。
cp -R "${REPO_ROOT}/skills" "${SNAPSHOT}/skills"
cp -R "${REPO_ROOT}/docs" "${SNAPSHOT}/docs"
cp "${REPO_ROOT}/CLAUDE.md" "${SNAPSHOT}/CLAUDE.md"
cp "${REPO_ROOT}/README.md" "${SNAPSHOT}/README.md"

# 期待 exit code と、FAIL 時に出力へ含まれているべき文字列を検証するヘルパ。
#   $1: テスト名
#   $2: 検査対象ルート
#   $3: 期待 exit code（0 or 1）
#   $4: （exit 1 の場合）出力に含まれているべき検査ID 文字列。例: "[frontmatter]"
run_case() {
  local name="$1" root="$2" expect_code="$3" expect_str="${4:-}"
  local out code
  set +e
  out="$(/usr/bin/python3 "${CHECKER}" --root "${root}" 2>/dev/null)"
  code=$?
  set -e

  if [[ "${code}" -ne "${expect_code}" ]]; then
    echo "✗ FAIL: ${name} — exit code ${code} (期待 ${expect_code})"
    echo "${out}" | sed 's/^/    /'
    FAIL_COUNT=$((FAIL_COUNT + 1))
    return
  fi

  if [[ -n "${expect_str}" ]]; then
    if ! grep -qF "${expect_str}" <<<"${out}"; then
      echo "✗ FAIL: ${name} — 出力に '${expect_str}' が含まれない"
      echo "${out}" | sed 's/^/    /'
      FAIL_COUNT=$((FAIL_COUNT + 1))
      return
    fi
  fi

  echo "✓ PASS: ${name}"
  PASS_COUNT=$((PASS_COUNT + 1))
}

# 壊した fixture を作る: SNAPSHOT を新しいディレクトリへ複製して返す。
make_fixture() {
  local dir="${WORKDIR}/fix-$1"
  rm -rf "${dir}"
  cp -R "${SNAPSHOT}" "${dir}"
  echo "${dir}"
}

echo "=== check_consistency.py 回帰テスト ==="
echo "リポジトリルート: ${REPO_ROOT}"
echo

# ---------------------------------------------------------------------------
# (0) 正常系: スナップショットは exit 0
# ---------------------------------------------------------------------------
run_case "正常リポジトリ → exit 0" "${SNAPSHOT}" 0

# ---------------------------------------------------------------------------
# (1) frontmatter: 削除したはずの model 指定を再混入させる
# ---------------------------------------------------------------------------
F="$(make_fixture frontmatter)"
/usr/bin/python3 - "${F}/skills/task-dev/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
t = t.replace("disable-model-invocation: true", "model: opus\ndisable-model-invocation: true", 1)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "frontmatter 異常（model 再混入）→ exit 1" "${F}" 1 "[frontmatter]"

# ---------------------------------------------------------------------------
# (2) common-block: task-req-update の `--team` の定型文を1文字変える
# ---------------------------------------------------------------------------
F="$(make_fixture common-block)"
/usr/bin/python3 - "${F}/skills/task-req-update/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
# 5スキルが同一文言で持つ `--team` の定型文（check_consistency.py の TEAM_LINE）を改変する。
OLD = "`--team` があるときは、`references/agent-teams.md` を読んでから進めます。"
assert OLD in t, "fixture 生成失敗: `--team` の定型文が見つかりません"
t = t.replace(OLD, "`--team` があるときは、`references/agent-teams.md` を読んでから進めます!", 1)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "common-block 異常（task-req-update 改変）→ exit 1" "${F}" 1 "[common-block]"

# ---------------------------------------------------------------------------
# (3) fallback-msg: CLAUDE.md 側のフォールバック文言②を改変
#     （common-block を壊さないよう CLAUDE.md のみ変更）
# ---------------------------------------------------------------------------
F="$(make_fixture fallback-msg)"
/usr/bin/python3 - "${F}/CLAUDE.md" <<'PY'
import sys
p = sys.argv[1]
lines = open(p, encoding="utf-8").read().splitlines(keepends=True)
out = []
done = False
for ln in lines:
    s = ln.strip()
    if (not done and s.startswith("「⚠️")
            and "利用できないため" in s
            and "Agent Teams モードを起動できません" in s):
        ln = ln.replace("今回は通常モードで実行します。", "今回は通常モードで実行いたします。")
        done = True
    out.append(ln)
open(p, "w", encoding="utf-8").write("".join(out))
PY
run_case "fallback-msg 異常（CLAUDE.md 文言②改変）→ exit 1" "${F}" 1 "[fallback-msg]"

# ---------------------------------------------------------------------------
# (4) meta-format: テンプレートの Agent Teams 3値表記を崩す
# ---------------------------------------------------------------------------
F="$(make_fixture meta-format)"
/usr/bin/python3 - "${F}/skills/task-verify/templates/verify-template.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
t = t.replace(
    "- Agent Teams: [有効 / 無効（指定なし） / 無効（フォールバック）]",
    "- Agent Teams: [有効 / 無効]",
    1,
)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "meta-format 異常（3値表記崩し）→ exit 1" "${F}" 1 "[meta-format]"

# ---------------------------------------------------------------------------
# (5) env-json: README.md の AGENT_TEAMS 設定行を削除
# ---------------------------------------------------------------------------
F="$(make_fixture env-json)"
/usr/bin/python3 - "${F}/README.md" <<'PY'
import sys
p = sys.argv[1]
lines = open(p, encoding="utf-8").read().splitlines(keepends=True)
out = [ln for ln in lines
       if '"CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS": "1"' not in ln]
open(p, "w", encoding="utf-8").write("".join(out))
PY
run_case "env-json 異常（README.md から削除）→ exit 1" "${F}" 1 "[env-json]"

# ---------------------------------------------------------------------------
# (6) template-ref: ハードコード絶対パスを SKILL.md 本文へ再混入
# ---------------------------------------------------------------------------
F="$(make_fixture template-ref)"
/usr/bin/python3 - "${F}/skills/task-dev/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
# 本文中の相対参照を、ハードコード絶対パスへ差し戻す（再混入を模す）。
t = t.replace(
    "templates/dev-result-template.md",
    "~/.claude/skills/task-dev/templates/dev-result-template.md",
    1,
)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "template-ref 異常（絶対パス再混入）→ exit 1" "${F}" 1 "[template-ref]"

# ---------------------------------------------------------------------------
# (7) flow-checklist: 廃止済みツール名を task-req のステップ0 へ再混入
# ---------------------------------------------------------------------------
F="$(make_fixture flow-checklist-tool)"
/usr/bin/python3 - "${F}/skills/task-req/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
# ステップ0 節にあるフェーズ一覧の導入文をアンカーにする。
ANCHOR = "次のフェーズ一覧は完了条件です。"
assert ANCHOR in t, "fixture 生成失敗: ステップ0 のフェーズ一覧が見つかりません"
t = t.replace(
    ANCHOR,
    "旧来は `TodoWrite` で進捗を管理していました。\n\n" + ANCHOR,
    1,
)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "flow-checklist 異常（廃止ツール名の再混入）→ exit 1" "${F}" 1 "[flow-checklist]"

# ---------------------------------------------------------------------------
# (8) flow-checklist: ステップ0 見出しごと削除して構造確認を落とす
# ---------------------------------------------------------------------------
F="$(make_fixture flow-checklist-step0)"
/usr/bin/python3 - "${F}/skills/task-req/SKILL.md" <<'PY'
import re
import sys
p = sys.argv[1]
lines = open(p, encoding="utf-8").read().splitlines(keepends=True)
start = None
out = []
for i, ln in enumerate(lines):
    if start is None and ln.startswith("### ステップ0"):
        start = i
        continue
    if start is not None and ln.startswith("### ") :
        start = None
    if start is None:
        out.append(ln)
open(p, "w", encoding="utf-8").write("".join(out))
PY
run_case "flow-checklist 異常（ステップ0 節の欠落）→ exit 1" "${F}" 1 "[flow-checklist]"

# ---------------------------------------------------------------------------
# (9) frontmatter: task-dev の argument-hint を旧値（既定値）へ差し戻す
#     ARGUMENT_HINT_OVERRIDES による例外が効いていること自体を検証する。
#     例外を消して既定値へフォールバックさせる実装ミスは、この fixture でのみ検出できる。
# ---------------------------------------------------------------------------
F="$(make_fixture frontmatter-argument-hint)"
/usr/bin/python3 - "${F}/skills/task-dev/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
t = t.replace(
    'argument-hint: "<task_name>[,<task_name>...] [--team]"',
    'argument-hint: "<task_name> [--team]"',
    1,
)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "frontmatter 異常（task-dev の argument-hint 差し戻し）→ exit 1" "${F}" 1 "[frontmatter]"

# ---------------------------------------------------------------------------
# (10) flow-checklist: ステップ0 節から Task 方式の記述だけを消す
#      STEP0_REQUIRED_TERMS への「Task」追加が効いていること自体を検証する。
#      置換は step0 節のスライス内だけに限定する（他の検査を同時に落とさないため）。
# ---------------------------------------------------------------------------
F="$(make_fixture flow-checklist-step0-task)"
/usr/bin/python3 - "${F}/skills/task-design/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
lines = open(p, encoding="utf-8").read().splitlines(keepends=True)

start = end = None
for i, ln in enumerate(lines):
    if start is None:
        if ln.startswith("### ステップ0"):
            start = i
        continue
    if ln.startswith("### ") or (ln.startswith("## ") and not ln.startswith("### ")):
        end = i
        break
assert start is not None, "fixture 生成失敗: ステップ0 節が見つかりません"
if end is None:
    end = len(lines)

section = "".join(lines[start:end])
assert "Task" in section, "fixture 生成失敗: ステップ0 節に Task 記述がありません"

for old, new in (
    ("select:TaskCreate,TaskUpdate,TaskList,TaskGet", "select:SendMessage"),
    ("TaskCreate", "登録"),
    ("TaskUpdate", "更新"),
    ("Task 方式", "宣言方式"),
    ("Task 一覧", "一覧"),
    ("Task 登録", "登録"),
    ("Task", "進捗管理"),
):
    section = section.replace(old, new)
assert "Task" not in section, "fixture 生成失敗: ステップ0 節に Task が残っています"

open(p, "w", encoding="utf-8").write("".join(lines[:start]) + section + "".join(lines[end:]))
PY
run_case "flow-checklist 異常（ステップ0 の Task 記述欠落）→ exit 1" "${F}" 1 "[flow-checklist]"

# ---------------------------------------------------------------------------
# (11) frontmatter: task-init の argument-hint を既定値へ差し戻す
#      ARGUMENT_HINT_OVERRIDES の例外（URL を第2引数に取るスキル）が効いていることを検証する。
# ---------------------------------------------------------------------------
F="$(make_fixture frontmatter-argument-hint-init)"
/usr/bin/python3 - "${F}/skills/task-init/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
t = t.replace(
    'argument-hint: "<task_name> [<URL>]"',
    'argument-hint: "<task_name> [--team]"',
    1,
)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "frontmatter 異常（task-init の argument-hint 差し戻し）→ exit 1" "${F}" 1 "[frontmatter]"

# ---------------------------------------------------------------------------
# (12) frontmatter: task-verify の argument-hint を旧値（既定値）へ差し戻す
#      --manual / --run-only を落として既定値と一致してしまう実装ミスは、この fixture でのみ検出できる。
# ---------------------------------------------------------------------------
F="$(make_fixture frontmatter-argument-hint-verify)"
/usr/bin/python3 - "${F}/skills/task-verify/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
t = t.replace(
    'argument-hint: "<task_name> [--manual] [--run-only] [--team]"',
    'argument-hint: "<task_name> [--team]"',
    1,
)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "frontmatter 異常（task-verify の argument-hint 差し戻し）→ exit 1" "${F}" 1 "[frontmatter]"

# ---------------------------------------------------------------------------
# (13) meta-format: 新テンプレート（verify-result-template.md）の3値表記を崩す
#      TEMPLATE_FILES が 1スキル複数テンプレート（task-verify の2件目）を扱えていることを検証する。
# ---------------------------------------------------------------------------
F="$(make_fixture meta-format-verify-result)"
/usr/bin/python3 - "${F}/skills/task-verify/templates/verify-result-template.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
t = t.replace(
    "- Agent Teams: [有効 / 無効（指定なし） / 無効（フォールバック）]",
    "- Agent Teams: [有効 / 無効]",
    1,
)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "meta-format 異常（新テンプレートの3値表記崩し）→ exit 1" "${F}" 1 "[meta-format]"

# ---------------------------------------------------------------------------
# (14) flow-checklist: task-req-update のステップ0 節を欠落させる
#      ALL_SKILLS が全8スキルを走査していること自体を検証する。ケース(8) と同じ手法で
#      step0 節をスライス削除する（他検査を巻き込まないため範囲を限定する）。
# ---------------------------------------------------------------------------
F="$(make_fixture flow-checklist-step0-req-update)"
/usr/bin/python3 - "${F}/skills/task-req-update/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
lines = open(p, encoding="utf-8").read().splitlines(keepends=True)
start = None
out = []
for i, ln in enumerate(lines):
    if start is None and ln.startswith("### ステップ0"):
        start = i
        continue
    if start is not None and ln.startswith("### "):
        start = None
    if start is None:
        out.append(ln)
assert len(out) < len(lines), "fixture 生成失敗: ステップ0 節が見つかりません"
open(p, "w", encoding="utf-8").write("".join(out))
PY
run_case "flow-checklist 異常（task-req-update のステップ0 節欠落）→ exit 1" "${F}" 1 "[flow-checklist]"

# ---------------------------------------------------------------------------
# (15) 実行エラー: TEMPLATE_FILES が指すテンプレートの実体を削除 → exit 2
#      （TEMPLATE_FILES の消し忘れ退行は exit 1 ではなく 2 になることの検証。
#        スキルを削除したのに TEMPLATE_FILES を更新し忘れると、不整合ではなく
#        実行エラーとして落ちるため、他の不整合が一切見えなくなる）
# ---------------------------------------------------------------------------
F="$(make_fixture template-missing)"
rm -f "${F}/skills/task-design/templates/design-template.md"
run_case "実行エラー（テンプレート実体の欠落）→ exit 2" "${F}" 2 ""

# ---------------------------------------------------------------------------
# (16) flow-checklist: 廃止した起動名 /task-verify-run を SKILL.md へ再混入させる
#      OBSOLETE_NAME_RE への /task-verify-run 追加が効いていることを検証する。
#      ケース(7)（廃止ツール名の再混入）と同じ機構だが、検出対象が「起動名」である点が異なる。
# ---------------------------------------------------------------------------
F="$(make_fixture flow-checklist-obsolete-run-name)"
/usr/bin/python3 - "${F}/skills/task-verify/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
t = t.replace(
    "## 完了後",
    "## 完了後\n\n（旧導線: `/task-verify-run <task_name>` で自動実行できます）",
    1,
)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "flow-checklist 異常（廃止起動名 /task-verify-run の再混入）→ exit 1" "${F}" 1 "[flow-checklist]"

# ---------------------------------------------------------------------------
# (18) flow-checklist: 廃止した起動名 /task-review を SKILL.md へ再混入させる
#      OBSOLETE_NAME_RE への /task-review 追加が効いていることを検証する。
#      (19) と1件にまとめないこと（片方の枝だけが消えた退行を検出できなくなるため）。
# ---------------------------------------------------------------------------
F="$(make_fixture flow-checklist-obsolete-review-name)"
/usr/bin/python3 - "${F}/skills/task-dev/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
ANCHOR = "## 完了報告"
assert ANCHOR in t, "fixture 生成失敗: 完了報告セクションが見つかりません"
t = t.replace(
    ANCHOR,
    ANCHOR + "\n\n（旧導線: `/task-review <task_name>` でレビューできます）",
    1,
)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "flow-checklist 異常（廃止起動名 /task-review の再混入）→ exit 1" "${F}" 1 "[flow-checklist]"

# ---------------------------------------------------------------------------
# (19) flow-checklist: 廃止した起動名 /task-fix を SKILL.md へ再混入させる
#      OBSOLETE_NAME_RE への /task-fix 追加が効いていることを検証する。
# ---------------------------------------------------------------------------
F="$(make_fixture flow-checklist-obsolete-fix-name)"
/usr/bin/python3 - "${F}/skills/task-dev/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
ANCHOR = "## 完了報告"
assert ANCHOR in t, "fixture 生成失敗: 完了報告セクションが見つかりません"
t = t.replace(
    ANCHOR,
    ANCHOR + "\n\n（旧導線: `/task-fix <task_name>` で修正できます）",
    1,
)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "flow-checklist 異常（廃止起動名 /task-fix の再混入）→ exit 1" "${F}" 1 "[flow-checklist]"

# ---------------------------------------------------------------------------
# (20) no-workflow: SKILL.md へ Workflow スクリプトの必須宣言を挿入する
#      Dynamic Workflows は全6スキルで使用しない方針であり、実行方式が黙って
#      戻ることを防ぐためランタイム固有の API 名を機械的に検出する。
# ---------------------------------------------------------------------------
F="$(make_fixture no-workflow-skill-md)"
/usr/bin/python3 - "${F}/skills/task-dev/SKILL.md" <<'NWA'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(t + "\n```js\nexport const meta = {\n  name: \"x\"\n};\n```\n")
NWA
run_case "no-workflow 異常（SKILL.md へ export const meta の再混入）→ exit 1" "${F}" 1 "[no-workflow]"

# ---------------------------------------------------------------------------
# (21) no-workflow: CLAUDE.md へ委譲呼び出し名を挿入する
#      許可マーカーを持たない行なので検出されなければならない。
# ---------------------------------------------------------------------------
F="$(make_fixture no-workflow-claude-md)"
/usr/bin/python3 - "${F}/CLAUDE.md" <<'NWB'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
ANCHOR = "## Task Management Structure"
assert ANCHOR in t, "fixture 生成失敗: Task Management Structure 節が見つかりません"
t = t.replace(ANCHOR, "レビューの委譲は `agent()` を主経路とする。\n\n" + ANCHOR, 1)
open(p, "w", encoding="utf-8").write(t)
NWB
run_case "no-workflow 異常（CLAUDE.md へ agent() の再混入）→ exit 1" "${F}" 1 "[no-workflow]"

# ---------------------------------------------------------------------------
# (22) no-workflow: テンプレートへ並列ファンアウト呼び出し名を挿入する
#      検査対象はテンプレート4件も含む（flow-checklist と同一の対象集合）。
# ---------------------------------------------------------------------------
F="$(make_fixture no-workflow-template)"
/usr/bin/python3 - "${F}/skills/task-dev/templates/dev-result-template.md" <<'NWC'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(t + "\n<!-- parallel( でファンアウトした体数 -->\n")
NWC
run_case "no-workflow 異常（テンプレートへ parallel( の再混入）→ exit 1" "${F}" 1 "[no-workflow]"

# ---------------------------------------------------------------------------
# (23) reference-file: 共有参照ファイルの内容を1スキルだけ改変する
#      参照ファイル化で SKILL.md 本体から切り出した定型文は、include 機構が無いため
#      複数スキルへ同一内容で置かれる。ズレを sha256 で検出できることを確認する。
# ---------------------------------------------------------------------------
F="$(make_fixture reference-file-drift)"
/usr/bin/python3 - "${F}/skills/task-req/references/agent-teams.md" <<'RFA'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
OLD = "今回は通常モードで実行します。"
assert OLD in t, "fixture 生成失敗: フォールバック文言が見つかりません"
open(p, "w", encoding="utf-8").write(t.replace(OLD, "今回は通常モードで実行します!", 1))
RFA
run_case "reference-file 異常（共有参照ファイルの内容ズレ）→ exit 1" "${F}" 1 "[reference-file]"

# ---------------------------------------------------------------------------
# (24) reference-file: SKILL.md 本体から参照そのものを削除する
#      参照を失うと、切り出した規約が永久に読まれなくなる（本体には残っていない）。
#      内容は正しいまま参照だけが消える退行は、この fixture でのみ検出できる。
# ---------------------------------------------------------------------------
F="$(make_fixture reference-file-unreferenced)"
/usr/bin/python3 - "${F}/skills/task-dev/SKILL.md" <<'RFB'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
OLD = "references/review-contract.md"
assert OLD in t, "fixture 生成失敗: review-contract.md への参照が見つかりません"
open(p, "w", encoding="utf-8").write(t.replace(OLD, "（本節に統合済み）"))
RFB
run_case "reference-file 異常（SKILL.md からの参照喪失）→ exit 1" "${F}" 1 "[reference-file]"

# ---------------------------------------------------------------------------
# (25) reference-file: 参照ファイルの実体を削除する
#      参照は残っているのにファイルが無い状態を検出する。検査対象ファイルの欠落は
#      テンプレート実体の欠落と同じく exit 2（実行エラー）で報告される。
# ---------------------------------------------------------------------------
F="$(make_fixture reference-file-missing)"
rm -f "${F}/skills/task-verify/references/phase-tracking.md"
run_case "実行エラー（参照ファイル実体の欠落）→ exit 2" "${F}" 2 ""

# ---------------------------------------------------------------------------
# (26) flow-checklist: docs/ 配下へ廃止済み起動名を再混入させる
#      CLAUDE.md から切り出した解説文書が、廃止済み名称の抜け道にならないことを確認する。
# ---------------------------------------------------------------------------
F="$(make_fixture flow-checklist-docs)"
/usr/bin/python3 - "${F}/docs/skill-behaviors.md" <<'DOC'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(t + "\n（旧導線: `/task-review <task_name>`）\n")
DOC
run_case "flow-checklist 異常（docs へ廃止起動名の再混入）→ exit 1" "${F}" 1 "[flow-checklist]"

# ---------------------------------------------------------------------------
# (27) reference-file: 一覧に登録していない参照ファイルを置く
#      登録の無いファイルは「SKILL.md 本文からの参照」の検査をすり抜けるため、存在自体を検出する。
# ---------------------------------------------------------------------------
F="$(make_fixture reference-file-unregistered)"
printf '# 未登録の参照ファイル\n' > "${F}/skills/task-req/references/unregistered.md"
run_case "reference-file 異常（未登録の参照ファイル）→ exit 1" "${F}" 1 "[reference-file]"

# ---------------------------------------------------------------------------
# (28) flow-checklist: ステップ0 節から「完了条件」の記述を消す
#      フェーズ一覧を完了条件として扱う記述が、強制表現の代わりに残っていることを検証する。
# ---------------------------------------------------------------------------
F="$(make_fixture flow-checklist-step0-done)"
/usr/bin/python3 - "${F}/skills/task-req/SKILL.md" <<'PY'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
OLD = "次のフェーズ一覧は完了条件です。全フェーズの完了条件を満たして初めて完了とし、未実施のフェーズがあれば完了報告しません。"
assert OLD in t, "fixture 生成失敗: ステップ0 の完了条件の記述が見つかりません"
t = t.replace(OLD, "次のフェーズを進めます。", 1)
open(p, "w", encoding="utf-8").write(t)
PY
run_case "flow-checklist 異常（ステップ0 の完了条件の記述欠落）→ exit 1" "${F}" 1 "[flow-checklist]"

# ---------------------------------------------------------------------------
# 集計
# ---------------------------------------------------------------------------
echo
echo "————————————————————————————————"
echo "PASS: ${PASS_COUNT} / FAIL: ${FAIL_COUNT}"
if [[ "${FAIL_COUNT}" -ne 0 ]]; then
  echo "回帰テスト失敗"
  exit 1
fi
echo "全回帰テスト合格"
exit 0
