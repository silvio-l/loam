# loam.dev skill for agents

A Claude skill (also packaged as a Claude Code plugin) that lets an AI agent
drive the `loam` CLI the way loam.dev is meant to be used: machine-readable
output, a schema check, fixes for new findings only, and a gate that stays
honest.

## What it does

1. Runs `loam scan` / `loam gate` with `--format json` (stdout only; the gate
   verdict is the exit code).
2. Feeds the report to `scripts/loam_findings.dart`, which
   - checks the report's top-level `schemaVersion` (the skill supports **3**)
     and the `baseline.json` `schemaVersion` (**1**), and stops with
     `"compatible": false` and exit code 2 on any other value, so schema drift
     shows up instead of fields being misread;
   - splits findings into `findings` (new, to act on, highest impact first)
     and `baselined` (legacy, counts per rule only).
3. Tells the agent the gate discipline: fix new findings one at a time, no mass
   refactors of baselined legacy findings, never refresh the baseline or add
   `loam-ignore` directives just to turn the gate green, and for a project
   without a baseline the order full audit → clean up → baseline → ratchet.

4. Optionally drives the LLM layer: the agent answers `loam slop --llm`
   requests from `.loam/llm-requests.json` itself, applies them with
   `--answers` and commits `.loam/verdicts.json` (tool-neutral, ADR-0009).

The skill wraps the CLI only; it does not change what loam analyses.

## Layout

| Path | Purpose |
|---|---|
| `skills/loam/SKILL.md` | The skill: commands, exit codes, schema check, gate discipline. |
| `skills/loam/scripts/loam_findings.dart` | Schema check and structured view of a JSON report. Plain Dart script, no dependencies. |
| `.claude-plugin/plugin.json` | Plugin manifest (the plugin ships the skill above). |
| `.claude-plugin/marketplace.json` | Lets this directory be added as a plugin marketplace. |

## Requirements

- `loam` on `PATH` (`dart pub global activate loam`, Homebrew or a release
  binary; see the [loam.dev README](../README.md)).
- The Dart SDK (`dart`) to run the helper script. Every Dart/Flutter project
  already has it.

## Install

Pick one.

**As a skill (copy).** Copy `skills/loam/` to your project's
`.claude/skills/loam/` (only this project) or to `~/.claude/skills/loam/`
(all projects):

```sh
cp -R skill/skills/loam <your-project>/.claude/skills/loam
```

**As a plugin.** In Claude Code, add this directory as a marketplace and
install the plugin from it:

```text
/plugin marketplace add <path-to-loam-checkout>/skill
/plugin install loam@loam-dev
```

Start a new session afterwards; skills are loaded when a session starts.

## Check the install

In the new session, ask the agent to "run loam.dev on this project". It should
run `loam … --format json`, then `dart …/scripts/loam_findings.dart`, and
report the mode, the new findings and the gate result. You can run the helper
yourself as well:

```sh
loam scan --format json --no-progress > loam-report.json
dart .claude/skills/loam/scripts/loam_findings.dart --report loam-report.json
```

`"compatible": true` means the installed loam and the skill agree on the
schema.

## Keeping it in sync

The loam.dev repo test `packages/loam_cli/test/report/skill_contract_test.dart`
fails when `loam --format json` emits a `schemaVersion` that the skill does not
name. A schema change therefore has to update `supportedReportSchema` in the
script and the version in `SKILL.md` in the same change, after checking the
skill against the new fields.
