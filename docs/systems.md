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
  `ItemUseController`, `SaveManager`. `WeaponHUD` is a bottom-right ammo-only readout
  (`WeaponComponent.get_hud_text()` returns just the ammo count);
  `PlayerHealthHUD` is a bottom-left label showing only the current HP number
  (no bar, no maximum).
- `.godot/` is generated and ignored. `.mcp.json` enables the optional MCP toolkit.

## Player and interaction

- Player health: `player.gd` owns `max_health` (100), `health`, `take_damage`,
  `heal`, `set_health`, `is_alive`, and `apply_region_damage`. It emits
  `health_changed`, `damaged`, and `died`. There is no respawn flow yet.
- Fall damage: normal (non-climbing, non-swimming) airborne time tracks the
  peak feet height; landing deals `(fall_height - 5 m) * 10` damage via
  `take_damage` when the fall exceeds 5 m (`fall_damage_safe_height` /
  `fall_damage_per_meter`), so 5 m is safe and 15 m deals 100 damage (lethal
  at full health). Entering climbing or swimming resets the tracker. The
  `ClimbWall` test surface is 20 m tall and 2 m thick for height testing and
  uses the arena's shared `grid_10cm_material.tres`.
- Player death: at zero health all movement/look/crouch inputs lock permanently
  for that player instance; binding a new player instance (scene reload / save
  load) resets `PlayerDeathScreen`, hides the red overlay, and restores
  gameplay UI visibility,
  the player body and camera fall 90° right around a foot-level `DeathPivot`, and
  `PlayerDeathScreen` clears item-use/Z-hold/inventory/container/dialogue states.
  Death preserves the velocity at the moment of death: the dead body keeps
  moving (gravity still applies while airborne) until it hits a wall or is
  grounded after the death tween finishes, so a fatal long fall slams/skids
  into the ground instead of stopping dead in mid-air. On death the camera
  also gets a 10 cm keep-out box (`CameraKeepOut` Area3D, 10 cm half-extent):
  while dead, static-surface overlap lifts the camera so its center stays at
  least 10 cm above the surface, keeping the view frustum out of the ground.
  `PlayerDeathScreen`
  also hides every node in the `gameplay_ui` group and fades in a full-screen red
  overlay. Late UI close/deferred callbacks cannot re-unlock the dead player.
- Damage carries an optional attacker: `Entity.take_damage`,
  `Entity.apply_region_damage`, `DamageRegion.apply_damage`, and the player
  equivalents accept it. The player's weapon passes itself as the attacker.
- Camera-to-hit interaction limit is a true **1 m**
  (`PlayerInteractor.interaction_range`).
