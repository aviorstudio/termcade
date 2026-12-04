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

Termcade opens to the Library with six games ready to play offline. Use Up and Down to select and Enter to play. Esc pauses and a second Esc returns to the Library. Enter resumes, R restarts, and Q or Ctrl+C exits.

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

Edit `game.goose` to define rules, drawing and the result. The generated `main.goose` wires the callbacks to the arcade and declares the pinned imports. `replay.txt` contains whitespace-separated actions. Use `left`, `right`, `up`, `down`, `a`, `b`, `start` and `tick`. `dev check` reports the score and whether the game completed. `dev play` executes the chosen local project with the developer's permissions.

## Game examples

The games in the Library have editable Goose source and deterministic replays in `examples/`.

| Game | Goal |
| --- | --- |
| [Paddle Rally](examples/paddle) | A two-paddle duel against the CPU. Aim returns with the edge of your paddle. |
| [Downstack](examples/downstack) | Rotate and drop falling pieces to clear eight rows. |
| [Coil Run](examples/coil) | Collect sparks while steering around your growing trail. |
| [Brick Circuit](examples/brick) | Bank shots to break a wall of single- and double-hit bricks. |
| [Drift Field](examples/drift) | Thrust, brake, and fire to clear a drifting rock field. |
| [Signal Siege](examples/siege) | Strafe and dodge return fire through three waves of drones. |

Use `termcade dev play examples/coil` to run Coil Run from source or `termcade dev check examples/coil` to replay it headlessly. `examples/spark` is the turn-based scaffold demo, and `examples/signal-relay` shows fixed-step updates with Emden entities.

Games with a stable ID can save a local best score. The arcade uses `XDG_DATA_HOME` when set and the user data directory otherwise.

## Verify changes

```sh
mise run help
mise run setup
mise run build
mise run test
```

The tests cover game state, the scaffold and example replays, and real terminal behavior on Linux and macOS. `mise run fmt` formats the Goose sources.
