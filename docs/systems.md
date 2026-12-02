# FPSTest — Systems Reference

This is the detailed project reference. `AGENTS.md` is the short startup file;
read this when working on a specific system.

## Project shape

- Godot **4.7.2**, Forward+, Jolt Physics.
- Main scene: `main.tscn`; player controller: `player.gd`.
- Old complex AI reference: `backup/ai_complex/` as `.bak` files. Do not restore
  it without explicit user approval.
- Autoloads: `MCPRuntimeServer`, `ItemDatabase`, `BarkManager`, `Localization`,
  `ConversationManager`, `AIDebugTool`, `SoundManager`, `WeaponHUD`,
  `InteractionMenu`, `ContainerUI`, `ItemUseController`.
- `.godot/` is generated and ignored. `.mcp.json` enables the optional MCP toolkit.

## Player and interaction

- Camera-to-hit interaction limit is a true **1 m**
  (`PlayerInteractor.interaction_range`).
- Walk is **0.5×** running speed; crouch stacks on top. Left Ctrl is walk.
- Interaction is component-based under `interaction/`: pickup, talk, doors, loot.
- Hold-E menu code exists but is currently disabled through
  `PlayerInteractor.interaction_menu_enabled = false`.
- First-person body: `player.gd` instantiates `entities/player_body.tscn` at runtime
  as a visual-only `PlayerBody`. It has no NPC camera or per-part regions; it has one
  body-wide `DamageRegion` on layer 8 with multiplier `1.0`. The head mesh is
  shadow-only. `show_player_body` toggles it; the camera is pushed forward 10 cm.
- F stows/draws the equipped weapon. Stowed weapons cannot fire, reload, or melee;
  Q still switches equipment slots.
- Inventory item Use flow lives in `interaction/item_use_controller.gd` (autoload
  `ItemUseController`). Inventory closes, weapon is temporarily stowed, LMB targets
  the world, RMB or reopening inventory cancels, and the prior stowed state returns.

## Items and equipment

- Data-driven items live under `items/`; `ItemDatabase` scans top-level
  `items/definitions/*.tres`.
- Inventory/equipment/UI are under `inventory/` and `equipment/`.
- `ItemDefinition.usable` exposes the inventory **Use** action. Keys are usable.
- `ItemDefinition.world_scene` supplies a per-item visual scene with a child
  `CollisionShape3D` named `Hitbox`; `WorldItem` copies that shape.
- If `world_scene` is null, `WorldItem` uses the built-in cube placeholder sized
  from `world_size` and tinted by `color`.
- `ItemDefinition.dropped_entity_scene` makes a dropped item spawn an Entity instead
  of a WorldItem. This is used by corpse items.
- `ItemDefinition.heavy` marks generic world items for ground-slide dragging.
- Prototype weapon at `items/definitions/prototype_weapon.tres`:
  - Primary: 10 damage/pellet, 1 ammo.
  - Secondary: 2 pellets × 10 damage, 2 ammo.
  - Melee: 20 damage, key V.
  - Viewmodel animation clips are selected by `WeaponAttack.viewmodel_animation`.
- Impact flash/decal scenes: `items/weapons/effects/`.
- Weapon sounds are silent placeholder `SoundDefinition`s (events only).
- Torch: shared `items/torch/torch_model.tscn`, world scene with hitbox,
  viewmodel, and `items/definitions/torch.tres`. The tip is emissive and shadowless;
  an `OmniLight3D` at the tip casts shadows. One torch is in `Room/BackRoom`.

## Entities, damage, death, and corpses

- `entities/entity.gd` is the shared NPC body controller.
- Humanoids use `entities/humanoid_body.tscn`:
  - Six cylinder visuals: head, torso, two arms, two legs.
  - Torso mesh top lowered 10 cm; torso hitbox is a BoxShape3D because Jolt rejects
    non-uniformly scaled cylinder shapes.
  - Six non-solid `DamageRegion` hitboxes on physics layer 4 (bit `8`).
  - Multipliers: head `4×`, torso/arms `1×`, legs `0.75×`.
  - Solid movement collider is separate from the damage regions.
- Hitscan/melee query damage regions first, then fall back to generic body/world hits.
- Death at health `<= 0`:
  - AI, barks, and footsteps stop.
  - `entities/death_fall.tres` rotates the visual 90° around a foot-level
    `DeathPivot`, then holds the final pose.
  - Normal interaction is replaced by corpse-container looting.
