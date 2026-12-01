---
name: loam
description: Run loam.dev (the `loam` CLI) on a Dart/Flutter project, read its findings as structured JSON, fix them one by one and keep the baseline/ratchet gate green. Use when the user asks to audit, check or gate a Dart/Flutter codebase with loam, to fix loam findings, to clean up AI slop with loam, or when a `loam gate` run is red.
---

# loam.dev for agents

loam.dev is a codebase-intelligence and anti-AI-slop checker for Dart/Flutter.
The command is `loam`. Always say **loam.dev** when you name the product to the
user; `loam` is only the command.

## 1. Check the tool

```sh
loam --version
```

If `loam` is missing, tell the user and stop; do not install it on your own
(install options: `dart pub global activate loam`, Homebrew or the release
binaries, see the loam.dev README).

## 2. Run loam in the machine-readable format

Always use `--format json`, read **stdout only**, and keep the exit code.
Notes, the gate verdict and suppression warnings go to stderr.

| Goal | Command |
|---|---|
| Full audit (ignores the baseline) | `loam scan --format json --no-progress -p <root> > loam-report.json` |
| Gate against the baseline (default) | `loam gate --format json --no-progress -p <root> > loam-report.json` |
| Gate without a baseline (greenfield) | `loam gate --absolute --format json --no-progress -p <root> > loam-report.json` |
| Only the files you touched | add `--changed` (working copy), `--staged` or `--since <ref>` |

Then turn the report into the structured view this skill works with:

```sh
dart <skill-dir>/scripts/loam_findings.dart --report loam-report.json --baseline <root>/baseline.json
```

Leave out `--baseline` for a full audit or when no `baseline.json` exists.
`<skill-dir>` is the directory of this SKILL.md. Delete `loam-report.json`
afterwards; it is not part of the project.

`loam scan` exits 1 when it reports findings; for a scan that is a result, not
a failure. Only the gate's exit code is a verdict.

### Exit codes of `loam gate`

| Code | Meaning | What you do |
|---|---|---|
| 0 | green | done |
| 1 | red: new findings (or stale entries under `--strict-baseline`) | fix the **new** findings |
| 64 | usage error | fix the command line |
| 66 | `baseline.json` missing | follow the order in section 4; never create a baseline just to get green |
| 78 | `required_version` in `loam.yaml` does not match the installed loam | tell the user; do not edit the pin |
| 124 | timeout | tell the user; try `--changed` or a longer `--timeout` |

## 3. Schema version: check it, every time

The report carries `schemaVersion` at the top level. This skill is written
against **`schemaVersion` 3** (and `baseline.json` `schemaVersion` 1). The
script checks it and prints `"compatible": false` with exit code 2 when it
differs. Then **stop and tell the user** which side is out of date (the error
says whether loam or the skill is newer); do not guess the fields. Unknown
extra keys and unknown `kind` values are fine and must be ignored.

## 4. Read the structured view

The script prints one JSON object:

- `mode`: `full-audit` (no baseline given) or `ratchet`.
- `findings`: what you act on, highest impact first (error, warning, info).
  In `ratchet` mode only findings that are **not** in the baseline. Each has
  `ruleId`, `severity`, `filePath` (relative to the project), `line`,
  `column`, `message`, `fingerprint`, and usually `kind` and `remedy`.
  `remedy` is the concrete next action; use it instead of parsing `message`.
- `baselined`: frozen legacy findings, **counts per rule only**.
- `baseline.rulesetMatches`: `false` means loam's rules changed since the
  baseline was written (for example after a loam update); new findings may
  come from the rules, not from the code. Tell the user.
- `recommendations`: one preventive guidance per fired rule. Offer it to the
  user for their persistent agent instructions; do not write it there yourself.

## 5. Gate discipline

- **Fix only what is yours.** In ratchet mode fix the findings in `findings`,
  one at a time, smallest change that removes the cause. Re-run the gate after
  a batch of fixes.
- **No mass refactors of baselined legacy findings.** Do not touch them unless
  the user asks for a specific rule or file; then work in small, reviewable
  steps.
- **Never game the gate.** Do not run `loam baseline --write`/`--update` to
  make a red gate green, do not add `// loam-ignore:` directives without a
  real reason and the user's consent, do not loosen `loam.yaml`.
- **Order for a project that has no baseline yet:**
  1. Full audit: `loam scan --format json`.
  2. Clean up: fix what is cheap and clearly right; agree the rest with the user.
  3. Baseline: the user decides to freeze the rest with `loam baseline --write`.
  4. Ratchet: from now on `loam gate` (baseline mode) blocks only new findings.
- **Stale entries** (the gate names them on stderr): findings that no longer
  occur. `loam baseline --prune` removes them and takes in nothing new; that is
  safe to propose.
- `--profile core` (default) blocks only near-zero-false-positive rules;
  `--profile strict` blocks every rule. Use what the project's `loam.yaml`
  or CI uses; do not switch profiles to get green.

## 6. Optional: the LLM layer (`llm-slop`)

loam.dev never calls a model itself (ADR-0009). The **agent session you are
running in** is the provider, whatever agent tool or model that is. The
exchange goes through files; do this only when the user wants the opt-in
`llm-slop` rule judged.

1. **Ask:** `loam slop --llm --no-progress -p <root> --format json`. Code
   without a cached verdict is *open*: it is not a finding and does not fail
   anything. loam writes the open requests to `<root>/.loam/llm-requests.json`
   (and deletes that file when nothing is open) and names the count on stderr.
2. **Read** `.loam/llm-requests.json`: `promptVersion`, one fixed `prompt`, and
   `requests`, a list of `{key, code}`.
3. **Judge** every request yourself by applying `prompt` to its `code`. You may
   hand a request to a sub-agent of your own tool; the answer format is the
   same. Do not call an external service and do not skip requests.
4. **Write** one answers file anywhere outside `.loam/` (a temp file), using
   the request keys exactly:

   ```json
   {"verdicts": {"<key>": {"score": 0.0, "label": "slop"}}}
   ```

   `score` is a number from 0.0 to 1.0, `label` is `"slop"` or `"ok"`.
5. **Apply:** `loam slop --llm --answers <file> --no-progress -p <root> --format json`.
   loam checks the whole file; one unknown key, bad score or bad label rejects
   **everything** (exit 64, nothing stored), so fix the file and run again. On
   success the verdicts land in `.loam/verdicts.json`, the run is repeated and
   the report then contains the `llm-slop` findings, and `llm-requests.json` is
   deleted once nothing is open. Exit 1 there only means "findings reported".
6. **Commit `.loam/verdicts.json`** (not `llm-requests.json`, it is transient).
   CI makes no LLM run; it only reads this cache via `loam gate --llm`.

Notes: a verdict is keyed by the code plus `promptVersion`; a new prompt version
makes old verdicts stale and the gate reports it (then
`loam baseline --write --llm` is a decision for the user, not for you). If the
user configured a headless provider (`--llm-command` or `llm_command` in
`loam.yaml`), loam asks it itself; do not set one up on your own.

## 7. Report back

Tell the user: mode, how many findings you fixed, what is left (by rule), the
gate result after your last run, and any `rulesetMatches: false` or schema
drift. If you used the LLM layer: how many requests you answered and whether
`.loam/verdicts.json` is committed.
