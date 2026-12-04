<!-- Generated from private documentation source. Do not edit directly. Source SHA256: 6c0eac261fdcd0f22d9922866a5719bb377822b4049c1b6536dbbfb9cd836255 -->

# Termcade

Termcade is a Goose terminal arcade and game toolkit. The arcade uses Loon, and the toolkit uses Loon for drawing and Emden for game state.

## Install and play

Use the signed release archives from [GitHub Releases](https://github.com/aviorstudio/termcade/releases). The shell installer checks the archive checksum and installs Termcade on Linux and macOS. Linux requires glibc.

```sh
curl -fsSL https://termca.de/install | sh
termcade
```

On Windows, unpack the ZIP and run `termcade.exe`. Keep the versioned toolkit file next to the executable for game authoring.

## Build from source

Install Mise, a native C compiler, CMake, and Git. The build pins the Goose compiler and its package dependencies.

```sh
mise run setup
mise run build
mise exec -- .artifacts/build/termcade
```

On Windows run `.artifacts/build/termcade.exe`. The arcade opens with Spark Run. Press Enter to play, use Left and Right to reach the spark, and press Esc to pause. Enter resumes, R restarts, and Q or Ctrl+C exits.

## Write a local game

Run the authoring commands from the checkout with Mise so the pinned compiler and package cache are available.

```sh
mise exec -- .artifacts/build/termcade dev new my-game
mise exec -- .artifacts/build/termcade dev play my-game
mise exec -- .artifacts/build/termcade dev check my-game
```

With an installed Termcade and Goose 2026.4, run `termcade dev new my-game` and `goose fetch my-game/main.goose` before `termcade dev play my-game`.

Edit `game.goose` to define rules, drawing and the result. The generated `main.goose` wires the callbacks to the arcade and declares the pinned imports. `replay.txt` contains whitespace-separated actions. Use `left`, `right`, `up`, `down`, `a`, `b`, `start` and `tick`. `dev check` reports the score and whether the game completed. `dev play` executes the chosen local project with the developer's permissions.

`examples/spark` is a turn-based starter. `examples/signal-relay` uses a seeded moving beacon and fixed 60 Hz ticks. Pass either directory to `dev play` or `dev check`.

Games with a stable ID can save a local best score. The arcade uses `XDG_DATA_HOME` when set and the user data directory otherwise.

## Verify changes

```sh
mise run help
mise run setup
mise run build
mise run test
```

The tests cover game state, the scaffold and example replays, and real terminal behavior on Linux and macOS. `mise run fmt` formats the Goose sources.
