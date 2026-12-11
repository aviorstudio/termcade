<!-- Generated from private documentation source. Do not edit directly. Source SHA256: 79decc9349ba145394ae9587095126b9b8a7e8efca944349c85345c4de544d0f -->

# Termcade

Termcade is a Goose terminal arcade and game toolkit. The arcade uses Loon, and the toolkit uses Loon for drawing and Emden for game state. The arcade's Library waits for input, resizes, signals and its 60 Hz timer on [Aukio](https://github.com/nicodes/aukio); the games and their replays never touch it.

## Install and play

Use the signed release archives from [GitHub Releases](https://github.com/aviorstudio/termcade/releases). The shell installer checks the archive checksum and installs Termcade on Linux and macOS. Linux requires glibc.

```sh
curl -fsSL https://termca.de/install | sh
termcade
```

On Windows, unpack the ZIP and run `termcade.exe`. Keep the versioned toolkit file next to the executable for game authoring.

A start-up splash shows the TERMCADE letters assembling above the Avior Studio name and holds there until you press a key (a key during the intro jumps to the held frame; the key is not passed on), then glides into the Library. Skip it with `termcade --no-splash` or `TERMCADE_NO_SPLASH=1`; it also never plays on terminals smaller than 78x22.

Termcade opens to the Library, a pixel-art screen with all the bundled games, an animated preview of the selected one and its best scores. Use Up and Down to select and Enter to play. In a game, Esc pauses and a second Esc returns to the Library. While paused, Enter resumes and R restarts. Ctrl+C exits at any time and Q exits from menus and pauses. Termcade asks the terminal what it supports when it starts (kitty keyboard protocol, name and version) and falls back to environment hints if it does not answer. Terminals that report key releases (kitty protocol, Windows) give exact held keys. Others infer releases from key repeat. Games repeat actions through the engine (`holding`, `repeat`), so a tap is one step and a hold repeats at the game's own rate everywhere; only the delay before the first repeat follows the system's key repeat on terminals without releases. The same code runs on every supported system.

Termcade has sound: short synthesized cues for the Library, the start-up splash and every game, with no audio files involved. Press S in the Library to choose Off, Low, Medium or High (saved with your other settings). F2 mutes and unmutes everything at once, in the Library and inside any game, without changing the saved level. Start with `termcade --mute` or `TERMCADE_MUTE=1` to open silent. If no audio output is available Termcade stays silent and works as before. 

## Build from source

Install Mise, Git and a native C compiler (clang or gcc, or Visual Studio with the C++ tools on Windows). On Linux also install the SDL3 build dependencies that Goose's audio package needs: the X11 or Wayland development packages and the ALSA, PulseAudio and PipeWire development packages, for example `libx11-dev libxext-dev libxcursor-dev libxi-dev libxfixes-dev libxrandr-dev libxss-dev libxtst-dev libxkbcommon-dev libwayland-dev wayland-protocols libasound2-dev libpulse-dev libpipewire-0.3-dev`. Without the X11 or Wayland headers the build stops when it compiles Goose's graphics package; without only the audio headers it works but has no sound output.

The arcade runs on Aukio's coroutines, which exist only on Goose `main`, so `mise run setup` builds the Goose commit named in `goose.pin` from source into `.artifacts/goose-build` (a few minutes the first time; Mise provides CMake, Ninja and Python) and fetches Loon v0.4.0, Emden v0.3.0, Gabble v0.4.2 and Aukio v0.5.0. Games, the toolkit and `termcade dev` stay on the released Goose 2026.4; only building the arcade needs the pinned compiler.

```sh
mise run setup
mise run build
mise exec -- .artifacts/build/termcade
```

On Windows run `.artifacts/build/termcade.exe`.

## Write a local game

Run the authoring commands from the checkout with Mise so the pinned compiler and package cache are available.

```sh
mise exec -- .artifacts/build/termcade dev new my-game
mise exec -- .artifacts/build/termcade dev play my-game
mise exec -- .artifacts/build/termcade dev check my-game
```

With an installed Termcade and the released Goose 2026.4 (not the pinned build), run `termcade dev new my-game` and `goose fetch my-game/main.goose` before `termcade dev play my-game`.

The starter is a sprite moved with held keys that collects orbs with a particle burst, in under 120 lines. Edit `game.goose`. The generated `main.goose` wires the callbacks to the arcade and declares the pinned imports.

### Engine API

A game provides `create`, `reset`, `step`, `draw` and `result` and passes them to `termcade::local`.

- **Input.** `step(game, input)` receives a `termcade::Input` each tick. `down`, `pressed` and `released` read the logical buttons Left, Right, Up, Down, A (Space or Z), B (X), Start (Enter) and Pause (Esc). Arrows and WASD both map. `typed(input, 'c')` and `input.typed` carry the text typed that tick for typing games, with Tab as 9 and Backspace as 8.
- **Timing.** `Timing.Fixed` runs the simulation at exactly 60 Hz, decoupled from drawing, with at most five catch-up ticks. `Timing.Turn` calls `step` once per key press and has no clock. Both are deterministic for a seed and an input stream.
- **Resolution.** `GameInfo.width` and `height` are the smallest playable size in pixels. The arcade draws HalfBlock, so one pixel is one terminal column and half a row: a game needs `width` columns and `ceil(height / 2) + 2` rows, because it adds a status row and a controls row. Smaller terminals show "Terminal too small" and pause. A `Viewport` game (the default) gets the whole terminal as its drawing area and reads `Canvas.width` and `Canvas.height`, so a bigger terminal shows more or finer content, never bigger pixels. A `Board` game (`fit: Fit.Board`) is a fixed layout that the arcade zooms by whole numbers up to `max_zoom` and centres with a quiet frame; Downstack and the starter use 2. The simulation never reads the terminal size, so replays are identical at every size.
- **Drawing.** `draw(game, canvas)` uses `fill_rect`, `plot`, `outline`, `gradient`, `line`, `draw_art` and the pixel font `text_px` in logical pixels, plus `label` for the text layer, which keeps the pixels' background. `Canvas.dx` and `dy` offset everything for shake.
- **Drawing names.** Games draw with `termcade::` names only, never `loon::`: types `Pixel`, `Style`, `Color`, `Rect`, `Surface`, `SurfaceMode`, `Image`, `Frame` and `TerminalSize`, the layer-mode constants `FULL_BLOCK`, `HALF_BLOCK`, `QUADRANT`, `SEXTANT`, `OCTANT` and `BRAILLE` (enum variants do not resolve through a Goose alias), `pixel`, `surface_*`, `text_width` and `color_rgb`. They are the same Loon types, so a game may still use `loon::` directly. `main.goose` keeps its `loon` and `emden` pin lines because Goose reads packages only from the root file; games never need Gabble (sound goes through `termcade::cue`) and Emden is optional, for games that want an entity component system.
- **Juice.** `fx_create`, `fx_update`, `fx_emit`, `fx_emit_rect` and `fx_draw_particles` (Emden-backed particles), `fx_shake` with `shake_offset`, `fx_flash`, `fx_freeze` (hit-stop), the easing functions and `Tween`.
- **Results.** `result` returns the score, whether the run is complete, an optional category (0 to 3, for example a game mode) and whether the run is `ranked`. Best scores are stored per game id and category. Categories set in `GameInfo.timed` rank by elapsed 1/60 s ticks in `score`, lower is better, and show as `m:ss.cc`.
- **Repeat and holds.** Games never branch on the terminal. `input.holding(button)` is a held button whose hold is proven: with key releases it equals `down`, without them it waits until the operating system repeats the key, so a tap is never mistaken for a hold. `repeat(state, input, button, delay, rate)` is DAS/ARR auto-repeat on top of it: it steps on the press, again after `delay` ticks and every `rate` ticks, and a hold proven late starts charged. `input.charged` marks the tick a hold was proven. `input.steps` counts press and auto-repeat events per button (the same on every terminal) for games that want one action per event, and `Input.inferred` is informational, for a hint such as a controls card. Replays always run in exact mode.

### Replays

`replay.txt` holds one input per run, separated by whitespace, with `#` starting a comment. A token is an optional repeat count, then the held buttons as letters (`L R U D A B S P`) or `-` for none, then any `'c` characters typed on the first tick. For example `30-` waits 30 ticks, `4LA` holds Left and A for 4 ticks and `2R'x` holds Right for 2 ticks while typing x. In Turn timing each repeat is one turn. `dev check` reports the score and whether the game completed. Run `goose run my-game/main.goose -- --record out.txt` to save your own play in this format. `dev play` executes the chosen local project with the developer's permissions.

## Build and publish a game

`termcade dev build [project]` builds the project's `main.goose` with `goose build`, puts the executable in `<project>/dist/` and packages it as `<id>_<System>_<arch>.tar.gz` (`.zip` on Windows), the same naming as Termcade's own release archives: `Linux`, `Darwin` or `Windows`, and `x86_64` or `arm64`. `dist/checksums.txt` gets the archive's SHA-256 in `sha256sum` format. It uses the system `tar` and the Goose named by `TERMCADE_GOOSE` (default `goose`); run `goose fetch main.goose` first. The game id comes from the built game: every game accepts `--info FILE` (`-` for standard output) through `termcade::local`, which writes `termcade`, `id`, `name`, `controls`, `width`, `height`, `timing` and `timed` as `key: value` lines and exits.

`dev new` also writes `.github/workflows/release.yml`. Pushing a tag that matches `v*` builds the game on native runners for Linux x86_64 and arm64, macOS arm64 and x86_64 and Windows x86_64 with the pinned Goose and the Termcade version that created the project, then publishes a GitHub release with the five archives and one `checksums.txt`. Publishing a game is pushing a tag:

```sh
git tag v1.0.0
git push origin v1.0.0
```

## Install games

```sh
termcade install owner/repo            # the latest release
termcade install owner/repo@v1.2.0     # a specific tag
termcade install owner/repo --yes      # no question, for scripts
termcade install owner/repo --mutable  # allow a release that is not an immutable GitHub release
termcade games                         # id, name and repo@tag of installed games
termcade uninstall my-game             # remove one; its high scores stay
```

`install` finds the latest tag from the `releases/latest/download/checksums.txt` redirect, then asks the GitHub release API (`GITHUB_TOKEN` or `GH_TOKEN` is sent if set, which avoids rate limits) and **accepts only immutable releases**: a release whose files and tag can no longer be changed after publishing. Otherwise it stops with "not an immutable GitHub release"; ask the author to enable immutable releases in the repository settings and publish a new tag, or pass `--mutable` to accept that one game. The choice is recorded as `mutable: yes` in `install.txt`, shown as `(mutable)` by `termcade games`, and kept when the game is installed again or updated without the flag; a game installed without it always stays strict. `install` picks the archive for your system from `checksums.txt`, shows the repository, tag and file, and asks before downloading. **An installed game is a program from that repository and runs with your permissions; install only games from people you trust.** The SHA-256 of the archive is checked against `checksums.txt` in Goose before anything is unpacked into `<data>/termcade/games/<id>/`, next to an `install.txt` recording the repository and tag. A game whose id belongs to a bundled game or to a game from another repository is refused. Installing from the same repository again updates the game. Downloads use the system `curl` and unpacking uses the system `tar`, which ship with Windows 10 and later and with macOS; `TERMCADE_RELEASE_BASE` and `TERMCADE_API_BASE` point the downloads and the release lookup at a local test server and are for tests only.

Installed games appear in the Library after the bundled ones, with their best scores, and run as their own programs in the same terminal. Installed games are silent for now: sound cues are played only by the arcade's per-game sound host.

## Games

The Library lists these in order. Esc pauses, a second Esc returns to the Library, Ctrl+C exits.

| Game | Genre | Goal |
| --- | --- | --- |
| [Downstack](examples/downstack) | Falling-block puzzle | Hold, ghost, lock delay, held-key auto-shift, combos and two modes. |
| [Glyphstorm](examples/glyphstorm) | Typing defense | Lock onto falling words, type them apart, break shields, chain streaks and survive a boss every wave. |
| [Hollowrun](examples/hollowrun) | Cave flyer | Hop through endless caves on a three-hit hull, grab power-ups, graze walls for multipliers and race the Daily ghost. |
| [Cinderwake](examples/cinderwake) | Swarm survival | Ten minute run: auto-fire, dash, weapon evolutions, wardens and a final boss against a thousand enemies. |
| [Wardline](examples/wardline) | Tower defense | Twenty waves on an open field: your towers are the maze. Wall, Bolt, Mortar, Frost, Arc and Lance, upgrades, flyers, splitters, armor and a boss every fifth wave. |
| [Gravwell](examples/gravwell) | Space duel | Two pilots on one keyboard (or one against the CPU) fight around gravity wells: bent shots, mines, risky jumps, five arenas. |
| [Silt](examples/silt) | Falling-sand puzzles | Every pixel is a material: twelve starred challenges with material budgets, plus a sandbox. |
| [Starter](examples/starter) | Scaffold | The `dev new` scaffold: collect orbs with held keys. |

| Game | Controls |
| --- | --- |
| Downstack | Left and Right move (hold to auto-shift), Down soft drop, Space hard drop, Up rotate, Z or X rotate back, C or Enter hold. |
| Glyphstorm | A to Z type, Space for boss phrases, Tab or Backspace drops the lock, Enter starts and continues. |
| Hollowrun | Tap Space, Z or Up to hop (hold to climb), X dash, Left and Right pick Run or Daily, Enter or Space launches and retries. |
| Cinderwake | Arrows or WASD move, Space, Z or X dash, Left and Right then Enter or 1 to 3 pick upgrades. |
| Wardline | Arrows or WASD move the cursor, 0 to 6 or Tab pick a tower, Space or Enter build (or upgrade a tower under the cursor), U upgrade, X sell, N call the next wave early, P or Esc pause. Mouse is optional: hover moves the cursor, click builds, selects or presses panel buttons, right click inspects, the wheel switches tower. |
| Gravwell | Player 1: A and D turn, W thrust, F shoot, G mine, S jump. Player 2: Left and Right turn, Up thrust, . shoot, / mine, Down jump. Solo accepts both sets. Up, Down, Left, Right and Enter drive the menu, M returns to it. |
| Silt | Arrows or WASD move the brush, hold Space or Enter to pour, 1 to 9 or [ ] pick a material, + and - resize the brush, R retries, M returns to the menus. |

### Downstack

Downstack controls are Left and Right to move (hold to auto-shift), Down to soft drop, Space to hard drop, Up to rotate clockwise, Z or X to rotate back, and C or Enter to hold. Marathon ranks by points and Sprint by completion time; only a cleared Sprint is recorded. Marathon levels up every 10 lines and plays until the stack tops out. Sprint is 40 lines against the clock. Replays retired with the old format, and `examples/downstack/replay.txt` is a Sprint played by `examples/downstack/autoplay.goose` (rebuild it with `goose run --offline tests/downstack_autoplay.goose -- examples/downstack/replay.txt`).

### Glyphstorm

Glyphstorm is played with the whole keyboard. Words fall on your base. Type the first letter of a word to lock onto the closest enemy that starts with it, then keep typing: every correct letter fires a shot that strips one letter and a finished word bursts apart. A wrong key breaks your streak (multiplier x1 to x5 every 12 correct letters in a row) but keeps the lock; Tab or Backspace drops the lock, and a letter nobody carries is a miss. Scouts are short and fast, tanks long and slow, splitters leave smaller words behind, shielded drones need their cyan prefix first, gunners and bosses fire bolts of one or two letters you can intercept, and every wave ends with a boss carrying a phrase (use the space bar). Gold power words give Stasis (freeze), Nova (blast the swarm) or Mend (repair the base). The base has ten integrity points; enemies that reach it cost one or more. Each wave ends with a summary (WPM, accuracy, longest streak, bonus). Enter continues and retries, Esc pauses. `examples/glyphstorm/replay.txt` is played by `examples/glyphstorm/autoplay.goose` (rebuild it with `goose run --offline tests/glyphstorm_autoplay.goose -- examples/glyphstorm/replay.txt`); the bot types the space bar as the A button because a space cannot be a replay token. Difficulty is tuned for a typist of about 40 WPM early and 100 WPM late. The typing speed a wave asks for (`demand_wpm` in `examples/glyphstorm/rules.goose`) is about 17 WPM at wave 1, 28 at wave 5, 44 at wave 10, 72 at wave 18 and 115 at wave 23, where spawns reach their floor of one every 40 ticks. Spawns start 3.4 s apart and fall speed grows 6% per wave. Gunners, whose bolts need Tab to drop the current word, wait for wave 7. A steady 40 WPM typist clears the first four waves untouched and falls around wave 8 or 9, and a steady 100 WPM typist lasts past wave 20 (`goose run --offline tests/glyphstorm_autoplay.goose -- --pace 18` prints the curve for a typist with that many ticks per letter).

### Hollowrun

Hollowrun is a cave flyer on a three-hit hull. Each tap of Space, Z or Up is an immediate hop (a fixed upward impulse under constant gravity with a capped fall speed), and holding the key repeats it; X dashes through mines, jaws and gates with a cooldown; Left and Right pick Run or Daily on the title; Enter or Space launches and retries; Esc pauses. A wall scrape or hazard costs one hull, with sparks, a knock toward the corridor centre and about a second of invulnerability; the run ends at zero hull. Every Run is a new random cave; Daily flies one course per UTC date and keeps the best-run ghost for that day. Caves start wide and slow and speed up each 400 m zone, each biome has a set piece (lantern gem ribbons, falling rocks, a crystal field, gale gusts, gate chicanes), and every hazard is telegraphed. Pickups: gems, fuel cells, shield bubble, gem magnet, slow-time and occasional hull repairs. Grazing builds a multiplier chain, and the results screen lists three run goals. The world is 100 px tall and drawn 1:1 with a smooth vertical camera, so larger terminals show more of the cave. The cave and every hazard are pure functions of the seed (`--seed` fixes Run too), and the autopilot in `examples/hollowrun/bot.goose` validates fairness. The Daily ghost is stored as its input stream in `goose-scores/game-hollowrun-mode1/ghost`. `examples/hollowrun/replay.txt` is a flight by the autopilot (rebuild it with `goose run --offline tests/hollowrun_autoplay.goose -- examples/hollowrun/replay.txt`); headless replays never touch the stored ghost.

### Cinderwake

Cinderwake draws one pixel per terminal column, so a bigger terminal shows more of the 240x144 arena around you. Move with the arrows or WASD, dash with Space, Z or X, and the ember fires at the nearest foe by itself. Terminals that never report key releases keep you moving while auto-repeat continues and for a moment (about 216 ms after a press, 116 ms after a repeat) after the last event. Collect shards for XP; each level offers three upgrades (Left and Right then Enter, or 1 to 3): three weapon slots (Ember Bolt, Halo Blades, Chain Arc, Seed Mines), four stat slots, and an evolution when a weapon is maxed with its partner stat at level 2. The run is ten minutes: gnat swarms, ramming Rams that telegraph, splitting Spores, Spitters with readable bullet patterns, wardens at 1:40, 4:10 and 6:40, and the Hollow Crown at 9:00. Kill it to win, or die trying. The score is kills, time survived, level and a victory bonus. `examples/cinderwake/replay.txt` is a run played by `examples/cinderwake/autoplay.goose` (rebuild it with `goose run --offline --debug tests/cinderwake.goose -- --record examples/cinderwake/replay.txt`). The simulation is Emden entities throughout (enemies, bullets, shards, particles) with a spatial hash; `goose run --offline --debug tests/cinderwake.goose -- --bench` prints entity counts against milliseconds per tick, and `goose run examples/cinderwake/main.goose -- --bench` does the same natively. Balance: the first minutes are gentle (about 18 gnats alive after 20 s with nothing killed, no rams before 1:00, spores before 1:30 or spitters before 2:00), you start with 120 health, damage taken grows by at most a quarter over the run, hits leave 1.1 s of invulnerability, every level restores 8 health and weapon damage grows with weapon level and 2% per player level. Late the swarm arrives roughly five times faster than before until about a thousand foes are alive, and wardens and the Crown draw weapon fire from three times as far. The Crown has 2400 health. A competent run reaches it around 9:00 and can take it down within a minute or two.

A bundled game is registered in `app/games.goose`: one row in the catalog (name, summary, description, best-score labels), one field and constructor in the shelf, and one line each for running, painting and previewing it. The Library layout works from that list.

Games with a stable ID can save a local best score. The arcade uses `XDG_DATA_HOME` when set and the user data directory otherwise.

Five games have online leaderboards, and you need an account only to put a score on one. Press A in the Library for the account screen: sign up with an email address, then the code Clerk emails you, then a username; or sign in with an email address or a username and an emailed code. No password is kept. Your leaderboard name is your Clerk username: an account that has none is asked to choose one right after signing in, and N on the account screen shows it and changes it (Clerk checks that the name is free and allowed, and its message is shown in Termcade). Termcade then tells the leaderboard with a fresh session token. Pressing S for a score before a username exists takes you to the same step. Termcade keeps only Clerk's client token in its data folder (mode 0600, passed to `curl` in a private file, never on a command line) and mints a short-lived session token for each submission. Scores are always saved on your computer, signed in or not, and a run is sent only when you press S and confirm. The leaderboard is `https://api.termcade.avior.studio`; `TERMCADE_API_BASE` names another server. `TERMCADE_CLERK_KEY` names another Clerk instance by its publishable key, for testing.

## Verify changes

```sh
mise run help
mise run setup
mise run build
mise run test
```

The tests cover input, timing, timer pacing, effects, every bundled game's rules, the scaffold, the example replays and replays recorded before the move to Aukio, and real terminal behavior on Linux and macOS (a pseudo-terminal) and Windows (ConPTY), including opening each game from the Library and ending it with a signal. `mise run fmt` formats the Goose sources.

### Wardline

Wardline is a tower defense on an open 30x16 field. Enemies enter at the west gate and walk to the keep in the east along a flow field that is recomputed on every placement, so your towers (and cheap Walls) are the maze. A placement that would seal the route, sit on a rock, the gate or an enemy is refused with a red flash and a message. Towers: Wall (shapes the route), Bolt (rapid homing shots, weak against armor), Mortar (lobbed ground splash, cannot hit flyers), Frost (slows everything in range), Arc (chain lightning) and Lance (a piercing beam that ignores armor). Each of the five can be upgraded three times and sold for 70% of what you put in. Enemies: Grunts, fast Swarmers, armored Brutes, Splitters, Flyers that ignore the maze and a Colossus boss with escorts every fifth wave; the twentieth wave ends the run. Kills pay bounties, a cleared wave pays a bonus with interest, and calling the next wave early during the countdown pays the unused seconds. Twenty lives; leaks cost 1, a Brute 2 and the Colossus 10. The score is waves cleared, kills, lives left and a win bonus. Keyboard and mouse both work; `Input` carries the pointer (see below). Layers: the field is Sextant, projectiles and sparks are Braille, and the panel is HalfBlock. A tile is 2 to 5 pixels depending on the terminal, and bigger tiles add barrels, level pips and health bars. `examples/wardline/replay.txt` is a keyboard run played by `examples/wardline/bot.goose` (rebuild it with `goose run --offline --debug tests/wardline.goose -- --record examples/wardline/replay.txt`); `goose run --offline tests/wardline.goose -- --bot 42 x 0 1` plays a full run with the build bot and prints a line per cleared wave. Enemy hit points grow 23% per wave and each wave after the fourth brings 10% more bodies; the bot that only builds towers and spends everything wins with lives to spare, while the Colossus at wave 5 punishes a defence made only of Bolts (armor 5). The simulation is Emden throughout (enemies, towers, shots, particles), with Emden's `Spatial` index for range queries and tower lookups and `despawn_many` for bulk removal.

### Pointer input

`Input` also carries an optional mouse for any game: `pointer_x` and `pointer_y` are canvas pixels (the cell under the pointer, at any layer mode and zoom), `pointer_inside`, `pointer_held`, `pointer_pressed` and `pointer_released` (PointerButton bits, edges accumulate between ticks), `wheel`, and `view_w` and `view_h` so a game can lay clickable controls out as `draw` does. Terminals enable hover reporting; terminals without a mouse never set `pointer_seen`. Replays never carry the pointer. `GameInfo.pause_key` lets P pause and resume.
### Gravwell

Gravwell is a duel in a wrapping 160x90 arena around one or two gravity wells. Ships turn instantly and thrust against the pull; shots and mines fall under gravity too, so lead targets along curves and bank shots around the well. Touching the well (or a rock in the Rock Ring arena) destroys a ship, a dotted path shows where your ship drifts, and past 40 seconds the event horizon swells until it swallows the arena, so a round cannot stall. First to five rounds wins. Each round you have six shots that recharge, three mines (at most two out, armed after a moment, they hurt you too and can be shot), and two hyperspace jumps that vanish you for half a second and drop you somewhere random with a one in six chance of a malfunction. Shield, Rapid fire, Mines and Jump power-ups orbit the well. Arenas rotate each round (The Well, Twin Wells, Wanderer with a moving well, Rock Ring, The Veil where nebulae hide ships) or can be pinned in the menu.

Versus is two players on one keyboard. Solo is a streak against the CPU on Easy, Normal or Hard; the best streak per level is saved, and each win tightens the CPU a little. The CPU plays by the same rules: it predicts orbits by integrating gravity, aims bent shots with a search over firing angles, steers clear of the horizon, dodges predicted shots and lays mines. The results screen shows both pilots' accuracy, kills, mines, jumps, power-ups and longest round.

Input. Both players need keys held at once, so Gravwell reads raw keys through `Input.raw`, `raw_pressed` and `raw_events` (bits from `raw_bit`). With key releases (kitty protocol, Windows, WezTerm, Ghostty, foot) every key is exact and any rollover your keyboard supports works. Without releases a terminal repeats only the last key pressed, so two simultaneous holds cannot be told apart: the session then follows Loon's held-key policy (a tap holds a key for about 216 ms, repeats keep it held, and 116 ms of silence lets it go), Gravwell reads the same `raw` and `raw_pressed` as with releases, and mine and jump fire once per press. The controls card shows when tap mode is active. `goose run --offline --debug tests/gravwell.goose` runs the unit checks and the CPU ladder (`-- --bots 24` for more matches and per-arena reports). `examples/gravwell/replay.txt` starts a Normal solo match and sits still while the CPU wins.
### Silt

Silt is a falling-sand world with puzzle goals. Its grid is the playfield's own device pixels (Octant by default, stepping down to Sextant, Quadrant or HalfBlock with the Pixel detail setting), so a bigger terminal or finer detail shows the same puzzle with more pixels, and a resize rebuilds the scene. Materials: sand, water, oil, fire, smoke, steam, stone, wood, plants, acid, lava, ice, seeds, glass, ash, bedrock, spouts and drains. Fire burns wood, plants, buds and oil; water puts fire out, cools lava into stone and lets plants and seeds grow; acid eats most solids; ice melts near heat. Challenges are twelve hand-built puzzles with a budget per material, one to three stars (cleared, material used under par, time under par), and progress saved in the data directory (`termcade/silt-progress`); each opens once the previous is cleared. Esc pauses, `M` goes back, `R` retries. The sandbox adds `E` (what a spout emits), `C` (clear) and `P` (pause the world). `examples/silt/replay.txt` is played by `examples/silt/autoplay.goose` (rebuild it with `goose run --offline --debug tests/silt.goose -- --record examples/silt/replay.txt`); the same bot solves every challenge, `goose run --offline tests/silt.goose -- --bot all [columns rows]` prints its results and `-- --bench` times the simulation. The world is cut into 16x16 chunks that sleep when nothing moves, rows are swept bottom up with alternating direction, and everything runs on integers and a private generator so a script replays exactly.
