# AGENTS.md — Hailstone Floating Combat Text (`hailstone-fct`)

Guide for AI agents and contributors working on `hailstone-fct`.

## 1. Project Overview

- **Target Client:** `projecthailstone/hailstone-client` (`0.7.4-beta+`, verified against `0.7.7-beta`)
- **Add-on Kind & Packaging:** Pure Lua 5.5 + Dear ImGui (`kind script`, `package any`, `autoload 1`, MIT license)
- **Add-on ID:** `fct`
- **Capabilities (`caps`):** `read,commands,events,ui,packets,extend` (with `required_tlos none`, `suggested_tlos none`)

## 2. Repository Layout

- `addon/init.lua` — Entry point, `/fct` slash command binding, `hailstone.menu`/`hailstone.option` integration, zone-change cleanup, and main loop.
- `addon/core/` — **100% pure Lua** (zero Hailstone or ImGui globals; must remain offline-testable):
  - `constants.lua`, `config_schema.lua`, `pool.lua`, `animator.lua`, `formatter.lua`, `parser.lua`, `entity_resolver.lua`, `aggregator.lua`, `layout.lua`, `guard.lua`, `redact.lua`.
- `addon/adapters/` — Thin, `pcall`-guarded Hailstone/MQ runtime glue:
  - `runtime.lua`, `anchors.lua`, `events.lua`, `storage.lua`, `test_harness.lua`.
- `addon/ui/` — Dear ImGui rendering:
  - `overlay.lua` (`"##fct_overlay"` click-through renderer)
  - `config_window.lua` (tabbed `/fct` settings UI)
- `tests/` — Zero-dependency Lua unit test runner (`run_tests.lua`) and its suites (listed in `run_tests.lua`).
- `tools/privacy_audit.sh` — Pre-publish hygiene & privacy gate, including the check that the add-on uses only what its caps cover.
- `tools/sign_manifest.py` — Signs, verifies and publishes release manifests (see section 5).
- `tools/install_dev.py` — Installs `addon/` as the in-game test script `fct-dev` (see section 4).

## 3. Hailstone Runtime Constraints & Known Pitfalls

