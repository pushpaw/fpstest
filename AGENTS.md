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
- Hold RMB while Z-holding: rotate the item/corpse with horizontal mouse movement
  (mouse look is suspended); rotation stops at world collisions and yaw speed is
  mass-limited. Large corpses and heavy items pivot at their grab-offset point;
  other held items and small corpses pivot at origin.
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

- **Use the Godot MCP tools for project changes; do not hand-edit project files
  unless strictly necessary.** This applies to creating as well as modifying
  scenes/nodes, properties, scripts, resources, project settings, autoloads,
  input maps, and signals. Use MCP for runtime/editor inspection too.
- **Direct edits to `.tscn`, `.tres`, `.gd`, `project.godot`, etc. are a last
  resort.** Only use edit/write/CLI when no MCP tool can do the job; if you are
  unsure, ask first. Never hand-edit a scene/resource while an equivalent MCP
  tool is available. If a direct edit is unavoidable, call it out explicitly.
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
  flee, attack. Investigate is novelty-gated: per-stimulus familiarity (sight and
  sound of the same source share a record) decays faster at close range, recovers
  when absent, and conversations give a big familiarity hit; enter/exit thresholds
  plus a switch margin provide hysteresis.
  No active feelings/temperament.
- Combat AI: damage carries an attacker, and any living attacker permanently makes
  the AI hostile. `AIAttackBehavior` chases, aims, and shoots with
  `AIWeaponComponent`, which uses the first weapon in the entity's inventory,
  reloads from ammo, applies hitscan/region damage, shows a hand-held model, and
  falls back to weapon melee/unarmed attacks. Combat skill is tuned per
  `AIProfile` (`max_aim_speed_rad_s`, `aim_error_radians`,
  `aim_error_per_meter`/`aim_error_start_distance`, `reaction_time`,
  `fire_rate_multiplier`, `burst_shots`/`burst_pause`, `damage_multiplier`).
  Chudley starts with the prototype weapon and 60 test rounds on weak values
  (1.4 rad/s aim, 0.09 rad error, 0.9 s reaction, 0.5x rate, 3-shot bursts, 0.6x
  damage); the AI debug panel shows HOSTILE, WEAPON, and SKILL rows.
- Player health: 100 HP with `take_damage(amount, attacker)`, `heal`,
  `is_alive`, `died`, and a bottom-left `PlayerHealthHUD` autoload. On death a
  terminal state locks inputs, clears item-use/hold/inventory/dialogue states,
  falls the player body and camera 90° right, hides `gameplay_ui`, and shows a
  full-screen red overlay through the `PlayerDeathScreen` autoload. No respawn yet.
- Humanoids use six-cylinder bodies with `DamageRegion` hitboxes (head 4×,
  torso/arms 1×, legs 0.75×) and a head camera; default humanoid FOV 75°, head turn
  80°, look-around after wander arrivals, mass 80 kg.
- Mass lives on `EntityDefinition.mass_kg` / `ItemDefinition.mass_kg`; `0` derives
  from collision-shape volume at `0.5 g/cm³` (`500 kg/m³`) via
  `physics/mass_util.gd`. Rotation yaw is mass-limited (`6 rad/s` at/below `20 kg`,
  `0.75` exponent falloff), so Chudley's corpse and BigBox turn slowly.
- Death falls right; small corpses are takeable and retain corpse identity data;
  large corpses are heavy ground-slide drags at 1/5 player speed. Dragged corpses
  and heavy items use the shared shape-rest collision resolver and stop at
  walls/objects. Z-held items and dragged corpses keep the equipped weapon stowed,
  restoring the previous stow state on release (shared equipment stow-state stack).
- Doors use inventory item Use for lock/unlock; locked attempts show a `*Locked*`
  bark above the handle. Hold-E menu code remains but is disabled.
- Keys are usable; brass key has a user-added real world model.
- `BigBox`: 80 cm dark-grey heavy box, ~256 kg derived mass, not pick-up-able but
  Z-draggable with corpse-style grab-offset drag; one at `(4, 0.4, 4)` in the arena.
- Heavy/corpse ground drags stay at support height (no clearance pop) and advance
  in short overlap-tested steps, stopping at other items/entities rather than
  stacking or tunnelling.

## Not done / caveats

- No save/load; corpse/conversation identity is memory-only. AI memory/novelty
  expose `get_save_data()` / `apply_save_data()` hooks, but nothing calls them yet.
- No projectile damage, real audio streams, or player respawn. Death is terminal
  until scene reload; AI weapons use hitscan/melee and a dead player is ignored by
  hostiles.
- No lockpick item exists yet; `lockpick` tag support is ready.
- Rats have no head camera/debug cone.
- Test key is on the floor; crouch with the current 1 m interaction range.
- Never commit `.godot/`, exports, local editor files, or temporary logs.
