# FPSTest

A Godot 4.7.2 first-person 3D test project with a hand-built FPS controller,
data-driven items/equipment, weapons, damage regions, conversation, sound events,
doors, player health, and a small priority-based NPC AI that can turn hostile,
use weapons, and fight back.

## Run

1. Install **Godot 4.7.2**.
2. Open `project.godot` in the editor, or run:

```bash
/path/to/Godot_v4.7.2-stable_linux.x86_64 --path /path/to/fpstest
```

Godot will recreate the ignored `.godot/` directory on first open. The optional
`.mcp.json` enables the Godot MCP toolkit for agent-assisted development.

## Controls

- WASD, mouse, Space: move / look / jump
- Shift: crouch; Left Ctrl: walk
- E: interact (tap)
- Tab: inventory; select a usable item and press Use, then LMB a world target; RMB cancels
- F: stow/draw equipped weapon; Q: switch primary/secondary
- R: reload; LMB: primary, or throw a Z-held item / equipped throwable; RMB: secondary; V: melee
- Z: hold/release world item or corpse; G: drop deployed equipment
- Hold RMB while Z-holding: rotate the held item/corpse (mouse look suspended)
- Red cube AI debug tool + LMB/RMB: capture/clear AI debug target

## Project context

Start with [`AGENTS.md`](AGENTS.md), then use [`docs/systems.md`](docs/systems.md)
for system details and [`docs/workflow.md`](docs/workflow.md) for conventions and
verification guidance.
If you use a non-opencode agent/client, ask it to read `AGENTS.md` explicitly.

## Repository notes

- `.godot/` is generated and must stay untracked.
- `.agents/` contains project-local agent skills.
- `backup/ai_complex/` is the preserved reference for the earlier complex AI.
- No save system, real audio streams, or projectile damage are implemented yet.
