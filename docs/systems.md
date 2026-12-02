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
  `PlayerHealthHUD`, `PlayerDeathScreen`, `InteractionMenu`, `ContainerUI`,
  `ItemUseController`.
- `.godot/` is generated and ignored. `.mcp.json` enables the optional MCP toolkit.

## Player and interaction

- Player health: `player.gd` owns `max_health` (100), `health`, `take_damage`,
  `heal`, `set_health`, `is_alive`, and `apply_region_damage`. It emits
  `health_changed`, `damaged`, and `died`. There is no respawn flow yet.
- Player death: at zero health all movement/look/crouch inputs lock permanently,
  the player body and camera fall 90° right around a foot-level `DeathPivot`, and
  `PlayerDeathScreen` clears item-use/Z-hold/inventory/container/dialogue states,
  hides every node in the `gameplay_ui` group, and fades in a full-screen red
  overlay. Late UI close/deferred callbacks cannot re-unlock the dead player.
- `PlayerHealthHUD` is a bottom-left autoload bar that polls the player group and
  shows `HP current / max`, turning yellow/red as health drops and `DEAD` at zero.
  It is part of `gameplay_ui`, so the death screen hides it.
- Damage carries an optional attacker: `Entity.take_damage`,
  `Entity.apply_region_damage`, `DamageRegion.apply_damage`, and the player
  equivalents accept it. The player's weapon passes itself as the attacker.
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
  Q still switches equipment slots. F is ignored while a Z hold or item use is
  temporarily holding the weapon stowed.
- Z-holding a world item or dragging a corpse also stows the weapon for the whole
  hold; releasing Z restores the previous stowed state.
- `prevent_illegal_drop` still blocks releasing a normal item into the player.
  Heavy items are exempt because they cannot be picked up, so Z always lets go.
- Heavy items and large corpses share cursor-drag logic: the grab offset is
  captured at grab time (so the object does not snap to the cursor), then the
  target is clamped to the interaction range and collision-resolved.
- Ground-slid heavy items and corpses sit at support height with no extra lift,
  and advance in short overlap-tested steps. They stop at another world item or
  entity instead of stacking on it or tunnelling through it.
- Z targeting uses the crosshair ray hit within the 1 m range, so large objects
  are grabbed by their surface rather than their origin. The debug overlay also
  names Z-grabbable items that have no E interaction component.
- While Z-holding, hold RMB and move the mouse horizontally to rotate the item or
  corpse around its vertical axis. Mouse look is suspended during rotation.
  Rotation is applied in small steps and stops at the last angle that does not
  overlap world geometry, mirroring movement collision.
  Yaw speed is mass-limited: `6 rad/s` at or below `20 kg`, then a `0.75`-power
  falloff with a `0.05×` floor. Chudley (`80 kg`) turns at about `2.12 rad/s`;
  BigBox (`≈256 kg`) at about `0.89 rad/s`.
- Large corpses and heavy items rotate around the grab point captured in
  `_drag_offset` rather than their origin; the stored offset rotates with the
  body so the grabbed point stays stable. Other held items and small corpses use
  their origin (their normal hold pivot).
- Inventory item Use flow lives in `interaction/item_use_controller.gd` (autoload
  `ItemUseController`). Inventory closes, weapon is temporarily stowed, LMB targets
  the world, RMB or reopening inventory cancels, and the prior stowed state returns.
  Item use and Z hold share `EquipmentComponent.push_stow_state()` /
  `pop_stow_state()`, so overlapping modes restore the correct prior state.

## Items and equipment

- Data-driven items live under `items/`; `ItemDatabase` scans top-level
  `items/definitions/*.tres`.
- Inventory/equipment/UI are under `inventory/` and `equipment/`.
- `EquipmentComponent` tracks temporary stow requests by reason;
  `push_stow_state()` / `pop_stow_state()` restore the pre-request value when the
  last reason releases.
- `ItemDefinition.usable` exposes the inventory **Use** action. Keys are usable.
- `ItemDefinition.world_scene` supplies a per-item visual scene with a child
  `CollisionShape3D` named `Hitbox`; `WorldItem` copies that shape.
- If `world_scene` is null, `WorldItem` uses the built-in cube placeholder sized
  from `world_size` and tinted by `color`.
- `ItemDefinition.dropped_entity_scene` makes a dropped item spawn an Entity instead
  of a WorldItem. This is used by corpse items.
- `ItemDefinition.heavy` marks generic world items for ground-slide dragging.
- `ItemDefinition.mass_kg` sets explicit mass; zero derives it from the world
  collision shape volume at `0.5 g/cm^3` (`500 kg/m^3`) through
  `physics/mass_util.gd`. `WorldItem.get_mass_kg()` is the runtime accessor.
- `items/definitions/big_box.tres` is an 80 cm dark-grey heavy box with the
  `box`/`heavy` tags and a derived mass of about `256 kg`. It is not pick-up-able
  (`can_pick_up` stays `false`) but can be Z-dragged like other heavy items using
  the same grab-offset cursor drag as a large corpse. One instance (`BigBox`)
  sits at `(4, 0.4, 4)` in the arena, and it is player-collidable while resting.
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
- `EntityDefinition.mass_kg` sets explicit mass; `HumanoidDefinition` defaults to
  `80 kg`. `Entity.get_mass_kg()` falls back to the upright movement collider
  volume (not the fallen CorpseHitbox) at `0.5 g/cm^3`.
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
  - Dragged corpses use the same shape-rest collision resolver as held items.
