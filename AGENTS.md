# FPSTest — Agent Handoff

Short startup context. Read the relevant `docs/` file when changing a system; do
not re-read this file unless it may have changed.

## Project

- Godot **4.7.2**, Forward+, Jolt Physics; first-person 3D test project.
- Main scene: `main.tscn`; player: `player.gd`.
- Old complex AI reference: `backup/ai_complex/` (`.bak`). Do not restore it
  without explicit approval.

## Run

Open `project.godot` in Godot 4.7.2, or:

```bash
/path/to/Godot_v4.7.2-stable_linux.x86_64 --path /path/to/fpstest
```

This machine uses `/home/james/Downloads/Godot_v4.7.2-stable_linux.x86_64` and
`/home/james/fpstest`. `.godot/` is generated and ignored.

## Controls

- WASD/mouse/Space: move/look/jump; Shift: crouch; **Left Ctrl: walk**.
- E: interact; tap for default action. Hold-E menu is currently disabled.
- Z: hold/release world item or corpse; G: drop deployed equipment.
- Tab: inventory; F: stow/draw weapon; Q: switch equipment slot.
- R: reload; LMB: primary; RMB: secondary; V: melee.
- Inventory: choose a usable item, press Use, then LMB a world target; RMB cancels.
- Red cube + LMB/RMB: AI debug capture/clear.

## Documentation

- `docs/systems.md`: current player/items/entities/AI/world systems and caveats.
- `docs/workflow.md`: editing, localization, testing, token, and Git policies.
- `docs/testing.md`: verification order and headless-test guidance.
- `README.md`: short public overview.

## Working policies

- **Do not use Python for file edits.** Use the edit/write tools.
- **Do not add localized text unless explicitly requested.** New text must still be
  localization-ready via `Localization.t(key, fallback)` or `display_name_key`; do
  not add `en.json`/`ja.json` entries on your own.
- **Prefer headless tests** over long interactive runtime sequences. Run focused
  checks first and one project-wide compile check at the end.
- **Skip screenshots unless visual verification is genuinely necessary.**
- Read targeted ranges/symbols; avoid dumping whole files.
- Batch independent checks; do not run full diagnostics after every edit.
- Keep status summaries short. Do not repeat large tool outputs.
- Do not commit unless the user explicitly asks.
- Update `AGENTS.md`/`docs/` when a system, control, or decision changes.

## Current state

- Simple priority AI: memory/perception + idle, wander, investigate, look-around,
  flee. No active feelings/temperament/novelty.
- Humanoids use six-cylinder bodies with `DamageRegion` hitboxes (head 4×,
  torso/arms 1×, legs 0.75×) and a head camera; default humanoid FOV 75°, head turn
  80°, look-around after wander arrivals.
- Death falls right; small corpses are takeable and retain corpse identity data;
  large corpses are heavy ground-slide drags at 1/8 player speed.
- Doors use inventory item Use for lock/unlock; locked attempts show a `*Locked*`
  bark above the handle. Hold-E menu code remains but is disabled.
- Keys are usable; brass key has a user-added real world model.

## Not done / caveats

- No save/load; corpse/conversation identity is memory-only.
- No projectile damage, real audio streams, or AI weapon use.
- No lockpick item exists yet; `lockpick` tag support is ready.
- Rats have no head camera/debug cone.
- Test key is on the floor; crouch with the current 1 m interaction range.
- Never commit `.godot/`, exports, local editor files, or temporary logs.