- Walk is **0.5×** running speed; crouch stacks on top. Left Ctrl is walk.
  Small ledges up to 0.10 m are stepped over automatically
  (`DropUtil.try_step_up`, used by the player and `EntityAI` when grounded;
  the player's height is `step_height`), so ground patches/thresholds do not
  block movement. Larger stairs should still use ramp geometry in the editor.
  The combined walk/crouch multiplier is snapshotted while grounded and
  frozen for the whole airborne period: a jump that starts crouched/walking
  keeps that speed cap until landing, and mid-air stance changes do not
  alter air control.
- Medium field (`medium/medium_field.gd`, autoload `MediumField`): sparse
  chunked voxel gas simulation over the whole map (0.25 m cells in 16³
  chunks, dense-grid chunk storage for active chunks only, staggered
  per-frame chunk updates (recently injected chunks prioritized but capped
  at half the per-tick budget so non-injected chunks cannot starve — a
  starved chunk's frozen velocity field stalls particles into lumps;
  budget scales with active count)). The solver core is native C++
  (`medium/native/`, GDExtension `MediumSolver`, built with
  `scons platform=linux target=editor` in that folder with godot-cpp cloned
  outside `res://`); `MediumField` is the GDScript wrapper owning the
  material registry, emitters, scent emission, and heat damage. Gaseous
  materials are keyed by `StringName`
  (`GasMaterial` resources in `medium/materials/` — smoke, fog, dense_gas —
  plus auto-created `scent_<save_id>` smells with zero extinction); each has
  extinction (sight), buoyancy (negative sinks), half-life, and diffusion scale.
  A shared velocity field (buoyancy, wind relaxation, drag, no pressure
  solve) advects concentrations with upwind + diffusion. `MediumEmitter`
  nodes inject material/heat; entities and the player emit their scent.
  Gameplay consumers: sight rays integrate optical depth, heat damages
  occupants, and `EntityAI` samples `scent_player` to investigate. Static
  geometry AABBs and water volumes rasterize as solid cells. Visuals are
  pooled billboard puffs (`MediumPuffRenderer`, spawn chance tapers with
  camera distance beyond 15 m and stops past 70 m, one combined
  velocity/heat/density sample per puff, puffs integrated on alternate
  frames, spawn scale/rise/spawn-chance tuned ×1.3/×0.7/×0.7) advected by the same field.
  On top of that, `MediumVolumetricRenderer` raymarches a 32³ soft-encoded
  texture (smoke/fog/dense_gas extinction-weighted channels + heat, rebaked
  around the camera every 2 s / 2.5 m of movement with prev/curr temporal
  blending in the shader so updates don't pop) in a 24 m box with sun
  forward-scattering, noise detail, ambient term, and scene-depth clipping.
  Smoke lighting is baked per voxel by the native solver at rebake time
  into a half-resolution texture (sun visibility via segment tests against
  blocker AABBs, omni tint distance-attenuated and occlusion-checked), so
  each smoke sample is lit by its own location's light, not the camera's.
  The ambient term is unchanged. Puff brightness uses single-point incident
  lux at the puff position — the brightest-of-points visibility factor
  reads sunlit when a probe point falls inside the ceiling slab.
  so gases read as true volumetric scattering/occlusion. The debug overlay
  shows native tick timings/chunk stats under the FPS readout. Smoke is
  tuned to rise as a thin fast column and pool at ceilings (buoyancy 1.6 +
  solver heat buoyancy, 30 s half-life, extinction 0.9, diffusion_scale
  0.55); chunk updates substep advection (≤50 ms steps) to cut numerical
  diffusion, and a ceiling-jet velocity rule under solid ceilings converts
  blocked upward flow into downhill horizontal flow along the ceiling. No
  separate convection model is needed for ceiling haze, though room-wide
  spread from a single torch still takes minutes (diffusion/jet limited).
  Smoke (`particle_transport`, currently the only such material) additionally
  uses particle-in-cell transport: the native solver spawns tracer particles
  at emitters, advects them per tick with the grid velocity field plus
  buoyancy/turbulence and axis-separated solid collision (particles slide
  along ceilings), and deposits concentration into the grid along their
  paths (decaying with the material half-life; not serialized — the grid is
  the save truth). This keeps the plume thin and fast-rising while deposits
  build a real ceiling layer; grid diffusion then levels the layer. Particle
  deposits spread to neighbors increasingly with particle age (young =
  concentrated at the source, old = diffuse), and particle weight decays
  faster than the grid half-life so deposits front-load near emitters.
  Puff billboards are unshaded but tinted per-puff by the illumination
  visibility factor at their position, so smoke dims in shadowed spaces.
  Puffs use a custom spatial shader (vertex-billboarded MultiMesh quads)
  that fades alpha by scene-depth difference (soft particles), so
  billboards blend into walls/ceilings without hard intersection edges.
  Blocker rasterization uses a cell-center test for static/water blockers
  (volume-overlap would dilate walls into nearby emitters and trap them),
  but volume-overlap for door blockers so sub-cell-thin panels/frames
  (0.045 m) still register at 0.25 m cells; door panels/frames are tracked
  as dynamic blockers refreshed at 2.5 Hz (affected chunks re-rasterized),
  so closed doors seal rooms and open ones flow. Particle/puff spawns
  landing in solid cells are skipped, and movement never enters a solid
  cell.
  Chunks (quantized) and the material registry serialize through save/load;
  scene changes clear the field. Test emitters: `SmokeSource` and
  `DenseGasSource` in `main.tscn`; torches emit smoke/heat from their `Tip`
  via a `SmokeEmitter` child in `torch_model.tscn`. Torch light is warm
  (~3200 K equivalent color set at runtime by `torch_flicker.gd`, which
  also runs a brightness-only guttering flicker; Godot does not persist
  `light_temperature` in `.tscn`) with soft shadows (`shadow_blur`
  4.0, opacity 1.0, light size 0.0 — any light size leaks light through
  walls/doors at grazing angles (and into shadow centers as donuts)) and a per-instance guttering flicker:
  energy/attenuation noise, small position jitter, flame-tip scale
  breathing, and smoke emission modulation.
- Birds (`environment/bird.gd` + `environment/bird_spawner.gd`, spawner node
  in `main.tscn`): purely ambient V-shaped silhouettes (unshaded dark boxes,
  1.8 m wingspan, each arm bending at its midpoint via elbow pivots). Groups
  of 1–3 spawn 150–220 m out at 60–100 m altitude every ~17–37 s (flocks
  overlap; hard cap 15 birds), cross the
  map along a wandering seek path (limited turn rate + sinusoidal heading
  noise, loose lateral/behind offsets), and despawn 320 m from origin. Wing
  animation cycles per bird: glides 4–6 s (slight dihedral), then flaps
  3–4 s at ~2.2 Hz with elbow phase lag. Birds have no perception, scent,
  collision, interactions, or save data; they are not in the `entities`
  group and never affect gameplay.
- Interaction is component-based under `interaction/`: pickup, talk, doors, loot.
- Hold-E menu code exists but is currently disabled through
  `PlayerInteractor.interaction_menu_enabled = false`. The hold threshold
  (0.3 s) is reused for hold-to-equip: holding E on an equippable world item
  (defined as a `WeaponDefinition` — bow, tinderbox, jerrycan, fire
  extinguisher, fluidics/AI debug tools, torch, prototype weapon, test
  grenade, bouncy ball; everything else — boxes, corpses, keys, ammo —
  is not equippable, enforced in both `_is_equippable` and
  `EquipmentComponent.equip()`) picks it up, unequips the current occupant of the
  deployed slot back to inventory-only, equips the new item there, and
  deploys the slot (unstows) unless a stow mode (swimming/climbing/item-use/
  death) is active. Tap E remains plain pickup; the prompt appends
  `Hold to equip (E)` for equippable items.
- `ItemUseController`'s bottom-center prompt label is the shared prompt
  element: while item-use targeting is active it shows the use/cancel text,
  otherwise it shows `PlayerInteractor.get_interaction_prompt_text()`.
  `DebugInteractCone` only draws the reticule and target name/distance labels.
  The interaction text is built from the same focused-target helpers used for
  input: Z `Hold`/`Drag` for a grabbable item/corpse, the first available E
  action (tap semantics while the menu is disabled), `Climb` when no
  interaction component is present, `Let Go` while climbing, and while an item
  or small corpse is held, `Throw (LMB)` (when `_can_throw_held()` /
  `_can_throw_corpse()` passes) plus `Release`. Keyboard controls are formatted
  from the live `InputMap` bindings. The prompt hides while input is locked or
  an interaction menu is open.
- First-person body: `player.gd` instantiates `entities/player_body.tscn` at runtime
  as a visual-only `PlayerBody`. It has no NPC camera or per-part regions; it has one
  body-wide `DamageRegion` on layer 8 with multiplier `1.0`. The head mesh is
  shadow-only. `show_player_body` toggles it; the camera is pushed forward 10 cm.
- F stows/draws the equipped weapon. Stowed weapons cannot fire, reload, or melee;
  Q still switches equipment slots. F is ignored while a Z hold or item use is
  temporarily holding the weapon stowed.
- Climbing: `WorldMaterialBody.climbable` geometry can be entered with E within
  interaction range (`PlayerInteractor._try_enter_climbing`). Entering stows the
  weapon (`climbing` stow reason), snaps the player to the surface offset by
  their hitbox support along the normal, and replaces normal movement: WASD
  moves in the surface plane (forward = up the surface), E cancels, and Space
  exits with `jump_velocity` along the surface normal. Leaving the surface
  (edge reached or raycast miss) exits to normal gravity — except at the top:
  detaching while moving up halts at the edge and polls; pressing forward again
  interpolates (0.35 s bezier, direct position) to a validated spot on top
  (0.2 m past the face plane, clamped by downward raycast), then exits like a
  manual cancel. E/Space during halt or interpolation cancels to a fall. From
  above a climbable surface, aiming down at its top face within range
  interpolates over the front edge into a descent (reverse mantle, then normal
  climbing down). `WorldMaterialBody.climb_face_normal` optionally restricts
  climbing/descent to one face (ClimbWall uses +Z). The
  state machine lives in `world/climb_component.gd` (`ClimbComponent`), shared
  by the player and NPCs tagged `can_climb` (Chudley); tagged NPCs auto-enter
  from `EntityAI` when movement toward an above/beyond target hits climbable
  geometry, stow their AI weapon while climbing, and follow the same
  halt/mantle rules (untagged entities like rats have no climb component).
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
- The debug overlay has unlabeled vertical edge meters (64 px top/bottom
  margins): light on the left, driven by
  `Illumination.get_visibility_factor(player)` (brightest sample point) with
  an ~80 ms fall, and sound on the right, driven by player-sourced
  `SoundManager` events scaled `loudness_db / 100` (prototype primary pegs)
  with a ~1.5 s VU-style fall and green→yellow→red coloring.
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
- Save/load (`save_system/save_manager.gd`, autoload `SaveManager`): named
  saves live in `res://saves/` as `<unix microseconds>.json` plus a 640 px PNG
  POV screenshot (duplicate display names allowed; blank shows `NO NAME`).
  A save captures the scene path, wall-clock system time, playtime (reverts on
  load), time-of-day, doors, world items, and entities (transform, health,
  dead state, inventory, AI weapon + stow, full AI data: memory, novelty,
  hostile/alert timers, behavior states), plus the player (transform, camera
  pitch, velocity, health, crouch, inventory, equipment slots/deployed/stowed,
  and Z-held item / dragged corpse relink). Saving requires the player alive
  and in solid-ground contact (footprint probe below the feet). The pause
  Save/Load submenu lists saves most-recent first (system time and `H:MM`
  playtime under the name, screenshot in the preview pane), defaults to the
  newest, loads on double-click after an “unsaved progress will be lost”
  confirm, and confirms deletes. Loading reloads the saved scene, applies the
  data, and unpauses.

## Items and equipment

- Data-driven items live under `items/`; `ItemDatabase` scans top-level
  `items/definitions/*.tres`.
- Definitions vs instances (not duplicates): `items/definitions/<item>.tres`
  is the `ItemDefinition` design template (id, names, tags, and which scenes
  to spawn). `items/instances/<item>.tres` is a pre-authored `ItemInstance`
  (definition + carried state such as quantity) used as the placed-pickup
  template in scenes; `WorldItem._ready` deep-duplicates it per placement,
  so the shared file is never mutated. Item scenes:
  `<item>_model.tscn` is the canonical visual (meshes, lights, emitters),
  instanced by `<item>_world.tscn` (adds the `Hitbox` collision shape for
  ground/dropped items) and `<item>_viewmodel.tscn` (held transform). Edit
  visuals in the model scene only; the shells contain no visual content.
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

## Throwing

- LMB throws through `PlayerInteractor._handle_throw_input`: a Z-held world item
  or small corpse takes priority; otherwise the equipped throwable is thrown.
  The same click does not also fire the weapon. It requires captured mouse,
  unpaused game, unlocked input, and no active item use or interaction menu.
  Throwing a held item or small corpse clears the hold and drag state.
- `Player/Throw` runs `items/throw/throw_component.gd` (`ThrowComponent`).
  `Entity._setup_throw()` auto-creates it as `Throw` for humanoids. Public calls:
  `throw_equipped()`, `throw_inventory_item(instance)`,
  `throw_world_item(world_item)`, and `throw_object(payload, trajectory_override,
  behavior_override)` for generic `Node3D` payloads. Signals: `threw(payload,
  thrown_object)` and `throw_failed(reason)`.
- Equipped throws require the item to still be in the inventory and
  `ItemDefinition.throwable`. Stacked items throw one unit (`_take_one`) and
  restore the instance if launch fails.
- Heavy items (`ItemDefinition.heavy`, e.g. BigBox) are not throwable:
  `_is_throwable` rejects them, `_can_throw_held` ignores them, and direct
  world/object throws fail with `too_heavy`.
- Launch uses the camera aim origin and `-camera.basis.z` direction. Equipped
  and generic payloads spawn at the held-item distance (`spawn_distance` 0.6 m,
  or the owner's `PlayerInteractor.hold_distance` when present, clamped by
  `min_spawn_distance` 0.2 m); a Z-held world item or small corpse launches
  from its exact current held position, so there is no visible jump. The
  payload is then
  reparented under `../../WorldItems` (fallback: owner's parent or current
  scene). Initial velocity adds the thrower's current
  `CharacterBody3D.velocity`, so running and jumping carry into the throw.
- `ThrowTrajectory` sets `speed` (default 6 m/s), `gravity_multiplier` (default
  1.0 on project `physics/3d/default_gravity`), optional `use_project_gravity`
  and explicit `gravity`, and `upward_speed`. Per-item
  `ItemDefinition.throw_trajectory` wins over the component's default;
  `throw_object` can pass an override.
- `ThrownObject` sweeps the payload's collision shape each physics tick with
  collision mask `11` (world layer 1, `WorldItem` layer 2, `DamageRegion` layer 8),
  excluding the thrower and payload. On contact it reflects the velocity across
  the surface normal and keeps flying; retained speed is the product of the
  payload coefficient (`ItemDefinition`/`EntityDefinition.bounce_restitution`
  via `get_bounce_restitution()`, default 0.7) and the surface coefficient
  (collider ancestor `get_surface_bounciness()`, then assigned `WorldMaterial`
  via `WorldMaterials.query_assigned`, then `bounce_restitution` /
  `PhysicsMaterial.bounce`, default 0.7), up to `max_bounces` 6 — existing
  content therefore bounces at a combined 0.49 instead of 0.55. When the
  normal impact speed is at most
  `min_bounce_normal_speed` (0.7 m/s) or bounces/lifetime run out, it applies
  the behavior, emits `impacted(data)`, then settles the payload through the
  normal drop path (`WorldItem.snap_to_surface` / `DropUtil.snap_to_surface`).
  Every contact (each bounce and the final settle) also emits a `SoundManager`
  sound event at the contact point so NPC hearing can perceive it: the gain
  scales with normal impact speed relative to launch speed, using the assigned
  surface material's collision sound when set, else the behavior's sound when
  set, else `item_drop.tres`; assigned-material collisions also carry the
  material id as a sound-event tag. Current definitions
  have no stream, so these are event-only triggers with no audible SFX yet. It
  expires after `max_lifetime` (10 s) and uses `settle_clearance` 0.02 m.
- `ThrowImpactBehavior` is a resource: optional `effect_scene`, `sound` +
  `sound_gain_db`, flat `damage`, optional `damage_radius` (0 damages only the
  hit collider), and `damage_collision_mask` (default 9 = layer 1 + layer 8).
  Damage goes through `DamageRegion`/`Entity` and the thrower is the attacker.
  Default `items/throw/impact_flash.tres` uses the weapon impact effect and
  `item_drop.tres` sound.
- `WorldItem.begin_throw()` / `end_throw()` track `is_thrown`; thrown items
  disable their solid player collision, then settle and become normal pick-up
  items again.
- Bouncy ball: sphere world item (`items/bouncy_ball/bouncy_ball.tscn`,
  `bounce_restitution` 0.95, throwable and equippable like the grenade). One
  sits at `WorldItems/BouncyBall` in the arena.
- Test grenade: `items/definitions/test_grenade.tres` (throwable, stack 5,
  `world_size` 0.12, mass 0.4) with `default_trajectory.tres` and
  `impact_flash.tres`. `inventory/player_inventory.tres` grants one; it is not
  auto-equipped.
- Fire extinguisher: throwable sphere (`items/definitions/fire_extinguisher.tres`,
  `items/fire_extinguisher/fire_extinguisher_world.tscn`) replacing the old
  RedCube pickup. Its `BreakingGasBehavior` (break_on_impact) deletes the
  payload on first contact and spawns a `MediumEmitter` emitting the dense,
  heavier-than-air `carbon_tet` material for 10 s, tapering off over
  the next 10 s; the gas then decays (5 s half-life) and disperses.

## Entities, damage, death, and corpses

- `entities/entity.gd` is the shared NPC body controller.
- `EntityDefinition.mass_kg` sets explicit mass; `HumanoidDefinition` defaults to
  `80 kg`. `Entity.get_mass_kg()` falls back to the upright movement collider
  volume (not the fallen CorpseHitbox) at `0.5 g/cm^3`.
- Humanoids use `entities/humanoid_body.tscn`:
  - Visuals: tall cube head (yaw/pitch reads clearly), cylinder torso, arms,
    and legs.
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
  - Z-held small corpses use the same hold/release/throw paths as world items:
    full camera-forward hold at `hold_distance` resolved against geometry, Z
    releases with a downward sweep settle, and LMB throws from the exact held
    position. Large corpses keep the ground cursor-drag.
- `Entity.start_dead` places an entity in its final death pose on spawn (used
  by the arena's pre-killed rat at `Entities/DeadRat`).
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
- Watcher (`entities/definitions/watcher.tres`, profile `watcher_ai.tres`
  with `watcher_mode`): stationary test NPC for visibility checks. It
  sweeps its head ±60° while scanning; when the player becomes visible
  (perception already integrates smoke optical depth into sight range,
  so dense smoke blocks it) it barks `intruder` ("INTRUDER!") once and
  head-stares at the player (slewing at aim speed, pre-turning from
  peripheral detection); losing sight for >0.75 s cancels the alert
  and resumes scanning. It also barks "huh?" when it catches the player
  peripherally or hears a player-generated sound, turning its head toward
  the sound to investigate — as do other `high_interest` profiles. No movement, novelty, smell, or other behaviors.
  Its head is a "follow-me eye" bucket (`world/watcher_bucket_head.gd`
  mounted on the head pivot, placeholder meshes hidden): hollow vase-
  profile cylinder, emissive red bottom disk, black pupil disk in front.
  Dimensions are solved so the pupil is fully visible only within the
  50° fovea (tan30° = (rim−pupil)/depth) and the red bottom only within
  ~85° (inside the peripheral cone; a forward-facing bucket physically
  cannot show its bottom beyond ~90°).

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
- NPC weapons can stow like the player's: `AIWeaponComponent` mirrors the
  equipment stow stack (`is_stowed`/`set_stowed`/`toggle_stowed`/
  `push_stow_state`/`pop_stow_state`, `stowed_changed` signal, weapon model
  hidden while stowed, primary/melee gated). Swimming auto-stows via the
  `swimming` reason; `Entity.is_weapon_stowed`/`set_weapon_stowed`/
  `toggle_weapon_stowed` delegate to it.
- NPC interaction parity (`entities/npc_interactor.gd`): on decision ticks,
  entities run the nearest in-range, roughly-ahead `InteractionComponent`
  (pickups, corpse pickup, door toggle/unlock with their key; talk/loot UI and
  pick-lock are player-only). Picking up a weapon auto-equips it
  (`AIWeaponComponent` follows inventory `item_added`/`item_removed`), and
  `Entity.use_item_on` calls a target's `use_item` (e.g. key on a door).
  Pickups first look at the item: the head turns/pitches toward it
  (`Entity.look_at_point`, clamped by head turn/pitch ranges) and dwells
  0.4 s facing it before executing; the head resets after a successful pickup.
  Pickups are also desire-gated (`Entity.wants_item`): humanoids only seek
  weapons when threatened (attacked, or seeing a rat — which also makes that
  rat their hostile target and barks the `aah` alarm line) and unarmed, via
  `AIArmBehavior`; other items have no desire yet.
  Pickups also reuse combat acquisition: the item must be perceived
  (`AIPerception.is_visible`) and the aim reticule must slew onto it at the
  profile aim speed (`max_aim_speed_rad_s`) before the dwell counts. Alerts
  expire after `alert_timeout_seconds` (8 s) without a re-trigger (attacked,
  seeing a rat/hostile): the weapon auto-stows (`alert` stow reason) and the
  humanoid barks relief (`whew`), or victory (`victory`) when it killed/saw a
  kill during the alert or still sees a trigger corpse. Damage-based hostility
  is permanent and survives alert expiry; sight-based hostility clears.
- Novelty/familiarity (`entities/ai/ai_novelty_memory.gd`):
  - Long-lived per-stimulus records separate from the 8 s `AIMemory`. Keyed by
    source instance id for **both sight and sound**, so seeing an entity and
    hearing it share one familiarity record. Source-less sounds fall back to a
    position cluster.
  - Presets live in `AIProfile.novelty_by_tag`; humanoid values are player `1.0`,
    impact `0.9`, humanoid `0.6`, rat `0.35`, world item `0.5`, default `0.4`.
    Sound-first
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
  - Humanoids bark `novelty_bark_id` (`huh` -> "Huh?" in Chudley's set, weight 0
    so timed barks never pick it) the first time a sight/sound creates a novelty
    record at or above `novelty_bark_threshold` (`0.5`), rate-limited by
    `reactive_bark_cooldown`. Non-humanoids never novelty-bark.
  - Timed (random) humanoid barks use double the definition interval, only
    fire while the AI is idle and not hostile (otherwise the timer simply
    reschedules), and any scripted/reaction bark via `say_bark()` resets the
    countdown so a random bark never closely follows a reaction bark.
  - `EntityAI.get_save_data()` bundles memory and novelty (with `apply_save_data`)
    so a future save/load can retain them; the save system itself is not wired
    yet.
  - `get_debug_snapshot()` exposes a `novelty` array; the AI debug panel renders
    it as a NOVELTY section.
- Wander uses `AIProfile.walk_speed_multiplier` (`0.5`).
- Humanoid vision:
  - `NpcCamera` is attached to `HumanoidBody/Visual/HeadPivot`.
  - Foveal (central) cone is `AIProfile.sight_angle_degrees` (humanoid
    **50°**); it no longer follows the render camera FOV. Around it sits
    a peripheral cone (`peripheral_angle_degrees`, default **160°**) at
    reduced acuity range (`peripheral_acuity` 0.45×).
  - Perception uses the camera transform and a 3D view cone.
  - `EntityDefinition.head_turn_range_degrees` is **80°** for humanoids.
  - `look_around` runs after wander arrival: left → right → center over 4 s.
  - Debug cones (captured AI only): foveal cone (yellow) at full sight
    range and peripheral cone (orange, 160°, acuity-reduced range) at
    half the foveal opacity; both fade alpha to zero with range.
  - Peripheral-only detections are logged as generic `peripheral` memory
    entries (position/time only, "unknown") and never emit sight/novelty
    identification. After ≥2 scans, an attention roll (distance/motion/
    creature weighted; always for `high_interest` profiles) may catch the
    stimulus: the head slews toward it (at the profile's combat
    `max_aim_speed_rad_s`, clamped to head range,
    2.5 s slew cooldown, 8 s per-stimulus suppression hysteresis),
    replacing the generic entry once centrally seen. Caught living
    creatures may provoke the novelty "huh?" bark (shared bark cooldown);
    non-creature novelty barks are suppressed. Identification after a
    slew familiarizes the stimulus (novelty −0.65) unless high-interest.
    Watchers ignore the attention path (their scan/stare branch owns the
    head) and only alert on central sight.
- Sight is illumination-gated through `Illumination.get_visibility_factor()`.
  Pitch black is invisible; self-luminous targets are always visible.
  Non-sun light falloff keeps the quartic window inside range plus an
  exponential tail beyond it (never hard-zero; many distant torches sum).
  Rendered omni ranges were extended to match the longer reach (torch
  10 m, burning-object fire light 10 m); the renderer still cuts those
  lights hard at their new ranges, where the visibility tail continues.
  Occlusion raycasts use mask 3 (world layer 1 + item layer 2), so item
  geometry (e.g. a torch's own stick) blocks sampled light correctly; the
  former blanket self-luminous exemption is gone — targets exclude their
  own RIDs instead.
- Targets expose up to four `get_illumination_points()`, an `albedo`, and
  `self_luminous`.
- AI debug panel: `debug/ai_debug_tool.gd` (red cube tool).
- Fluidics debug panel: `debug/fluidics_debug_tool.gd` (blue cube, tagged
  `fluidics_debug_tool`; autoload `FluidicsDebugTool`). While deployed, LMB
  toggles the volumetric layer and RMB toggles puff billboards independently,
  for diagnosing smoke rendering issues. Panel also shows particle/chunk
  counts and the volumetric renderer's sun-reach scalar.

## World and other systems

- Doors: `doors/door.tscn`; test doorway is keyed with brass and starts locked.
  It sits in the main arena's south wall. A locked-door attempt shows the shared
  `bark/locked_bark.tres` `*Locked*` bubble above the nearest handle.
- Map teleport doors: a `Door` with `teleport_scene_path` set teleports instead
  of opening on toggle (prompt reads "Enter"): fade to black via the scene's
  `SceneFader` (`world/scene_fader.gd`, CanvasLayer present in both maps),
  `change_scene_to_file`, then the new scene's fader spawns the player at the
  `TeleportArrival` (`world/teleport_arrival.gd`, group `teleport_arrival`)
  matching `teleport_arrival_id`, facing the marker's forward, and fades in.
  The fade uses a linear-burn screen shader (`base + blend − 1`, blend
  sweeping white→black so highlights crush first; the sampled base is
  clamped to [0,1] first so HDR-bright pixels can't leak through at full
  burn) on an always-visible top-layer (1000) overlay with a plain black
  backing rect synced to the burn value (covers any frame where the shader
  rect doesn't draw, e.g. first-use compile after a scene swap), with a
  ~200 ms hold at black after arrival before fading back in, so no UI
  flashes through the transition.
  Pending spawn state is static on `SceneFader` (cleared by save/load).
  The door also captures the player record via `SaveManager._collect_player`
  before switching and the fader reapplies it (`_apply_player`) on arrival —
  inventory, equipment, health, and crouch carry across teleports (position,
  yaw, pitch, and velocity reset to the arrival marker). Z-held items and
  dragged corpses do not cross (their records reference old-scene nodes).
  Marker Y is player-origin height (~1.0), never floor level. The dark room's
  far-wall door (`doors/teleport_doorway.tscn`, instance `TeleportDoorway` at
  arena z=21.65) leads to `indoor_test.tscn`; its near-wall return door
  (`doors/teleport_doorway_back.tscn`, instance `ReturnDoorway`) leads back.
  `indoor_test` is a 24×20×5 m room (vs the 16×12×4 dark room) with four wall
  torches and five rats. Its floor fog is a `GasFillVolume`
  (`world/gas_fill_volume.gd`): an AABB (23×0.55×19 m at the floor) filled
  to a target average density of `ground_fog` (carbon-tet buoyancy,
  ~86400 s half-life so it accumulates and clings to the floor). Every
  0.25 s it probes a 1 m grid for the volume average and injects the
  deficit × 0.5 distributed over a uniform 0.75 m grid, in maintain mode —
  even coverage across the whole floor instead of a center clump, and
  leak/diffusion losses are topped up. `maintain=false` makes it one-shot.
  It also has three tall narrow windows in the far wall glazed with glass panes
  (solid to the player, shadowless so moonlight enters), and fixed moonlight
  (dim blue directional + dark procedural night sky with its moon disc —
  `sun_angle_max` 5°, at visual infinity aligned with the light; no
  `TimeOfDay` node, so scrolling does not change it). Glass panes sit on
  collision layer 4 so they block the player but not the Illumination
  sampler's mask-1 occlusion raycasts (layer-1 glass made moonlight read
  as fully occluded) or the medium solver's baked sun visibility. Save/load is already scene-generic (`scene_path`
  saved; load switches scene), so saves work across maps. Future chunked
  streaming would replace the full scene swap behind the same fader/arrival
  interface. Each scene's full state is snapshotted on teleport-out
  (`SaveManager._collect_save_data`, kept in `SceneFader._scene_snapshots`
  keyed by scene path) and restored on teleport-in via `_apply_save_data`,
  so doors, items, entities, and medium persist per-map across trips;
  snapshots clear on save/load. During the fade-out the door panel swings to 10% open; knobs turn
  with door progress generally (`rotation.z = -1.2 * eased` in
  `_apply_panel_transform`). Teleport doorways use `open_angle_degrees = -90`
  so the panel cracks toward the player instead of into the wall. Both
  teleport doorways are embedded in real wall openings (segmented walls
  with lintels plus a dark recess box just behind the panel), matching the
  TestDoorway construction.
  Note: scene files copied from another scene must get fresh gd_scene UIDs or
  `change_scene_to_file` loads the cached original scene.
- Fire: combustibles (`world/combustible_component.gd`, ignited/spread by
  `world/fire_system.gd`) burn fuel, inject heat/smoke into the medium field
  (combustion uses the direct-deposit `smoke_direct` clone — the
  particle-transported `smoke` starves once the global particle pool
  saturates),
  and char when spent; smoke rate, heat rate, flame visual scale, and light
  energy all scale with burn intensity. Burn properties per material/
  definition: `fuel_amount` (abstract fuel units, formerly
  `fuel_seconds`), `burn_rate` (peak intensity driver and consumption
  multiplier — wood 0.55 smolders long, carpet 1.8 flares and burns out
  in seconds; intensity tapers with √fuel fraction and effective burn
  rate scales with local grid heat, clamped 0.75–1.8×), and
  `flammability` (ignition exposure rate, and grid-heat instant-catch
  threshold ∝ flam^-0.7 — wood 0.35 needs prolonged exposure/high
  heat, carpet 1.2 catches easily). Spitting embers only ignite
  flammability ≥ 0.5 directly (carpet yes, wood no); corpses burn at
  0.15× definition flammability. Fuel puddles evaporate (decal shrinks
  ∝ √remaining fuel) as they burn and leave a char decal on burnout. The component `FireLight` is
  `top_level` and placed globally each tick (the component is a plain
  `Node`, which breaks the transform chain for child Node3Ds — otherwise
  fire lights sit at the world origin); it starts hidden and is only
  visible while burning (a visible energy-0 shadow omni per unburned
  object otherwise stays in the renderer light list and tanks FPS when
  a pour lays many deposit puddles). The flame visual is billboard quads
  (plain flame-temperature-colored rectangles pending real textures,
  emissive via HDR ×2.5 albedo/emission so they bloom):
  three anchored at the origin oscillating in height and skew (roll), plus
  a recycled rising set that climbs, rotates in plane, grows and fades;
  both sets are camera-facing (manual basis built from pre-scaled axes —
  `Basis.scaled()` mixes axes in this build) and sized by intensity. Ignition is hybrid: grid heat over threshold,
  proximity to burning neighbors, torch flames (heat emitters), or spitting
  embers landing on them (below). Torches have an explicit lit/unlit state
  (`TorchFlame` on the torch model): lit gates the flicker light, tip
  smoke/heat emitter (`active`), emissive tip mesh, and ember channel.
  A lit torch goes out when its tip is submerged or carbon-tet density
  there exceeds 0.08 (extinguishers douse torches); an unlit torch
  reignites only from external sources within reach — field heat > 1.5,
  a lit flame within 1.0 m, or a burning object within 1.2 m — and the
  lit state serializes in saves (`torch_lit` per world item). A lit
  torch never ignites its own combustible component (own-tip heat,
  grid heat, and own spitting embers all skip owners with a lit flame;
  external fire still can). `EmberSystem` (`world/ember_system.gd`,
  autoload)
  spawns two pooled MultiMesh point sets from every flame, burning
  combustibles and lit torches alike, rates ∝ strength: rising embers
  (small, lazy sinusoidal sway, 2–5 s life, fading red) from all flames,
  and spitting embers (larger, ~0.5/s/source, ballistic arc, vanish on
  surface contact and ignite the nearest flammable within reach) from
  burning objects only — torches never spit. Lit torches also show the
  fire billboards at a small region size (0.22 m), driven through a
  passive external-flame component (`set_external_flame`) so the torch
  item's own fuel component stays unignited. Flammability comes from WorldMaterial (surfaces), ItemDefinition (items),
  and EntityDefinition (corpses, added on death). Burning is suppressed
  (fuel paused, reignites when clear) while submerged or enveloped in
  carbon_tet above threshold; rain suppression TODO with weather. Fuel
  Liquid puddles are generic: `Puddle` nodes carry a `PuddleLiquid`
  resource (fuel/water/blood under `world/liquids/`) and render as a Decal
  conformed to the surface, growing in radius (to `max_radius`, 0.5 m) as
  liquid is added; pouring onto an existing same-liquid puddle within
  0.7 m merges instead of spawning a new one. The tinderbox (5×8×3 cm,
  beside the fuel can at spawn) is equippable; primary fire spits a
  single ballistic ember lobbed underhand from hip height (2.5 m/s with
  an upward bias off the aim direction, 0.3 s cooldown), igniting flammables
  on contact like other spitting embers. The placeholder bow (beside the
  tinderbox at spawn) is a `WeaponDefinition` with INVENTORY arrows
  ammo (no attack resources — `PlayerInteractor` owns the nock/draw/
  release cycle and consumes the arrow; `WeaponComponent` guards bow
  mouse input so the shared HUD readout reports the count): holding LMB nocks over 0.6 s
  (releasing during the nock reverses the animation and cancels without
  spending ammo), then draws over a further 1.6 s to full draw; movement is
  capped at walk speed (Left Control multiplier) throughout the nock and
  the draw, however long the draw is held. Releasing during the draw
  consumes one arrow from inventory (20 carried at start, plus loose
  arrow pickups by the bow) and looses a ballistic arrow at 5–33 m/s
  scaled by draw^1.4. Arrows segment-raycast each physics tick: at 25%
  draw or below they bounce off with no damage; above that they embed by
  draw (10% of arrow length at half draw, 40% at full draw) and deal
  30 × draw^1.4 damage to the first entity hit, with a small random
  angular error on every shot (~1–2 cm deviation at 10 m, spawned on
  the launch line ahead of the eye so the tail never crosses above
  the camera on steep close shots) so arrows
  don't stack longitudinally. Arrows embedded in static geometry
  become pickable arrow WorldItems; an arrow striking a stuck arrow
  directly breaks it via the generic `WorldItem.break_item()` hook
  (emits `broken`, then frees — future gibs/debris attach there).
  Arrows embedded in an entity attach to its visual root, so they
  follow the death fall and stay with the corpse; arrows embedded in
  a door parent to its moving panel and travel with it. Arrows never time
  out: world-item and entity-attached arrows persist until the
  combined count exceeds `MAX_PERSISTENT_ARROWS` (512), when the
  oldest are culled via `break_item()`. Fuel is poured by holding LMB with the jerrycan
  equipped: a continuous ballistic stream of droplets arcs from the can
  spout to the aim point (~50% faster flow than the old tick-grown
  circle), splatting the fuel mask where droplets land and depositing
  into small burnable puddles along the trail (merge radius 0.22 m, so a
  swept pour lays an elongated trail, not a growing disc); deposits
  chain-ignite along the trail and burn down/evaporate/char per deposit
  as before (iridescent procedural decal texture); standing in a water puddle refreshes wet feet
  and a blood puddle contaminates the feet with blood. Burn state and
  puddles (liquid id, radius, transform) serialize in saves.
- Door locking/unlocking is through inventory item Use, not the hold-E menu.
  A matching key or an item tagged `lockpick` toggles a fully closed lock.
  Keys are reusable; no lockpick item exists yet.
- Barks use `no_depth_test` so feedback text renders in front of world geometry.
- World layout: 20×20 arena; 16×12 ceilinged back room (`Room/BackRoom`) reached
  through the test door. The watcher test wing (`world/watcher_wing.gd`,
  `@tool`-built under `WatcherWing/Generated`) extends east from an
  unlocked door in the arena's east wall at z=0 (right of spawn): four
  west→east visibility lanes (dividers, pillars, low cover blocks) with
  smoke emitter rates 0 / 6 / 20 / 55 and a Watcher at each lane's east
  end, entry torches per lane (real pickable WorldItems), still-air zone overhead. Solver domain
  was widened (DX 13→16 chunks, world x < 40) to cover the wing. The wing
  doorway matches the arena's other doorways (posts + header trim sealing
  the panel head/sides); its door must sit under its own assembly parent,
  or `MediumField` door-blocker collection swallows the wing's zone/floor
  shapes and volume-rasterizes whole chunks solid.
- Environment: `environment/environment_zone.tscn` supplies `ambient_lux` and
  `ambient_db`; `SoundManager.get_ambient_db_at` and `Illumination` read zones.
  `OutdoorAmbient` (lux 0.5) and `IndoorAmbient` (lux 0.1) live under
  `Environment`; both use 30 dB ambient. Wind zones mirror these volumes
  for the medium solver: the BackRoom `IndoorAmbient` and the whole-room
  zone in `indoor_test` use `wind_speed_multiplier = 0` (still air indoors),
  while the hall/outdoors take the global weather wind. WorldEnvironment ambient energy is 0.
- World materials (`world/`): `WorldMaterial` resources carry per-surface
  `bounce_restitution`, `collision_sound`, `footstep_gain_db`, and optional
  `footstep_sounds` variants. `WorldMaterialBody` (StaticBody3D) holds a
  `material` export (null = none assigned) and a `climbable` flag;
  `WorldMaterials.query(node)` walks
  ancestors and returns the first assigned material or
  `world/default_material.tres`, while `query_assigned` returns null when
  nothing is assigned. Arena static geometry uses `WorldMaterialBody`
  (unassigned -> default material). Consumers: thrown bounce restitution and
  collision sounds, plus footsteps (downward raycast picks material variants,
  adds material gain, and tags the event with the material id).
- Footprints: every audible footstep (`FootstepComponent._emit_step`) appends
  a trail record (pos, normal, yaw, side, material id, time) to that entity's
  ring buffer (cap 512, no timed fade — the wet/dirty condition will fade
  later), exposed via `get_footprint_records()` for future NPC
  visual/olfactory detection and save/load. Visible decals spawn only on
  surfaces whose `WorldMaterial.collects_footnotes` is true (currently just
  the default material, i.e. the gray grid everywhere; snow/carpet later),
  from a pooled `FootprintDecals` autoload (256 Godot `Decal` nodes,
  round-robin, placeholder ellipse texture), oriented to the ground normal.
  Wetness (player): wading sets `wet_feet`, submersion/swimming sets
  whole-body wet too (`player.gd` levels 0..1 via `is_wet_feet()` /
  `is_body_wet()`); both decay exponentially (45 s half-life) once out of
  the water. Wet steps leave decals on any surface (bypassing
  `collects_footnotes`) with intensity scaled by remaining wetness, and
  records store wetness. Foot subtypes: mud (built up while standing/walking
  on the `mud` material — arena `MudPatch2`; brown prints) and blood (red
  prints; acquisition from blood pools deferred until those exist, state +
  `contaminate_blood_feet()` ready). The last-acquired contaminant dominates
  print tint (blood > mud > water by recency, levels decay independently);
  entering water washes mud/blood off, leaving plain wet. A wet body also
  sheds water drips into the surface liquid mask: body wetness is
  a scalar that decays exponentially, and fractional drip credit
  accumulates at up to 16 clusters/s scaled by that scalar squared,
  whether moving or standing, so shedding is heavy when soaked and
  tapers naturally as the player dries. Visible droplets (1–2 cm) fall
  from semi-random heights/points inside the hitbox disc and splat on
  landing with no absorption check — overlapping drips simply stack in
  the mask and pool naturally. Surface liquids live in one native 2D mask per floor volume
  (`SurfaceLiquidSolver` + `SurfaceLiquid` autoload +
  `SurfaceLiquidVolume` quads): independent fuel/water/blood/generic
  channels diffuse and evaporate in C++ (ping-pong buffers; empty
  volumes skip the tick), render through thresholded
  concentration smoothsteps (crisp edges, smooth merging), and are
  snapshotted into saves. Puddles, drips, pours, and wet footprints
  are splat sources into the mask. TODO: faster
  drying near heat sources. Entities notice visible trails via
  `EntityAI._poll_footprints` (with the smell poll): interest by contaminant
  (blood 1.0 > mud 0.6 > water 0.35 > dry-on-collecting 0.15) × recency
  (~90 s) × distance (18 m); above threshold they novelty-observe, remember,
  and `move_to` the freshest print, so a trail can be followed print-to-print.
- Test materials/patches: glass (bounce 0.85; metallic transparent panes,
  shadowless so light passes), wood (bounce 0.35), metal (0.85), stone (0.5), and
  carpet (0.05) live in `world/materials/` with impact/footstep sound variants
  in `sound/definitions/`; colored ground patches sit at
  `MaterialPatches/*Patch` (east column at x=6) in the arena.
- Water (`world/water_body.gd`, `world/materials/water.tres`): transparent blue
  volume in the test pool (x -9..-5, z -1..7, surface y=-0.1, sloped stone basin
  from ground level at the north ramp to 4 m at the south end over an 8 m run).
  Objects buoy by density: `WorldItem.get_density_kg_m3()` resolves
  definition density → assigned `WorldMaterial` density → mass/volume
  (default 1000 = neutral). Thrown objects (`ThrownObject`) get buoyancy
  acceleration `g·(1000/density)·submerged_fraction` plus exponential
  water drag, with sink speed clamped to 1.6 m/s for denser-than-water
  objects (just above the player's 1.25 m/s crouch-sink); they pass
  through the water surface without impacting and don't bounce
  underwater. Dropped/settled floaters (density < 1000) rest at draft
  depth (`WorldItem._apply_float_rest`) instead of the pool floor when
  the water is deep enough.
  Surface visuals: `world/water_surface.gdshader` on a subdivided
  `PlaneMesh` (vertex waves + analytic ripple normals) with screen-space
  refraction of the basin, depth-based Beer–Lambert absorption and in-scatter,
  foam at shallow edges, and PBR sky/sun reflection (`render_priority` 1).
  Volume visuals: `world/water_volume.gdshader` on a `Water/Volume` box mesh
  matching the collision shape; it ray-box-clamps against scene depth and
  blends analytic in-scattering (density, depth attenuation, sun forward
  scatter, animated shaft noise) for a true underwater volume. `WaterBody`
  feeds the volume shader its world AABB/level and tracks the directional
  sun uniforms each frame (mirrors `MediumVolumetricRenderer`).
  Player: feet in
  water halves ground speed; camera within 0.3 m of the surface sets
  `is_swimming` (weapon stowed). At the surface, vertical motion is a
  stroke/sink/spring model: tangential input boosts upward (fading above
  +0.35 m) against a 5 cm/s idle sink and a soft pull toward camera +0.2 m, so
  actively swimming holds the head ~20 cm up while idling sinks below the
  surface; pitching down >45° and moving forward dives along the 3D camera
  forward. While swim-active, actual velocity approaches the desired velocity
  at a 12 m/s² drag cap instead of snapping to it, so a fast water entry
  overshoots the band and plunges submerged before damping out; the same drag
  replaces land accel/friction for swim movement. Once `is_submerged`
  (camera below surface), desired movement is purely 3D camera-forward/right
  at forward 1/2, back/strafe 1/4 speeds (no stroke boost) with a 10 cm/s
  baseline sink, plus Space up and Shift down at those rates. Either flag exits
  climbing. Thrown objects
  pass through (water is on layer 16, outside the throw mask). Wading
  footsteps use the water material's variants/tag. NPCs whose definition tags
  include `can_swim` (rat, Chudley) share the same water states: wading halves
  desired speed; swimming scales forward 1/2 and strafe/back 1/4 with neutral
  buoyancy and AI weapons gated off.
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
- KNOWN BUG (deferred): a brief grey flash (1–2 frames, UI briefly visible)
  occurs between fade-out and fade-in on teleport door transitions. The
  `SceneFader` already uses an always-visible layer-1000 linear-burn overlay
  with LDR-clamped base and an alpha-synced black backing rect, verified
  pure black at full burn, but the flash persists at exactly the scene-swap
  boundary. Too fast to capture with screenshot tooling; revisit with
  frame-level instrumentation (e.g. per-frame burn/visibility logging in
  `SceneFader._process` around `change_scene_to_file`) when resuming.
