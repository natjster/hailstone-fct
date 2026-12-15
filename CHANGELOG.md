# Changelog

## 1.3.0 (2026-12-15)

- Compatibility with Hailstone `0.7.5-beta`–`0.7.7-beta`:
  - Incoming damage-shield and environmental hits (`YOU are tormented!`, `YOU are burned!`, `YOU are pierced by thorns!`, `FALL`, etc.) now show exact server damage numbers read from incoming `OP_Damage` (`0x6f15`) via read-only `hailstone.on_packet` (adds `packets` to `caps`), with automatic `cur_hp`-delta fallback if `packets` is denied or unavailable.
  - Added **Show Damage Shield Tag [Damage Shield]** (`show_ds_tag`, enabled by default) in **Style & Motion** and **Options → Addons** so non-melee damage-shield hits display `[Damage Shield]` next to the number (e.g. `52 [Damage Shield]`).
  - Removed `!` on critical hits and `+`/`-` prefixes on heals and damage so font and color alone distinguish them.
  - Read `context.hp_percent`, `context.target`, `context.aggro_percent`, and `spawn.corpse` directly from nameplate candidates in `anchors.lua`, cutting per-tick `hailstone.spawn()` polling in `_watch_hp` and sharpening same-name mob disambiguation.
  - Exposed `Anchor Mode`, `Draw Above UI Windows`, `Base Font Size (px)`, and `Show Spell Name Tag` alongside `Enable Floating Combat Text` in **Options → Addons** (`section = "General"`), so Modern and Gamepad users can adjust them without opening `/fct`.
  - Fixed: toggling **Enable Floating Combat Text** in **Options → Addons** (`hailstone.option`) always turned FCT off because Hailstone passes `0`/`1` integers to option setters rather than booleans. Disabling via **Options → Addons** now also clears active numbers, and the option is grouped under `section = "General"` (`0.7.7-beta`).
  - `storage.lua` and `tools/install_dev.py` updated for `0.7.5-beta+`'s `scripts/lua/` layout and per-script `scripts/config/fct-dev/` folder.
  - `runtime.get_server_name()` now falls back to `hailstone.server().world` when `name` is absent.
  - Updated `README.md` and `AGENTS.md` for `0.7.6-beta+` Nameplate Manager (**Show My Name** under **Nameplate Manager → Standard Names**), **UI Refresh Rate**, and the Add-ons store listing.
  - `tests/run_tests.lua` now fails on missing test suites instead of skipping them silently.

## 1.2.1 (2026-12-05)

- The add-on store now names the author as natjster. Nothing else changed.

## 1.2.0 (2026-12-05)