- Large corpses:
  - Dragged with Z, follow the camera's horizontal aim, and stay on the ground.
  - Drag offset is captured at grab time so there is no snap.
  - Target is clamped to the player's 1 m interaction range.
  - Player speed is `0.2×` while dragging.
  - They also use the held-item collision resolver, so walls and collidable
    objects stop the corpse instead of being clipped through.
- `Entity.get_collision_shape_node()` returns the fallen `CorpseHitbox` shape
  when dead (the upright `Collision` is disabled on death), so dragging resolves
  against the body's real footprint. `get_collision_shape()` /
  `get_collision_extents()` expose it to the shared resolver.
- The resolver converts the selected CollisionShape3D to a transform relative to
  the source, and excludes the source plus all of its collision bodies/areas so
  a corpse cannot push itself around. The cursor ground ray also excludes the
  dragged corpse.
- Chudley has an `InventoryComponent` with a brown box, the prototype weapon,
  and a 60-round test-ammo stack. He is currently not afraid of the rat
  (`humanoid_ai.tres` has empty `feared_tags`). The rat still fears humanoids.

## AI

Active AI is a simple priority selector in `entities/ai/entity_ai.gd`:

- Keeps `AIMemory`, `AINoveltyMemory`, `AIPerception`, and behavior resources.
- Behaviors: idle, wander, investigate, look-around, flee, attack.
- No active feelings/temperament; prioritization is score-based with hysteresis.
- Hostility/combat:
  - Any living attacker that damages an entity makes its `EntityAI` permanently
    hostile (`notify_attacked`). Conversation locks still pause AI processing.
  - `AIAttackBehavior` scores high while the target is alive, tracks the last
    seen position, chases, faces the target, and shoots when it has line of sight.
  - `AIWeaponComponent` finds the first `WeaponDefinition` in the entity's
    inventory, owns its `WeaponState`, reloads from inventory ammo, applies
    hitscan/region damage with the entity as attacker, and builds a simple
    hand-held world model plus muzzle flash. Close range or dry guns fall back to
    the weapon melee attack, or unarmed damage when there is no weapon.
  - Combat skill comes from the `AIProfile` **Combat** group:
    `max_aim_speed_rad_s` (body + virtual aim tracking speed),
    `aim_error_radians` (base shot cone), `aim_error_per_meter` +
    `aim_error_start_distance` (extra error at range), `reaction_time`,
    `fire_rate_multiplier`, `burst_shots`/`burst_pause`, and
    `damage_multiplier`. Defaults are a capable baseline; higher aim speed,
    lower error, shorter reaction, and faster fire make an opponent deadlier.
  - Chudley uses deliberately weak humanoid values: `1.4 rad/s` aim,
    `0.09 rad` base error + `0.008 rad/m` past 4 m, `0.9 s` reaction, `0.5×`
    fire rate, 3-shot bursts with a 1 s pause, and `0.6×` damage.
  - Chudley turns hostile when damaged and uses the prototype weapon from his
    inventory. The AI debug panel shows HOSTILE, WEAPON, and SKILL rows.
- Novelty/familiarity (`entities/ai/ai_novelty_memory.gd`):
  - Long-lived per-stimulus records separate from the 8 s `AIMemory`. Keyed by
    source instance id for **both sight and sound**, so seeing an entity and
    hearing it share one familiarity record. Source-less sounds fall back to a
    position cluster.
  - Presets live in `AIProfile.novelty_by_tag`; humanoid values are player `1.0`,
    humanoid `0.6`, rat `0.35`, world item `0.5`, default `0.4`. Sound-first
    records use `novelty_sound_scale` (`0.6`); a later sighting of the same
    source raises the preset to the stronger sight value without resetting earned
    familiarity.
  - Repeated exposure decays familiarity at `novelty_decay_rate` (`0.12/s`)
    inside `novelty_close_range` (`2.5 m`), slower with distance. Absence past
    `novelty_absence_grace` (`1 s`) recovers it at `0.06/s`.
  - Any conversation end drops the player's familiarity by `0.75`, so Chudley
    loses interest after talking or roughly 6 s at close range.
  - Investigate starts at novelty `>= 0.5` but an engaged target is kept down to
    `0.3` (per-target latch). `behavior_switch_margin` (`0.15`) stops scores
    from flip-flopping between decision ticks.
  - `EntityAI.get_save_data()` bundles memory and novelty (with `apply_save_data`)
    so a future save/load can retain them; the save system itself is not wired
    yet.
  - `get_debug_snapshot()` exposes a `novelty` array; the AI debug panel renders
    it as a NOVELTY section.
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

- No save/load; corpse/conversation identity is memory-only. AI memory/novelty
  expose save-data hooks, but nothing calls them yet.
- No projectile damage path; AI weapons use the existing hitscan/melee attacks.
- No real audio streams.
- No player respawn; death is terminal until the scene is reloaded (inputs stay
  locked, gameplay UI hidden, red overlay active). Hostiles stop attacking a dead
  target.
- Rats have a generic single-shape body and no head camera/debug cone.
- The test-door key is on the floor and needs crouching with the 1 m range.
- Mass auto-derivation covers box/sphere/cylinder/capsule shapes; other collision
  shapes need an explicit `mass_kg`.
- `ERROR: NO GRAB` has appeared at startup historically; investigate if it blocks.
- Advanced AI backup is reference only.