- **Unsupported ImGui Widgets:** `ImGui.InputInt` is **not** exposed in Hailstone's Lua ImGui binding (calling it throws `attempt to call a nil value`). Use `ImGui.SliderInt`, `ImGui.SliderFloat`, `ImGui.BeginCombo`, or `ui.ColorEdit3` instead.
- **Drawing Errors End the Script:** Hailstone stops a script whose `mq.imgui.init` callback raises. Draw code runs under `core/guard.lua`: each settings tab is its own guarded method between `BeginTabItem`/`EndTabItem`, Push/Begin pairs inside a tab go through `guard.closing`, and the overlay undoes its font/foreground pushes before `End`. Keep new widgets inside that structure.
- **`ImGui.Begin` Return Order:** Hailstone's `ImGui` table is a compat layer over `ui.*` that follows MacroQuest: `ImGui.Begin(name, open, flags)` returns `(still_open, visible)`, and with `open == nil` just `visible`. Native `ui.Begin` returns `(visible, open)`. Don't mix them. The overlay never draws without all of its `ImGuiWindowFlags` (it would take the mouse).
- **Amount-less Lines:** Falling, drowning, lava, damage shields and traps (eqstr 12118-12141) carry no amount; they are `env` events with a subkind and show as a word. Never let a 0 reach the screen as a number, and don't merge words.
- **Overlay Window Naming:** The overlay window must be named `"##fct_overlay"` (empty prefix before `##`) so Hailstone Layout Profiles ignore it.
- **Nameplate Observer:** `hailstone.nameplates.Register(name, fn)` requires `extend` and returns a handle, or `nil` and a reason (it does not raise; still `pcall` it); `Unregister` takes that handle. The observer must **always return `nil`** so stock and third-party nameplates (and `0.7.6-beta+`'s built-in Nameplate Manager, which registers with `fallback = true`) remain untouched. It is called with **one frame table** (`serial, now_ms, dt_ms, font_size, viewport, candidates`); each candidate has `x, y` (projected head point, window pixels), `depth`, `native_scale`, a read-only `spawn` snapshot (`id`, `corpse`) and a `context` (`hp_percent`, `target`, `aggro_percent`, `self`). `anchors.lua` caches these in-place on `self._cache[id]` (zero-allocation) for `_watch_hp` and `entity_resolver`. Plates are the only screen positions Lua gets (no projection function). Your own plate is a candidate only with Show My Name on (**Nameplate Manager → Standard Names** in Modern `0.7.6+`) in a third-person view, so `anchors:resolve_self` falls back to its last place, then the `over_you` HUD point.
- **`hailstone.option` Setter Type:** `hailstone.option{name, label, section, min, max, get, set}` (with optional `section` in `0.7.7-beta` for **Options → Addons**) calls `set(v)` with an **integer** (`0` or `1` for switches), not a boolean. Always accept both `v == true` and `type(v) == "number" and v ~= 0`. FCT registers six `General` options (`enabled`, `anchor_mode`, `draw_above_ui`, `base_font_size`, `show_spell_tag`, `show_ds_tag`).
- **Sandboxed Persistence:** Never write inside `scripts/fct/`. All config/profile writes must stay strictly inside `mq.configDir` via `mq.pickle` and `loadfile(path, "t", {})`. `mq.configDir` is the add-on's own folder for a store install (`scripts/config/fct/`) and, from client 0.7.5-beta, for a hand-run script too (`scripts/config/fct-dev/`); older clients give a script copied in by hand the shared `scripts/config/`, so `adapters/storage.lua` adds `fct/` unless the path already ends in `fct` or `fct-dev`.
- **Raw Spawn Names:** `hailstone.spawns()` names keep underscores and the spawn number (`a_rat01`, `Name`s_Animated_Corpse00`); chat says "a rat". Match through `entity_resolver.normalize_name` / `build_index`, never by raw string. Swarm pets have no `owner`, only a name starting with the owner's. Read the spawn list through the events adapter's cached index, not per line.
- **Lua 5.5 Sandbox:** No `io`, `string.dump`, or `__gc`. The client enforces a 3 ms preemptive yield slice. A frame allocates nothing (`test_overlay_frames_allocate_nothing` holds it to that): walk the pool with `pool:capacity()` / `pool:slot_at(i)` rather than a closure, reuse lists, define sort comparators once, and give the anchors the window size once a frame (`ui.GetIO()` builds a new table on every call).
- **Chat Filter Dependency:** `mq.event` receives full English combat lines regardless of client Hit Mode, but EQ's built-in chat filters can suppress melee lines before `mq.event` sees them.
- **Read-Only `OP_Damage` Hook:** `adapters/events.lua` registers `hailstone.on_packet("zone", "in", 0x6f15, ...)` to read exact incoming damage-shield and environmental amounts, always returning `nil` (never drops or modifies packets). `send_packet` is forbidden by `tools/privacy_audit.sh`. If `packets` is denied, it falls back to `cur_hp`-delta tracking.
- **One Catch-All `mq.event`:** Hailstone's `mq.event` matches like MacroQuest's (case ignored, whole line) and fires **every** registered event whose mask matches. Never register overlapping masks; FCT registers a single `#*#` event and classifies lines in `core/parser.lua`.
- **Privacy Rules:** README's Privacy section is a promise to players; keep it true. FCT says things only through `runtime.log`, which runs `core/redact.lua` so paths lose their home and install folders (Hailstone copies every chat line into `logs/hailstone.log`). Never print a settings file's path or a profile's file name (it holds the character's name): `adapters/storage.lua` names them by what they hold. Never keep chat text past the line being parsed, and never save names, combat history or anything but settings. The add-on uses only the `mq`/`hailstone` functions in `tools/privacy_audit.sh`'s allowlists (`MQ_OK`, `HS_OK`), `require`s only its own modules (`mq` and `hailstone` only in `adapters/runtime.lua`), reads and writes files only in `adapters/storage.lua`, and never uses `io`, `os` (but `os.clock`), `load`, `package`, `debug`, the clipboard or game commands. A store install is held to its caps by Hailstone; a hand-run copy (`fct-dev`, the zip) has every permission, so the audit is what holds it. Widen an allowlist only together with `caps` and the README.
- **Project Triune Line Shapes:** Triune prints the character's name where stock EQEmu prints "You" (`Name hit a rat for 50 points of non-melee damage.`), appends the spell (`... damage. (Flame Lick)`, `You deliver a critical blast! (3190) (Flame Lick)`), and tags pets (`Pet (Owner: Name) hit ...`). Test parser changes against these shapes, with names anonymized. Heal crit amounts are what the heal could have done, not what it did (lifetap: about twice the damage, then `Name has healed himself for 2 ...`); they pair with the caster's next heal, never backwards and never alone. A crit after its hit reaches `init.lua`'s `upgrade_event` through the events adapter, which re-shows the hit as a crit. DoT on you: `You have taken N damage from <caster> by <spell>` (no period).

## 4. Verification Commands

Run all three checks before committing or releasing:

1. **Offline Unit Tests** (using `lua` or Python `lupa` with Lua 5.5 if `lua` is not on `PATH`):
   ```sh
   lua tests/run_tests.lua
   ```
2. **Lua Syntax Check** (`luac -p` or `load(src, name, "t")` on all `.lua` files):
   ```sh
   find addon -name '*.lua' -exec luac -p {} +
   ```
3. **Privacy & Hygiene Audit** (must pass with zero matches; never commit local OS paths, usernames, IPs, secrets, or proprietary EQ assets; keep `addon/` strictly `.lua` text files; the add-on may use only what its caps cover, see Privacy Rules in section 3). Works with or without git; outside a git work tree it checks every file in the folder:
   ```sh
   bash tools/privacy_audit.sh
   ```

4. **In game:** `python tools/install_dev.py <hailstone-folder>` puts `addon/` in `scripts/lua/fct-dev` (`scripts/fct-dev` on clients before 0.7.5-beta; its "Loaded" line says `-dev`). Switch the installed FCT off in Add-ons first (both copies claim `/fct` and draw), then `/lua run fct-dev`. Never copy files into `scripts/lua/fct` (`scripts/fct` before 0.7.5-beta): that is the add-on manager's install, and changed files hold back its updates. A hand-run script has every permission, so check permission-related changes with the signed release installed through Add-ons.

## 5. Release & Upstream Follow-Ups

- **Releasing:** set `M.VERSION` in `addon/core/constants.lua` and a `## <version>` heading in `CHANGELOG.md`, commit, then push a tag `v<version>`. `.github/workflows/release.yml` tests, packages `addon/` with Hailstone's `tools/make_addon.py` (checked out from `projecthailstone/hailstone-client`) and makes a **draft** GitHub release with `hailstone-addon.txt` and `fct-<version>.zip`. It refuses to touch a release that already exists.
- **Signing and publishing:** on the maintainer's computer, which holds the signing key, run `python tools/sign_manifest.py release v<version> <secret-key-file>` (needs `gh` and Python's `cryptography`). It signs the draft's manifest, checks it against the zip, replaces the asset, publishes the release, and checks what GitHub then serves. Players install by pasting the repository link in Add-ons; the client reads the newest published release's `hailstone-addon.txt`.
- **The signing key:** releases are signed with Ed25519 key `9e7679ac94fe7e6f3739a8b6351b1d8eb856019875928df874246cac9e843eda`. Hailstone signs every manifest byte before the `signature` line, `key` line included; `tools/sign_manifest.py` writes the same lines as Hailstone's `hailstone_sign`, but keeps its key in a PKCS#8 PEM file, so keep using the script. Never commit the secret key (`*.secret` is ignored) and never change it: Hailstone refuses an update signed with another key, and every player would have to reinstall.
- **Store listing:** the in-game store lists the add-ons in `projecthailstone/hailstone-addon-index`. FCT's line is `addon fct <owner>/<repo> <public key>`; Hailstone's maintainers merge and sign that file.
- **Optional Upstream `hailstone-client` PRs:** `adapters/anchors.lua` and `adapters/events.lua` already auto-detect `hailstone.world_to_screen` and `hailstone.on_combat` if added upstream, which would allow dropping `extend` from `caps` in a future release.
