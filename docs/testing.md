# FPSTest — Testing

There is currently no formal automated test suite. Prefer adding one for repeated
logic checks rather than using long interactive runtime sessions.

## Preferred order

1. `script_check` / focused LSP diagnostics on touched scripts.
2. Headless tests for deterministic gameplay logic.
3. One whole-project compile check (`lsp_project_diagnostics` or equivalent) at the
   end of the task.
4. Interactive runtime checks only for input, animation, collisions, rendering, or
   other behavior that cannot be validated headlessly.

## Headless test runner

When adding tests, use a `SceneTree` script under `tests/` and exit non-zero on
failure so CI and local commands can gate changes.

Example command shape:

```bash
godot --headless --path /path/to/fpstest --script res://tests/run_tests.gd
```

Do not add placeholder test files that do not actually run. If no runner exists,
say that verification was limited to focused checks and a project-wide compile
check.

## Interactive checks

- Keep runtime sequences short and targeted.
- Prefer one scripted setup plus a few assertions over many manual tool calls.
- Skip screenshots unless visual output is the thing being verified.