- Privacy: FCT's chat lines no longer show file paths that name your system account or the folders Hailstone is in. Hailstone copies every chat line into `logs/hailstone.log`, so an error message used to put your home folder there. Paths now start at `scripts`, and a home folder shows as `~`. A settings file that cannot be saved is named by what it holds, not by its path, which held the character's name for a per-character profile.
- Privacy: the settings window no longer has a way to run a game command. `tools/privacy_audit.sh` now fails a release if the add-on uses anything its five permissions don't cover, so a copy installed by hand (which Hailstone gives every permission) does no more than one installed from the link. The README has a new Privacy section: what FCT reads, saves, sends (nothing) and prints.
- Numbers land on the right one of several mobs with the same name more often:
  - Your own melee hits and misses always go to your target (melee can hit nothing else). Rampages are still worked out from the scoring.
  - Mobs too far away for a melee hit (75 units, measured from you or, for your pet's hits, from your pet) are ruled out for melee.
  - FCT watches the HP of same-named mobs on your extended target list and of your target, which the server sends as it changes. The one whose HP just fell is the one hit, even when it isn't your target (a DoT you put on another mob). When several fell at once, the number goes to one of those. Nothing is read when every mob's name is unique, or after 5 seconds without combat.
- Fixed: in the settings window's Categories tab, the colour pickers grew and shrank with the window while the Min sliders kept their place and size, so a wide window ran the two together and a narrow one cut the sliders off. All three columns now follow the window's width.

## 1.1.0 (2026-12-04)

- 3D numbers: the default anchor mode is now World. Hits and heals on you rise over your own character (your own name plate's place, needing Options > Display > Show My Name in a third-person view; else the new **Over You** point in General), and your and your pets' hits rise over the mob they hit and follow it on screen. Numbers start just above the name rather than across it. Hybrid keeps hits on you in the HUD arcs. Saved settings keep their mode: switch with `/fct mode world` (new) or in General.
- Fixed: numbers never anchored to anything in the world. Hailstone calls a name plate observer with one frame table (`frame.candidates`, `frame.viewport`); FCT read it as `(candidates, context)` and so never saw a plate, and every "world" number fell back to the HUD. Both shapes are read now.
- The settings window's Test buttons run FCT's own `/fct test` directly instead of through `mq.cmd`, which an add-on installed from its link may not be allowed to use.
- Fixed: a refused name plate registration (Hailstone returns nil and the reason; it does not raise) still reported "nameplates" mode; it now falls back to the HUD and logs why. Unregister is given the handle Register returned, not the name.
- Fixed: every melee hit showed twice and every self-heal three times. FCT registered 33 overlapping `mq.event` masks, and each matching mask fires; it now registers one catch-all event and lets the parser classify the line.
- Fixed (Project Triune): your own spell damage, spell damage on you, and lifetap / named heals were never shown. Triune prints the character's name where stock EQEmu prints "You"; the parser now treats the two alike (`Parser:set_self_name`, fed from `hailstone.player().name`).
- Fixed (Project Triune): spell crits never showed. Triune appends the spell to stock sentences (`You deliver a critical blast! (3190) (Flame Lick)`); one trailing non-numeric `(...)` is now split off before matching and kept as the event's spell name.
- Pet spells tagged `(Owner: <you>)` count as your pet's damage.
- Fixed: numbers almost never anchored to the mob they hit. Spawn names keep their spawn number (`a_rat01`) while chat says "a rat"; names are now matched with the number stripped (and, failing that, ignoring spaces and punctuation), and the extended target list is read from `spawn_id`. The player's position comes from their own spawn when `hailstone.player()` has none.
- Fixed: pet melee on targets with more than one word ("Testpet slashes a goblin warrior") was dropped, and swarm pets named for you ("<you>`s Animated Corpse") weren't recognised because their spawn has no owner. The attack verb is now found word by word, and a pet named for you counts as yours.
- Faster: the zone's spawn list is read at most once a second (sooner, at most every 250 ms, when a line names someone not yet seen) instead of once or twice per parsed line. The nameplate visibility set is built once per frame.
- Fixed: HUD positions were computed for a 1920×1080 screen whatever the window size. They now use the real window size, or the 3D viewport when the nameplate observer reports one.
- Fixed: settings were saved to the shared `scripts/config/settings.lua` when FCT was copied in by hand, and per-character mode overwrote the global profile with each character's changes. Settings now live in FCT's own folder (`scripts/config/fct/settings.lua`, profiles in `fct/profiles/`); 1.0.0's file is migrated once if it is FCT's, and left in place. Each character's changes go to that character's profile, including a save that lands after camping to another character.
- Fixed: an error while drawing stopped FCT entirely (Hailstone ends a script whose ImGui callback errors; 1.0.0's missing `InputInt` did this). The overlay and each settings tab now catch their own errors, close every Begin/Push they opened, and log each error once; the other tabs keep working.
- Fixed: a low-priority number (a DoT tick, a miss) could push a crit or an incoming hit off a full screen. It is now dropped instead; the settings window counts drops under Performance.
- Fixed: heal crits showed heals that never happened ("+6,380!" when 221 was healed, or when a lifetap at full health healed nothing). A heal crit now marks the caster's next heal line, at the amount actually healed, and is never shown on its own. "You have been healed for" lines now take crits too, and heal and damage crits no longer pair with each other.
- Fixed: a crit line that arrived after its hit (the parser allowed for it, but nothing used it) left the plain number on screen and swallowed the crit. The hit's number, or its share of a merged total, is now taken back and shown again as a crit.
- Fixed: the settings window's X didn't close it, and collapsing it closed it. Hailstone's `ImGui.Begin` returns MacroQuest's order, (still open, draw contents); FCT read them the other way round. The overlay now asks only whether to draw.
- Fixed: if the ImGui window flags couldn't be read, the overlay became a full-screen window with a title bar that took the mouse. It now draws nothing, logs which flag is missing, and starts drawing once they are there.
- Fixed: DoT damage on you never showed. The server's line is `You have taken N damage from <caster> by <spell>`, with no final period; FCT required one and read caster and spell the wrong way round. Also read: the form without a caster, `<target> has taken N damage from <caster> by <spell>.` (your own DoTs on Project Triune, with your name; your pets' with their owner tag), and spell damage on you after the spell's own message (`You stagger in pain …  You have taken N points of damage.`).
- Fixed: a number on a mob that just died blinked off for a frame every 0.8 s instead of leaving once. It now stays at the corpse for 0.8 s and then goes.
- Fixed: falling, drowning and lava showed a floating "0" (the client prints no amount for them). They now show as a word (FALL, DROWNING, BURNING, …). Damage-shield and trap lines are read too: "YOU are burned!" when you hit a fire-shielded mob shows BURNED (50 burn lines in a sample log were dropped before).
- Fixed: avoidance was read from the whole clause, defender's name included ("but a missionary dodges!" counted as a miss). It is now read from the clause's last word.
- Fixed: merging a hit into a number made the number jump back toward its start. Merges no longer rewind it; hits arriving after the first half of a number's life start a new number.
- Fixed: the compact format showed 999,999 as `1000.0k`; it now shows `1.0M`.
- Fixed: other players' runes ("The rune on X absorbs N points of damage.") reached the screen. Lines with no source are never yours and are dropped. Your own named rune lines (`<you> has shielded himself from N points of damage.`) show as absorbs.
- Faster: drawing a frame allocates nothing (reused draw lists, a closure-free walk of the pool, reused layout buckets and one sort function, the window size read once a frame instead of once per number); a test holds it to that.
- Fixed: numbers were centred using the wrong font size. The width is now scaled by the pushed font's measured size.
- Settings window: the Categories columns follow the UI font size; the "Min" slider steps from 0 to 10,000,000 (the settings' own limit) instead of stopping at 5,000; `/fct debug` is no longer saved with other changes (it lasts for the session). "Reset to Defaults" keeps the per-character switch (fixed with the profile changes above).
- New lines: Deadly Strike crits (`scores a Deadly Strike!(N)`), and whole spells taken by a rune (`… tries to cast on YOU, but YOUR magical skin absorbs the spell.`, shown as ABSORB). `Your arcane mastery triggers a critical blast on X!` is recognised and left alone: the `You deliver a critical blast! (N)` after it already makes the hit a crit.
- `tools/privacy_audit.sh` no longer passes without checking: outside a git work tree it searches every file, inside one it adds untracked files, and a search that cannot run fails the audit.
- Tests: anchors (`tests/test_anchors.lua`) and storage (`tests/test_storage.lua`) suites against fake runtimes; resolver and events-adapter tests use spawn lists shaped like `hailstone.spawns()`; `tests/test_ui_guard.lua` drives the overlay and settings window against a fake ImGui that checks every Begin/End and Push/Pop pair; `tests/test_init_flow.lua` runs `addon/init.lua` itself in a fake client, from chat line to the numbers drawn.

## 1.0.0

- Initial public release of Hailstone Floating Combat Text (`fct`).
- Pure Lua 5.5 + Dear ImGui implementation (`package any` for Linux, Windows, macOS).
- Dual World-Space (`hailstone.nameplates` read-only observer / future `world_to_screen`) and Screen-Space HUD arc anchoring.
- Full RoF2/EQEmu combat, spell, DoT, heal, HoT, crit/crippling-blow correlator, avoidance, resist, and rune absorb parsing.
- Deterministic anti-overlap collision solver, fixed-size pool with priority eviction, and burst aggregation.
- Tabbed Dear ImGui settings window (`/fct`) with colorblind-safe palette preset and sandboxed `mq.configDir` persistence.
