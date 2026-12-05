<!-- Generated from private documentation source. Do not edit directly. Source SHA256: 32c59616efa07bced2159159d4e2edc0897545ce796999a1124e2872a06dcf15 -->

# Termcade

Termcade is a Goose terminal arcade and game toolkit. The arcade uses Loon, and the toolkit uses Loon for drawing and Emden for game state.

## Install and play

Use the signed release archives from [GitHub Releases](https://github.com/aviorstudio/termcade/releases). The shell installer checks the archive checksum and installs Termcade on Linux and macOS. Linux requires glibc.

```sh
curl -fsSL https://termca.de/install | sh
termcade
```

On Windows, unpack the ZIP and run `termcade.exe`. Keep the versioned toolkit file next to the executable for game authoring.

Termcade opens to the Library, a pixel-art screen with an animated preview of the selected game. Use Up and Down to select and Enter to play. In a game, Esc pauses and a second Esc returns to the Library. While paused, Enter resumes and R restarts. Ctrl+C exits at any time and Q exits from menus and pauses. Terminals that report key releases (kitty protocol, Windows) give exact held keys. Others infer releases from key repeat, so auto-shift is rougher there.

## Build from source

Install Mise, a native C compiler, CMake, and Git. The build pins the Goose compiler and its package dependencies.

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

With an installed Termcade and Goose 2026.4, run `termcade dev new my-game` and `goose fetch my-game/main.goose` before `termcade dev play my-game`.

The starter is a sprite moved with held keys that collects orbs with a particle burst, in under 120 lines. Edit `game.goose`. The generated `main.goose` wires the callbacks to the arcade and declares the pinned imports.

### Engine API

A game provides `create`, `reset`, `step`, `draw` and `result` and passes them to `termcade::local`.

- **Input.** `step(game, input)` receives a `termcade::Input` each tick. `down`, `pressed` and `released` read the logical buttons Left, Right, Up, Down, A (Space or Z), B (X), Start (Enter) and Pause (Esc). Arrows and WASD both map. `typed(input, 'c')` and `input.typed` carry the text typed that tick for typing games.
- **Timing.** `Timing.Fixed` runs the simulation at exactly 60 Hz, decoupled from drawing, with at most five catch-up ticks. `Timing.Turn` calls `step` once per key press and has no clock. Both are deterministic for a seed and an input stream.
- **Resolution.** A game declares a logical size in pixels. The arcade draws HalfBlock, so one pixel is one terminal column and half a row. At 1x the game needs `width` columns and `ceil(height / 2) + 2` rows, because it adds a status row and a controls row. Larger terminals scale by whole numbers (2x, 3x) with centering, and `Canvas.scale` tells the game. Smaller terminals show "Terminal too small" and pause. Downstack is 70x44, so it fits 80x24 at 1x and gets 2x from 140x46.
- **Drawing.** `draw(game, canvas)` uses `fill_rect`, `plot`, `outline`, `gradient`, `line`, `draw_art` and the pixel font `text_px` in logical pixels, plus `label` for the text layer, which keeps the pixels' background. `Canvas.dx` and `dy` offset everything for shake.
- **Juice.** `fx_create`, `fx_update`, `fx_emit`, `fx_emit_rect` and `fx_draw_particles` (Emden-backed particles), `fx_shake` with `shake_offset`, `fx_flash`, `fx_freeze` (hit-stop), the easing functions and `Tween`.
- **Results.** `result` returns the score, whether the run is complete, an optional category (0 to 3, for example a game mode) and whether the run is `ranked`. Best scores are stored per game id and category. Categories set in `GameInfo.timed` rank by elapsed 1/60 s ticks in `score`, lower is better, and show as `m:ss.cc`.
- **Terminals without key releases.** `Input.inferred` is true until the terminal proves it reports releases. Then `input.steps` counts press and auto-repeat events per button, so a game can step once per event instead of timing a hold. Replays always run in exact mode.

### Replays

`replay.txt` holds one input per run, separated by whitespace, with `#` starting a comment. A token is an optional repeat count, then the held buttons as letters (`L R U D A B S P`) or `-` for none, then any `'c` characters typed on the first tick. For example `30-` waits 30 ticks, `4LA` holds Left and A for 4 ticks and `2R'x` holds Right for 2 ticks while typing x. In Turn timing each repeat is one turn. `dev check` reports the score and whether the game completed. Run `goose run my-game/main.goose -- --record out.txt` to save your own play in this format. `dev play` executes the chosen local project with the developer's permissions.

## Games

| Game | Goal |
| --- | --- |
| [Downstack](examples/downstack) | Falling-block puzzle with hold, ghost, lock delay, held-key auto-shift, combos and two modes. |
| [Cinderwake](examples/cinderwake) | Ten minute swarm survival: auto-fire, dash, weapon evolutions, wardens and a final boss against a thousand enemies. |
| [Starter](examples/starter) | The `dev new` scaffold: collect orbs with held keys. |

Downstack controls are Left and Right to move (hold to auto-shift; terminals without key releases shift once per key repeat), Down to soft drop, Space to hard drop, Up to rotate clockwise, Z or X to rotate back, and C or Enter to hold. Marathon ranks by points and Sprint by completion time; only a cleared Sprint is recorded. Marathon levels up every 10 lines and plays until the stack tops out. Sprint is 40 lines against the clock. Replays retired with the old format, and `examples/downstack/replay.txt` is a Sprint played by `examples/downstack/autoplay.goose` (rebuild it with `goose run --offline tests/downstack_autoplay.goose -- examples/downstack/replay.txt`).

Cinderwake is 80x44 pixels (80x24 terminal at 1x, 160x48 at 2x). Move with the arrows or WASD, dash with Space, Z or X, and the ember fires at the nearest foe by itself. Terminals that never report key releases keep you moving while auto-repeat continues and for a moment after the last repeat. Collect shards for XP; each level offers three upgrades (Left and Right then Enter, or 1 to 3): three weapon slots (Ember Bolt, Halo Blades, Chain Arc, Seed Mines), four stat slots, and an evolution when a weapon is maxed with its partner stat at level 2. The run is ten minutes: gnat swarms, ramming Rams that telegraph, splitting Spores, Spitters with readable bullet patterns, wardens at 1:40, 4:10 and 6:40, and the Hollow Crown at 9:00. Kill it to win, or die trying. The score is kills, time survived, level and a victory bonus. `examples/cinderwake/replay.txt` is a run played by `examples/cinderwake/autoplay.goose` (rebuild it with `goose run --offline --debug tests/cinderwake.goose -- --record examples/cinderwake/replay.txt`). The simulation is Emden entities throughout (enemies, bullets, shards, particles) with a spatial hash; `goose run --offline --debug tests/cinderwake.goose -- --bench` prints entity counts against milliseconds per tick, and `goose run examples/cinderwake/main.goose -- --bench` does the same natively.

Games with a stable ID can save a local best score. The arcade uses `XDG_DATA_HOME` when set and the user data directory otherwise.

## Verify changes

```sh
mise run help
mise run setup
mise run build
mise run test
```

The tests cover input, timing, effects, Downstack rules, the scaffold and example replays, and real terminal behavior on Linux and macOS. `mise run fmt` formats the Goose sources.
