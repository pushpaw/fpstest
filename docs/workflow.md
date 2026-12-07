# FPSTest — Agent Workflow

## Run and local paths

Open `project.godot` in Godot 4.7.2, or:

```bash
/path/to/Godot_v4.7.2-stable_linux.x86_64 --path /path/to/fpstest
```

This machine uses `/home/james/Downloads/Godot_v4.7.2-stable_linux.x86_64` and
`/home/james/fpstest`. `.godot/` is generated and ignored.

## Editing

- Use the Godot MCP tools for project changes (scenes, nodes, scripts, resources,
  project settings, autoloads, input maps, signals). Do not hand-edit `.tscn`,
  `.tres`, `.gd`, or `project.godot` unless MCP cannot do the job.
- Use the repository edit/write tools for docs and other plain text. If a direct
  project-file edit is unavoidable, call it out explicitly.
- Do **not** use Python for file edits.
- Prefer targeted edits over whole-file rewrites unless a rewrite is genuinely
  clearer.
- Read targeted line ranges or grep for symbols; avoid loading large files unless
  needed.
- `AGENTS.md` is injected at startup; do not re-read it unless it may have changed.
- Keep changes scoped; do not reformat unrelated files.

## Localization

- Do **not** add to `localization/en.json`, `localization/ja.json`, or other locale
  files unless the user explicitly asks for localization.
- New user-facing text must still be localization-ready:
  - use `Localization.t("some.key", "Temporary English")`, or
  - use a `display_name_key`/fallback pattern.
- Do not add translated strings on your own initiative.
- Temporary English fallbacks are fine; the key and lookup path are the important
  part.

## Testing and verification

There is currently no formal automated test suite. Prefer adding one for repeated
logic checks rather than using long interactive runtime sessions.

Preferred order:

1. `script_check` / focused LSP diagnostics on touched scripts.
2. Headless tests for deterministic gameplay logic.
3. One whole-project compile check (`lsp_project_diagnostics` or equivalent) at
   the end of the task.
4. Interactive runtime checks only for input, animation, collisions, rendering,
   or other behavior that cannot be validated headlessly.

When adding tests, use a `SceneTree` script under `tests/` that exits non-zero on
failure:

```bash
godot --headless --path /path/to/fpstest --script res://tests/run_tests.gd
```

Do not add placeholder test files that do not actually run. If no runner exists,
say verification was limited to focused checks and a project-wide compile check.

- Batch independent checks where possible.
- Keep runtime sequences short and targeted; prefer one scripted setup plus a few
  assertions over many manual tool calls.
- Never claim a test passed unless it was actually run.

## Token and context efficiency

- Keep status summaries short.
- Do not repeat large tool outputs or full files in the response.
- Avoid re-reading `AGENTS.md`; open `docs/` files only when relevant.
- Keep this repository's docs current instead of relying on chat history.
- Prefer a fresh session when switching to an unrelated feature.
- Do not use Python as a shortcut for simple edits.

## Git and repository

- Track source, resources, `.uid` files, `.agents/`, `.mcp.json`, docs, and the
  intentional `backup/ai_complex` reference.
- Do not commit `.godot/`, exported binaries (`.pck`, `.exe`, `.x86_64`, `.zip`),
  OS/editor files, or temporary logs.
- Do not commit unless the user explicitly asks.
- Keep `AGENTS.md` and `docs/` updated when systems, controls, or conventions change.

## Handoff

When starting a task:

1. Use the injected `AGENTS.md` context; do not re-read it.
2. Open only the relevant `docs/` reference.
3. Inspect the files involved.
4. Make a focused change.
5. Run the smallest meaningful verification.
6. Report the result briefly.
