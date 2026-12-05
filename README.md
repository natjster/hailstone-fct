# Hailstone Floating Combat Text (`fct`)

A cross-platform, pure Lua 5.5 Floating Combat Text add-on for the [Hailstone Client](https://github.com/projecthailstone/hailstone-client) (`0.7.4-beta+`).

## Features

- **Anchor Modes** (`/fct mode world|hybrid|screen`, or General in `/fct`):
  - **World / 3D (Default):** Hits and heals on you rise over your own character; your and your pets' hits rise over the mob they hit, following it as the camera turns. Positions come from Hailstone's read-only `hailstone.nameplates` observer (with automatic `hailstone.world_to_screen` upgrade when available). Your own position needs **Options > Display > Show My Name** in a third-person view; without it, numbers on you use the **Over You** point (General tab). A mob that is off screen when hit gets its number in the HUD centre instead.
  - **Hybrid:** Your hits over the mob, as above; hits and heals on you in the HUD arcs.
  - **Screen-Space HUD:** Clean left/right arcs and center column (also activates automatically if a server policy omits `extend`).
- **Full Combat Coverage:** Outgoing/incoming melee hits, critical hits, crippling blows, direct spells, DoTs, direct heals, HoTs, pet & swarm-pet damage, misses, dodges, parries, ripostes, blocks, invulnerability, spell resists, rune absorbs, and environmental damage.
- **Anti-Overlap & Raid Performance:** Pre-allocated fixed-size object pool (`128` slots max), priority-based eviction (crits & incoming hits survive over low-priority ticks), deterministic collision solver, and configurable DoT/HoT/raid burst aggregation.
- **Zero-Chrome Overlay & Colorblind-Safe Palette:** Click-through `"##fct_overlay"` ignored by Layout Profiles, crisp 4-way/8-way outlines or drop shadows, and built-in default & Okabe-Ito colorblind-safe palettes.
- **Portable Persistence:** Settings are saved strictly inside `mq.configDir` (`scripts/config/fct/`) so add-on updates never overwrite your preferences.

## Installation

**From its link (recommended):** on Hailstone's login screen, click **Add-ons**, paste this repository's GitHub link and press **Look**. The card shows what FCT asks to do; press **Install**. FCT starts by itself when you enter the world (or run `/lua run fct`). Installed this way it gets only the permissions listed below and can update itself (turn on its update switch in Add-ons).

**By hand:** download `fct-<version>.zip` from the latest release and unpack it into a folder named `fct` inside Hailstone's `scripts` folder, so that you have `scripts/fct/init.lua`. In game, run `/lua run fct`. A script put in by hand runs with every permission and does not update itself.

After installing, turn on **Options > Display > Show My Name** if you want the numbers on you to sit exactly over your character.

**Signed releases:** every release's `hailstone-addon.txt` is signed with this Ed25519 key, and Hailstone only takes updates signed with it:

```
9e7679ac94fe7e6f3739a8b6351b1d8eb856019875928df874246cac9e843eda
```

To check a download yourself: `python tools/sign_manifest.py verify hailstone-addon.txt --key 9e7679ac94fe7e6f3739a8b6351b1d8eb856019875928df874246cac9e843eda --dir <folder with the zip>`.

## Slash Commands

| Command | Action |
|---|---|
| `/fct` or `/fct config` | Toggle the configuration window |
| `/fct toggle` / `on` / `off` | Enable or disable floating combat text |
| `/fct mode world` / `hybrid` / `screen` | Pick the anchor mode (`3d` = `world`) |
| `/fct test` | Spawn a sample combat burst |
| `/fct test crit` | Spawn sample melee & spell crits |
| `/fct test heal` | Spawn sample heal & HoT ticks |
| `/fct test incoming` | Spawn sample incoming damage & dodge |
| `/fct test raid` | Run an 8-second raid burst stress test |
| `/fct test stop` | Stop the synthetic raid test |
| `/fct clear` | Clear all active floating text |
| `/fct debug` | Toggle in-memory parser debug output |
| `/fct stop` | Unload the add-on |

## Permissions Transparency

| Capability | Why It Is Needed |
|---|---|
| `read` | Read player, target, pet, and spawn state |
| `commands` | Register the `/fct` slash command |
| `events` | Capture full English combat & heal chat lines via `mq.event` |
| `ui` | Render the click-through overlay, settings window, and Plugins menu entry |
| `extend` | Read projected spawn head coordinates via read-only `hailstone.nameplates.Register` (callback always returns `nil` and leaves nameplates untouched; falls back to Screen-Space HUD if denied by server policy) |

## Notes

- **HUD Refresh Rate:** On `0.7.4-beta`, `mq.imgui.init` callbacks step at `ui.refresh_fps`. Setting `ui.refresh_fps = 60` or `0` in Hailstone provides the smoothest world-space tracking.
- **EQ Chat Filters:** In `mq.event` mode, EverQuest's built-in chat filters for melee hits/misses must remain unhidden for those categories to appear.
- **Privacy:** FCT contains zero proprietary game assets, zero telemetry, and never writes chat logs or personal data to disk.

## Development & Offline Tests

```sh
lua tests/run_tests.lua
./tools/privacy_audit.sh
```

To try changes in game, install them beside the released FCT as the test script `fct-dev`:

```sh
python tools/install_dev.py <hailstone-folder>
```

Then switch FCT off in Add-ons, run `/lua run fct-dev` (it says "Loaded v<version>-dev"), stop it with `/fct stop` and switch FCT back on. The test copy has every permission, as any script put in by hand does; install the signed release through Add-ons to check the real ones.
