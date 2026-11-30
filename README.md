# FPSTest

A Godot 4.7.2 first-person 3D test project with a hand-built FPS controller,
data-driven items/equipment, weapons, damage regions, conversation, sound events,
doors, and a small priority-based NPC AI.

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
- E: interact (tap); hold E: interaction menu
- Tab: inventory; Q: switch equipment
- R: reload; LMB: primary; RMB: secondary; V: melee
- Z: hold/release world item; G: drop deployed equipment
- Red cube AI debug tool + LMB/RMB: capture/clear AI debug target

## Project context

All implementation history, conventions, current systems, and known caveats are
documented in [`AGENTS.md`](AGENTS.md). Read that first before making changes.
If you use a non-opencode agent/client, ask it to read `AGENTS.md` explicitly.

## Repository notes

- `.godot/` is generated and must stay untracked.
- `.agents/` contains project-local agent skills.
- `backup/ai_complex/` is the preserved reference for the earlier complex AI.
- No save system, real audio streams, or projectile damage are implemented yet.
