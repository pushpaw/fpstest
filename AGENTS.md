# FPSTest — Agent Handoff

Read this before editing. This file is intentionally kept in the repository so a fresh
opencode/DeepSeek session can recover the project context without chat history.

## Project

- **Engine:** Godot **4.7.2**, Forward+, Jolt Physics.
- **Kind:** first-person 3D test/prototype project.
- **Main scene:** `main.tscn`.
- **Player:** `player.gd`.
- **Old advanced AI:** backed up under `backup/ai_complex/` as `.bak` files. Do not
  restore it casually; the active AI is the simpler priority system.

## Run

Install/open Godot 4.7.2 and open `project.godot`, or run it with:

```bash
/path/to/Godot_v4.7.2-stable_linux.x86_64 --path /path/to/fpstest
```

This machine uses:

```bash
/home/james/Downloads/Godot_v4.7.2-stable_linux.x86_64 --path /home/james/fpstest
```

`.godot/` is generated and ignored by Git. Let Godot recreate it after cloning.
The optional MCP config is `.mcp.json`; it is not required to run the game.

## Controls

- WASD: move; mouse: look; Space: jump.
- Shift: crouch; **Left Ctrl: walk**.
- E: interact. Tap for the default action; hold for the interaction menu when
  multiple actions exist.
- Z: hold/release world item; G: drop deployed equipment; Q: switch equipment slot.
- Tab: inventory; `R`: reload; `LMB` primary; `RMB` secondary; `V`: melee.
- Red cube + LMB/RMB: AI debug capture/clear (only while that tool is deployed).

## Current systems

### Player and interaction

- Camera-to-hit interaction limit is a true **1 m** (`PlayerInteractor.interaction_range`).
- Walk is **0.5×** running speed; crouch stacks on top.
- Interaction is component-based (`interaction/`): pickup, talk, door actions, loot.
- Hold-E menu is handled by `interaction/interaction_menu.gd` (autoload `InteractionMenu`).

### Items and equipment

- Data-driven items live under `items/`; `ItemDatabase` scans **top-level**
  `items/definitions/*.tres`.
- Inventory/equipment/UI are under `inventory/` and `equipment/`.
- Prototype weapon: `items/definitions/prototype_weapon.tres`.
  - Primary: 10 damage/pellet, 1 ammo.
  - Secondary: 2 pellets × 10 damage, 2 ammo.
  - Melee: 20 damage, key **V**.
  - Viewmodel animations live in `items/weapons/prototype_weapon_viewmodel.tscn`;
    attack clips are selected by `WeaponAttack.viewmodel_animation`.
- Impact flash/decal scenes are under `items/weapons/effects/`.
- Weapon sounds are placeholder `SoundDefinition`s with no streams (events only).

### Entities, damage, and death

- `entities/entity.gd` is the shared NPC body controller.
- Humanoids use `entities/humanoid_body.tscn` (reusable default body):
  - Six cylinder visual parts: head, torso, two arms, two legs.
  - Six non-solid `DamageRegion` hitboxes on physics layer **4** (bit value `8`).
  - Multipliers: head `4×`, torso/arms `1×`, legs `0.75×`.
- The solid movement collider remains a separate body collider.
- Hitscan/melee query damage regions first, then fall back to generic world/body hits.
- Death triggers at health `<= 0`:
  - AI and footsteps stop.
  - Corpse animation uses `entities/death_fall.tres` via `EntityDefinition.death_animation`.
  - The visual falls right 90° around a foot-level `DeathPivot`; final pose is held.
  - The normal interaction is replaced by corpse-container looting.
- Chudley has an `InventoryComponent` with a brown box.
- Chudley is currently **not afraid of the rat** (`humanoid_ai.tres` has empty
  `feared_tags`). Rat still fears humanoids.

### AI

Active AI is a simple priority selector in `entities/ai/entity_ai.gd`:

- Keeps `AIMemory`, `AIPerception`, and behavior resources.
- Behaviors: idle, wander, investigate, look-around, flee.
- No active feelings, temperament, novelty, hysteresis, or utility scores.
- Wander uses `AIProfile.walk_speed_multiplier` (`0.5`).
- Humanoid vision:
  - `NpcCamera` is attached to `HumanoidBody/Visual/HeadPivot`.
  - Vision FOV drives camera FOV from `AIProfile.sight_angle_degrees`; default humanoid is **75°**.
  - Perception uses the camera transform and a 3D view cone.
  - Head turn range is on `EntityDefinition.head_turn_range_degrees`; humanoid default **80°**.
  - `look_around` runs after a wander arrival: left → right → center over **4 s**.
  - The yellow 5% debug cone is shown only for the entity captured by the AI debug tool.
- The AI debug panel is `debug/ai_debug_tool.gd`.

### World and other systems

- Doors: `doors/door.tscn`, `doors/test_doorway.tscn`; test door is keyed with brass
  and starts locked. The brass key pickup is in `main.tscn`.
- Conversation system: `conversation/`; conversation state is in-memory only.
- Barks/sound: `bark/`, `sound/`; no audio streams are currently assigned.
- Localization: `localization/en.json`, `ja.json`.
- Pause/options: `pause_menu.gd`.
- Time of day: `time_of_day.gd`.

## Architecture conventions

- Prefer data-driven `Resource`s for items, definitions, profiles, attacks, sounds,
  behaviors, and regions.
- GDScript uses tabs and typed variables where practical.
- Do not add comments that merely restate code; short “why” comments fit the project.
- There is no navigation mesh. AI uses direct steering (`move_and_slide`).
- Keep the player's interaction/range, equipment, and interaction-component patterns
  consistent.
- MCP tools are available through `.mcp.json`; when available, use
  `lsp_project_diagnostics` for a whole-project compile check.

## Known caveats / not done

- No save/load system; conversation state is memory-only.
- No projectile damage path is configured yet.
- No actual audio streams; sound events are silent placeholders.
- No AI weapon use.
- Rats use the generic single-shape body and do not have a head camera/debug cone.
- The test door key pickup is on the floor and requires crouching/closer approach
  with the current 1 m camera interaction range.
- The advanced AI backup is reference only; do not reintroduce it without explicit
  user approval.
- `ERROR: NO GRAB` has occasionally appeared at game startup in logs; it is not
  currently blocking gameplay. Investigate before treating it as related to new work.

## Handoff checklist

Before changing systems:

1. Read `AGENTS.md` and inspect the relevant files.
2. Run the main scene and, if MCP is available, run whole-project diagnostics.
3. Update this file when a decision, control, or major system changes.
4. Keep `.godot/`, exported binaries, and local OS/editor files out of Git.

## Repository setup

Git should track project source, resources, `.uid` files, `.agents/`, `.mcp.json`,
tests/docs, and the intentional `backup/ai_complex` reference. Do not commit
generated `.godot/` state or exported binaries.