- Small corpses:
  - `EntityDefinition.corpse_pickup_enabled` + `corpse_item_id`.
  - The rat uses `dead_rat`; picking it up removes the entity and adds a unique item
    carrying `save_id`/inventory state in `ItemInstance.state["corpse"]`.
  - Dropping that item recreates the original entity scene in its dead pose and
    restores that identity data.
  - Small corpses can also be moved with Z like a world item.
- Large corpses:
  - Dragged with Z, follow the camera's horizontal aim, and stay on the ground.
  - Drag offset is captured at grab time so there is no snap.
  - Target is clamped to the player's 1 m interaction range.
  - Player speed is `0.125×` while dragging.
- Chudley has an `InventoryComponent` with a brown box and is currently not afraid
  of the rat (`humanoid_ai.tres` has empty `feared_tags`). The rat still fears
  humanoids.

## AI

Active AI is a simple priority selector in `entities/ai/entity_ai.gd`:

- Keeps `AIMemory`, `AIPerception`, and behavior resources.
- Behaviors: idle, wander, investigate, look-around, flee.
- No active feelings, temperament, novelty, hysteresis, or utility scores.
- Wander uses `AIProfile.walk_speed_multiplier` (`0.5`).
- Humanoid vision:
  - `NpcCamera` is attached to `HumanoidBody/Visual/HeadPivot`.
  - Vision FOV drives camera FOV from `AIProfile.sight_angle_degrees`; default
    humanoid is **75°**.
  - Perception uses the camera transform and a 3D view cone.
  - `EntityDefinition.head_turn_range_degrees` is **80°** for humanoids.
  - `look_around` runs after wander arrival: left → right → center over 4 s.
  - The 5% yellow debug cone is shown only for the AI debug target.
- Sight is illumination-gated through `Illumination.get_visibility_factor()`.
  Pitch black is invisible; self-luminous targets are always visible.
- Targets expose up to four `get_illumination_points()`, an `albedo`, and
  `self_luminous`.
- AI debug panel: `debug/ai_debug_tool.gd` (red cube tool).

## World and other systems

- Doors: `doors/door.tscn`; test doorway is keyed with brass and starts locked.
  It sits in the main arena's south wall. A locked-door attempt shows the shared
  `bark/locked_bark.tres` `*Locked*` bubble above the nearest handle.
- Door locking/unlocking is through inventory item Use, not the hold-E menu.
  A matching key or an item tagged `lockpick` toggles a fully closed lock.
  Keys are reusable; no lockpick item exists yet.
- Barks use `no_depth_test` so feedback text renders in front of world geometry.
- World layout: 20×20 arena; 16×12 ceilinged back room (`Room/BackRoom`) reached
  through the test door.
- Environment: `environment/environment_zone.tscn` supplies `ambient_lux` and
  `ambient_db`; `SoundManager.get_ambient_db_at` and `Illumination` read zones.
  `OutdoorAmbient` (lux 0.5) and `IndoorAmbient` (lux 0.1) live under
  `Environment`; both use 30 dB ambient. WorldEnvironment ambient energy is 0.
- Rendering: SDFGI enabled with tuned settings; half-resolution GI. On the dev
  laptop this runs roughly 13 FPS outdoors / 22 indoors at 720p. Flat camera-zone
  visual ambient fallback exists but is disabled (`Environment.enabled = false`).
- Illumination: `environment/illumination.gd` autoload samples ambient plus
  `illumination_lights` group lights with shadow raycasts. Register new lights.
- Conversation state is in-memory only (`conversation/`).
- Barks/sound: `bark/`, `sound/`; no audio streams assigned.
- Localization data lives in `localization/`, but do not add localized text unless
  explicitly requested. New text must use `Localization.t(key, fallback)` or
  `display_name_key` so localization can be added later.
- Pause/options: `pause_menu.gd`. Time of day: `time_of_day.gd`.

## Caveats

- No save/load; corpse/conversation identity is memory-only.
- No projectile damage path.
- No real audio streams.
- No AI weapon use.
- Rats have a generic single-shape body and no head camera/debug cone.
- The test-door key is on the floor and needs crouching with the 1 m range.
- `ERROR: NO GRAB` has appeared at startup historically; investigate if it blocks.
- Advanced AI backup is reference only.
