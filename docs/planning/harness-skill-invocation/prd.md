# Harness skill invocation for dictation (`harness-skill-invocation`)

**Founder request (2026-12-28).** When dictating into an LLM harness, a spoken mention of a skill
should invoke that skill instead of inserting only the spoken words; tool/skill selection should
be smarter. Scope agreed through the question tool: dictation into harnesses, local project
files as the skill source, command plus remaining text as the rewrite, deterministic local
matching.

## Scope

- Detect the focused harness from the focused app's libproc process subtree: `claude` (Claude
  Code), `codex` (Codex), `opencode` (OpenCode). A harness running in another terminal app or a
  detached multiplexer session is out of scope for this slice.
- Read only project-local skill/command names from the harness process's working directory up to
  the nearest `.git` root (working directory only when no `.git` is found):
  - Claude Code: `.claude/skills/<id>/SKILL.md` or flat `.md`, `.claude/commands/<id>.md` → `/id`
  - Codex: `.agents/skills`, legacy `.codex/skills` → `$id`
  - OpenCode: `.opencode/skills`, compat `.agents/skills` / `.claude/skills`,
    `.opencode/commands` / legacy `.opencode/command` → `@id` for skills, `/id` for commands
  - Personal home folders after project folders (project ids win): `~/.claude/skills` +
    `~/.claude/commands`, `~/.agents/skills` + `~/.codex/skills`, `~/.config/opencode/skills` +
    `~/.config/opencode/commands` / `command`.
- A terminal can host several harness sessions: scan every candidate under the focused app; a
  skill only one session provides wins, ambiguous matches break on window title flavor/path hint
  then majority flavor among the detected sessions.
- Never read skill file bodies, never log transcript text, never touch the network.
- Explicit spoken forms only: `use/run/... the <name> skill [to/for ...]`, `slash <name> ...`,
  leading `<name> ...`, trailing `<args> using/via/with the <name> skill`. Longest id wins.
- Deterministic fuzzy token tolerance (Jaro-Winkler + phonetic suffix): ASR slips like
  “vocal report” match `vocca-report`, and “next scale” matches the `vocca-next` suffix alias +
  phonetic `skill` suffix; single-token bare names stay exact; unrelated words fail; trailing
  sentence punctuation is trimmed from arguments.
- Frontmatter-only metadata (first 8 KB, never the body): `name` and description trigger phrases
  after “Triggers on”/“Triggers:” become aliases; an explicitly empty `arguments:` emits a bare
  invocation (no trailing arguments). Unique suffix aliases derived from hyphenated ids are added
  when they do not collide across the catalog.
- The rewrite runs on the final cleaned text after cleanup and before live-text commit/injection;
  live partials are replaced by the invocation at key-up. Fail-open; Secure Input / no focus
  refuse; dictation only (onboarding and conversation untouched).
- No Settings toggle in this slice; no semantic inference from descriptions (a known limit).

## Non-goals

- Semantic skill selection from arbitrary speech without naming the skill.
- Harness plugins, MCP tool calls, nested command directories.
- Desktop GUI harness bundles (Claude.app, ChatGPT.app) — only CLI harness process subtrees.
- Real-app verification (SMOKE only; keyless/headless tests cover the logic).
