# Hailstone Floating Combat Text (`fct`)

A cross-platform, pure Lua 5.5 Floating Combat Text add-on for the [Hailstone Client](https://github.com/projecthailstone/hailstone-client) (`0.7.4-beta+`, updated for `0.7.7-beta`).

## Features

- **Anchor Modes** (`/fct mode world|hybrid|screen`, or General in `/fct`):
  - **World / 3D (Default):** Hits and heals on you rise over your own character; your and your pets' hits rise over the mob they hit, following it as the camera turns. Positions come from Hailstone's read-only `hailstone.nameplates` observer (with automatic `hailstone.world_to_screen` upgrade when available). Your own position needs **Show My Name** in a third-person view (**EQ → UI Managers → Nameplate Manager → Standard Names** in Modern on `0.7.6-beta+`, **Options → Interface** in Gamepad, or **Options → Display** on older clients); without it, numbers on you use the **Over You** point (General tab). A mob that is off screen when hit gets its number in the HUD centre instead.
  - **Hybrid:** Your hits over the mob, as above; hits and heals on you in the HUD arcs.
  - **Screen-Space HUD:** Clean left/right arcs and center column (also activates automatically if a server policy omits `extend`).
- **Full Combat Coverage:** Outgoing/incoming melee hits, critical hits, crippling blows, direct spells, DoTs, direct heals, HoTs, pet & swarm-pet damage, misses, dodges, parries, ripostes, blocks, invulnerability, spell resists, rune absorbs, and environmental damage.
- **Anti-Overlap & Raid Performance:** Pre-allocated fixed-size object pool (`128` slots max), priority-based eviction (crits & incoming hits survive over low-priority ticks), deterministic collision solver, and configurable DoT/HoT/raid burst aggregation.
- **Zero-Chrome Overlay & Colorblind-Safe Palette:** Click-through `"##fct_overlay"` ignored by Layout Profiles, crisp 4-way/8-way outlines or drop shadows, and built-in default & Okabe-Ito colorblind-safe palettes.
- **Portable Persistence:** Settings are saved strictly inside `mq.configDir` (`scripts/config/fct/`) so add-on updates never overwrite your preferences.

## Installation

**From the Add-ons store or link (recommended):** on Hailstone's login screen, click **Add-ons** and install **fct** from the list (or paste this repository's GitHub link and press **Look**). The card shows what FCT asks to do; press **Install**. FCT starts by itself when you enter the world (or run `/lua run fct`). Installed this way it gets only the permissions listed below and can update itself (turn on its update switch in Add-ons).

**By hand:** download `fct-<version>.zip` from the latest release and unpack it into a folder named `fct` inside Hailstone's `scripts/lua/` folder (`scripts/` on clients before `0.7.5-beta`), so that you have `scripts/lua/fct/init.lua`. In game, run `/lua run fct`. A script put in by hand runs with every permission and does not update itself.

After installing, turn on **Show My Name** (Modern `0.7.6-beta+`: **EQ → UI Managers → Nameplate Manager → Standard Names**; Gamepad: **Options → Interface**; older clients: **Options → Display**) if you want the numbers on you to sit exactly over your character.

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
| `/fct debug` | Toggle a chat line for each combat line FCT understood (names included; off again at the next start) |
| `/fct stop` | Unload the add-on |

## Permissions Transparency

| Capability | Why It Is Needed |
|---|---|
| `read` | Read player, target, pet, and spawn state |
| `commands` | Register the `/fct` slash command |
| `events` | Capture full English combat & heal chat lines via `mq.event` |
| `ui` | Render the click-through overlay, settings window, and Plugins menu entry |
| `packets` | Read-only `hailstone.on_packet` on incoming `OP_Damage` (`0x6f15`) for exact incoming damage-shield and environmental amounts (always returns `nil`, never sends or modifies packets; falls back to `cur_hp` delta if denied) |
| `extend` | Read projected spawn head coordinates via read-only `hailstone.nameplates.Register` (callback always returns `nil` and leaves nameplates untouched; falls back to Screen-Space HUD if denied by server policy) |

## Notes

- **HUD Refresh Rate:** `mq.imgui.init` callbacks step at the **UI Refresh Rate** (**Options → UI Refresh Rate** on `0.7.5-beta+`, default 30 FPS; `ui.refresh_fps` in `hailstone.ini` on `0.7.4-beta`). Setting `60`, `120`, or **Uncapped** provides the smoothest world-space tracking.
- **Options → Addons:** Common settings (`Enable Floating Combat Text`, `Anchor Mode`, `Draw Above UI Windows`, `Base Font Size`, `Show Spell Name Tag`, `Show Damage Shield Tag [Damage Shield]`) are also exposed in **Options → Addons** in both Modern and Gamepad interfaces (`0.7.7-beta+`).
- **EQ Chat Filters:** In `mq.event` mode, EverQuest's built-in chat filters for melee hits/misses must remain unhidden for those categories to appear.
- **Game Assets:** FCT contains no proprietary game assets: it is Lua text files only.

## Privacy

FCT works only on your computer. It shows numbers and saves your display settings. It does nothing else.

**What it reads while it runs.** FCT reads combat and heal lines from chat. Tells, says, shouts, auctions, out-of-character chat, and fights that don't involve you or your pets are dropped as they arrive. FCT also reads your character, your target, your pet, your extended target list and the spawn list, plus where name plates sit on screen, to know where each number goes. When several mobs share a name, it compares the HP of the ones on your extended target list and your target to tell which one was hit. All of this stays in memory only, most of it for a second or so. It is cleared when you change zones and is never saved.

**What it saves.** Only your display settings, in FCT's settings folder (`scripts/config/fct/`): `settings.lua`, and if you turn on per-character profiles, one `profiles/<server>_<character>.lua` for each character. Nothing else is written: no chat, no combat history, no statistics.

**What it sends.** Nothing. FCT has no telemetry and does not check for updates itself (Hailstone's Add-ons screen does that). It asks for only the six permissions above. It does not ask for `net` or `web`, so Hailstone doesn't let it reach the network or the browser. It also doesn't ask for `chat`, `target`, `move`, or `actions`, and it can't read your clipboard. `packets` is used strictly read-only (`send_packet` is forbidden by `tools/privacy_audit.sh`).

**What it prints.** FCT's messages start with `[FCT]` and appear only in your own chat window. On clients before `0.7.6-beta`, Hailstone copies every chat line into `logs/hailstone.log`, so FCT's lines are there too; `0.7.6-beta+` stopped writing chat to `hailstone.log`. In either case, FCT's messages never contain file paths: a path is cut down to start at `scripts`, and a home folder shows as `~`, so your system account name never appears. `/fct debug` prints a line for each combat line FCT understood, with the mob and player names in it. It is off by default and isn't saved, so it is off again the next time FCT starts.

**Installed by hand.** Hailstone holds FCT to these permissions only when it is installed from its link. A copy you put in by hand (the release zip, or the `fct-dev` test copy from `tools/install_dev.py`) runs with every permission, as any hand-installed script does. The code is the same either way. Every release must pass `tools/privacy_audit.sh`, which fails if the add-on uses anything outside those six permissions: game commands, the network, the browser, the clipboard, or files other than its settings. For Hailstone's own guarantee, install from the link.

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
