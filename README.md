<!-- Generated from private documentation source. Do not edit directly. Source SHA256: 304532a29ace05664eae528109954dc61c82f7aa911aac38af18fb38a156a0ca -->

# Termcade

Termcade is a Goose terminal arcade and game toolkit. The arcade uses Loon, and the toolkit uses Loon for drawing and Emden for game state.

## Build and play

Install Mise, a native C compiler, CMake, and Git. The build pins the Goose compiler and its package dependencies.

```sh
mise run setup
mise run build
mise exec -- .artifacts/build/termcade
```

On Windows run `.artifacts/build/termcade.exe`. Keep the adjacent `toolkit/` directory with the executable when using the authoring commands. The arcade opens with Spark Run. Press Enter to play, use Left and Right to reach the spark, and press Esc to pause. Enter resumes, R restarts, and Q or Ctrl+C exits.

## Write a local game

Run the authoring commands from the checkout with Mise so the pinned compiler and package cache are available.

```sh
mise exec -- .artifacts/build/termcade dev new my-game
mise exec -- .artifacts/build/termcade dev play my-game
mise exec -- .artifacts/build/termcade dev check my-game
```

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
