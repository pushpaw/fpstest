# FPSTest — Agent Handoff

Godot **4.7.2**, Forward+, Jolt Physics; first-person 3D test project.
Main scene: `main.tscn`; player: `player.gd`.
Old complex AI reference: `backup/ai_complex/` (`.bak`) — do not restore without
explicit approval.

## Run

```bash
/path/to/Godot_v4.7.2-stable_linux.x86_64 --path /path/to/fpstest
```

Machine-specific paths live in `docs/workflow.md`.

## Read when needed

- `docs/systems.md` — player, interaction, items, entities, AI, world, caveats
  (source of truth for system behavior).
- `docs/workflow.md` — editing, localization, testing, token, Git, local paths.
- `README.md` — overview and full controls.

Do not re-read this file; it is injected at startup.

## Non-negotiables

- **Use the Godot MCP tools for project changes.** Direct edits to `.tscn`,
  `.tres`, `.gd`, `project.godot`, etc. are a last resort; if unavoidable, call it
  out explicitly. Use MCP for runtime/editor inspection too.
- Docs and plain text: use the repository edit/write tools. Never use Python for
  file edits.
- Do not add localized text unless explicitly requested. New text must still use
  `Localization.t(key, fallback)` or `display_name_key`.
- Prefer headless/focused checks over long interactive sessions; run one
  project-wide compile check at the end. Skip screenshots unless visual
  verification is genuinely necessary.
- Do not commit unless the user explicitly asks. Never commit `.godot/`, exports,
  local editor files, or temporary logs.

## Known noise

- `ERROR: NO GRAB` at startup is engine noise (X11 DisplayServer pointer grab
  fails when the game launches unfocused; capture recovers on click). Ignore
  it — not a project bug, do not chase it.

## Quick controls

WASD/mouse/Space move/look/jump; Shift crouch; Ctrl walk; E interact; Tab
inventory; F stow/draw; Q switch slot; R reload; LMB/RMB fire; V melee; Z
grab/drag; G drop. Full list in `README.md`.
