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
- First-person body: `player.gd` instantiates `entities/player_body.tscn` at runtime
  as a visual-only `PlayerBody` (positioned from `_eye_height`, scaled with crouch).
  This dedicated scene deliberately has **no** `NpcCamera` or per-part regions: it has
  one body-wide `DamageRegion` on layer `8` with `damage_multiplier 1.0`. The head mesh
  is `cast_shadow = SHADOWS_ONLY`, so it is hidden from the camera but still casts
  shadows. `show_player_body` toggles it. The camera is pushed forward **10 cm**
  (`camera_forward_offset`) so looking down clears the placeholder chest.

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
- World item representation: `ItemDefinition.world_scene` is a per-item scene that
  supplies the visible meshes and a child `CollisionShape3D` named `Hitbox` (read by
  `WorldItem` for the world physics shape). If `world_scene` is null, `WorldItem`
  falls back to the built-in cube placeholder scaled by `world_size` and tinted by
  `color`; its box collision is sized from `world_size` at runtime too (existing
  cubes/keys/boxes use this fallback).
- Torch: `items/torch/torch_model.tscn` (shared model), `torch_world.tscn` (model +
  hitbox), `torch_viewmodel.tscn` (held variant). `items/definitions/torch.tres`.
  The tip's `StandardMaterial3D` is emissive and `cast_shadow` is **off**; an
  `OmniLight3D` sits at the tip center with dynamic shadows on (the brown handle
  still casts). One pickupable torch floats in `Room/BackRoom` at y=1.8.

### Entities, damage, and death

- `entities/entity.gd` is the shared NPC body controller.
- Humanoids use `entities/humanoid_body.tscn` (reusable default body):
  - Six cylinder visual parts: head, torso, two arms, two legs.
  - The torso top is lowered 10 cm (mesh height `0.55`, centre `y 1.025`) and squashed
    to half depth (`scale.z 0.5`). Its hitbox is a `BoxShape3D` `0.48×0.55×0.24`
    because Jolt rejects non-uniformly scaled cylinder shapes.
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
- Sight is gated by local illumination: `AIPerception._can_see` scales its effective
  distance/acuity range by `Illumination.get_visibility_factor(target)`. Pitch black
  (factor `0`) is invisible; self-luminous targets are always fully visible.
- Targets provide up to **4** sample points via `get_illumination_points()` (head,
  left, right, legs), an `albedo` reflectance, and a `self_luminous` flag.
- The AI debug panel is `debug/ai_debug_tool.gd`.

### World and other systems

- Doors: `doors/door.tscn`, `doors/test_doorway.tscn`; test door is keyed with brass
  and starts locked. The brass key pickup is in `main.tscn`. The test doorway sits in
  an opening cut into the main arena's south wall (z=+10).
- World layout: main arena is 20×20. A smaller 16×12 ceilinged back room
  (`Room/BackRoom`, z=10..22, x=±8) sits behind the south wall, reached through the
  test door (the door is rotated 180° so it swings into the back room).
- Environment volumes: `environment/environment_zone.tscn` (`EnvironmentZone`)
  replaces the old `AmbientZone`. Each zone supplies gameplay `ambient_lux` (default
  **0** outside all zones) and `ambient_db`; priority wins. `SoundManager.get_ambient_db_at`
  reads zones via `contains_point`. In `main.tscn` (`Environment` node): `OutdoorAmbient`
  covers the arena with `ambient_lux 0.5`, `IndoorAmbient` covers the back room with
  `ambient_lux 0.1`; both use `ambient_db 30`. `WorldEnvironment` ambient energy is
  **0**.
- Rendering GI: `WorldEnvironment.environment` currently has **SDFGI enabled**
  (`sdfgi_cascades 6`, `sdfgi_min_cell_size 0.23`, `sdfgi_bounce_feedback 0.6`,
  `sdfgi_y_scale` compact, `sdfgi_use_occlusion` on, ambient energy 0). Project setting
  `rendering/global_illumination/gi/use_half_resolution` is **true**. On the 11-year-old
  dev laptop this is roughly **13 FPS outdoors / 22 indoors** at 720p (60 was with flat
  ambient; 21/26 with the initial lower SDFGI settings). SDFGI is render-only: it has no
  script API to query illumination, so AI perception still uses the analytic
  `Illumination` sampler.
- Visual ambient fallback: `environment/environment_visual.gd` can drive a flat
  camera-zone ambient instead of GI. It is currently **disabled** via
  `Environment.enabled = false` (and keeps ambient energy 0). When enabled it finds
  the highest-priority `EnvironmentZone` containing the player and sets
  `ambient_color` / `ambient_lux × visual_fill_scale` on the WorldEnvironment. The zones
  remain in the scene as gameplay data (`ambient_lux`/`ambient_db`) for
  `Illumination`/`SoundManager` regardless of the renderer mode.
- Illumination: `environment/illumination.gd` (autoload `Illumination`) samples ambient
  + every `Light3D` in the `illumination_lights` group, with per-light shadow raycasts
  and brightness-based culling. Register any new light in that group. Light shadow
  raycasts use collision mask `1`; self-luminous colliders are ignored.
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
