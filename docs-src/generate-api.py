#!/usr/bin/env python3
"""Generate api.html, the Termcade engine API reference, from the public declarations in `src/`.

    generate-api.py CHECKOUT OUTPUT.html RELEASE   (run by docs-src/build.py)

Every top-level `fn`, `struct`, `enum`, `type`, `const`, `let` and `var` in `src/*.goose` is extracted with its
signature (or struct and enum body), its source comment and a link to its line in that release.
The groups below decide where each declaration appears. The script fails when a declaration is not
assigned to a group, so a new public name cannot be forgotten, and when a group names a missing one.
`DESC` supplies the one-line description of declarations whose source has no comment.
"""

import re
import sys
from html import escape
from pathlib import Path

REPO = "https://github.com/aviorstudio/termcade"
FILES = ["game", "input", "canvas", "draw", "font", "fx", "scores", "sound", "replay", "project", "arcade", "developer", "packaging", "install", "version"]

DESC = {
    # draw.goose
    "Pixel": "A straight RGBA colour (`red`, `green`, `blue`, `alpha`), the same type as `loon::Pixel`. Alpha 0 is transparent.",
    "Style": "The style of a text cell or label (colours and attributes), the same type as `loon::Style`. `label_color` builds the usual one.",
    "Color": "A terminal colour: the default, a palette index or true colour. Build one with `COLOR_DEFAULT`, `color_indexed` or `color_rgb`.",
    "Rect": "A rectangle of `x`, `y`, `width` and `height`, the same type as `loon::Rect`.",
    "Surface": "A pixel surface, the same type as `loon::Surface`; `Canvas.surface` is one.",
    "SurfaceMode": "How finely a layer draws a terminal cell, the same type as `loon::SurfaceMode`. Use the constants below, because an enum variant does not resolve through an alias.",
    "Image": "A parsed image, the same type as `loon::Image`; `draw_art` takes one.",
    "Frame": "The grid of terminal cells the arcade paints into, the same type as `loon::Frame`.",
    "TerminalSize": "A terminal size in columns and rows, the same type as `loon::TerminalSize`.",
    "FULL_BLOCK": "`SurfaceMode.FullBlock`: 1 x 1 device pixels per cell.",
    "HALF_BLOCK": "`SurfaceMode.HalfBlock`: 1 x 2 device pixels per cell, an exact colour each.",
    "QUADRANT": "`SurfaceMode.Quadrant`: 2 x 2 device pixels per cell.",
    "SEXTANT": "`SurfaceMode.Sextant`: 2 x 3 device pixels per cell.",
    "OCTANT": "`SurfaceMode.Octant`: 2 x 4 device pixels per cell (needs a font with Unicode 16 octants).",
    "BRAILLE": "`SurfaceMode.Braille`: 2 x 4 device pixels per cell, one colour per cell.",
    "color_rgb": "A true colour from red, green and blue bytes, for a `Style` written by hand.",
    "color_indexed": "A palette colour from its index, for a `Style` written by hand.",
    "pixel_rgba": "A pixel from 0xRRGGBB and an alpha, the same as `rgba`.",
    "surface_resize": "Resize a surface to a width and height in device pixels; returns false when the size is not allowed.",
    "surface_draw": "Draw one device pixel, alpha-blended and clipped to the surface.",
    "surface_line": "Draw a line between two device pixels.",
    "surface_fill_rect": "Fill a rectangle of device pixels, clipped and alpha-blended.",
    "surface_clear": "Set every device pixel of a surface to a colour (transparent by default).",
    # game.goose
    "Timing": "How the simulation advances. `Fixed` runs `step` at 60 Hz on its own clock; `Turn` runs it once per key press.",
    "LayerSpec": "One declared pixel layer: its character mode, a cell rectangle inside the game area and a z-order.",
    "detail_name": "The setting's name as saved on disk and shown in the Library: Auto, Exact, Quadrant, Sextant or Octant.",
    "detail_from_name": "Parse a setting name; returns false and leaves `detail` alone when the text is not a name.",
    "mode_rank": "Fineness rank of a Loon surface mode: FullBlock 0, HalfBlock 1, Quadrant 2, Sextant 3, Octant and Braille 4.",
    "rank_mode": "The surface mode for a fineness rank (1 HalfBlock, 2 Quadrant, 3 Sextant, 4 Octant).",
    "valid": "Whether a `GameInfo` is acceptable: id of lowercase letters, digits and dashes up to 48 characters, name 1 to 80, controls up to 160, width up to 400 and height up to 300.",
    "is_timed": "Whether `category` ranks by elapsed ticks (its bit is set in `GameInfo.timed`).",
    "fits": "Whether a terminal size is large enough for the game at 1x (`cells_needed`).",
    "seed_value": "Parse a decimal `u64` seed; returns false for empty, non-numeric or overflowing text.",
    "rng": "Create a generator from a seed.",
    "next_u32": "Advance the generator and return 32 random bits.",
    "below": "Uniform integer in `0..n` (`n` must be positive).",
    "decimal": "Decimal value of `text`, or 0 when it is not a number (used to read terminal version strings).",
    # input.goose
    "Button": "The logical buttons: Left, Right, Up, Down, A, B, Start and Pause.",
    "Input": "One simulation tick of input, passed to `step`. `held` is what is down this tick; `pressed` and `released` are the changes since the previous tick; `typed` holds the text typed this tick as Unicode scalars (Tab as 9, Backspace as 8). It also carries per-button press counts (`steps`), hold confirmation (`unconfirmed`, `charged`, `inferred`), the pointer, the view size and the raw key bits. In Turn timing every press is its own `Input` and `held == pressed`. Replays carry only `held` and `typed`.",
    "MAX_TYPED": "Characters kept in `Input.typed` per tick; further ones are dropped.",
    "PointerButton": "Mouse buttons: Left, Middle and Right.",
    "pointer_bit": "The `PointerButton` bit (Left 1, Middle 2, Right 4) used in `pointer_held`, `pointer_pressed` and `pointer_released`.",
    "pointer_down": "Whether the pointer button is held this tick.",
    "pointer_pressed": "Whether the pointer button went down since the previous tick (a click shorter than a tick still counts once).",
    "pointer_released": "Whether the pointer button went up since the previous tick.",
    "pointer_button_of": "Map a Loon mouse button to its `PointerButton` bit, or 0 for buttons the engine ignores.",
    "bit": "The mask bit of a button (Left 1, Right 2, Up 4, Down 8, A 16, B 32, Start 64, Pause 128), as used in `held`, `pressed` and `released`.",
    "slot": "The index of a button in `Input.steps` (the same order as `Button`).",
    "buttons": "All eight buttons in `Button` order, for loops.",
    "down": "Whether the button is held this tick. On a terminal without key releases this is a timing guess; use `holding` or `repeat` for held actions.",
    "pressed": "Whether the button went down this tick.",
    "released": "Whether the button went up this tick.",
    "steps": "Press and auto-repeat events for the button during this tick: the same count on every terminal.",
    "holding": "The button is down and the hold is real: with key releases that equals `down`; without them it waits for the operating system to repeat the key, so a tap is never mistaken for a hold.",
    "charged": "True on the tick a hold was first proven. A repeat that is already due should start charged.",
    "Repeat": "State for one auto-repeating control; keep one per control and pass it to `repeat` once per tick.",
    "repeat": "Auto-repeat for one button, the same on every terminal: steps on the press, again after `delay` ticks and every `rate` ticks after that. A hold the terminal proves late starts charged, so the first repeat is due at once.",
    "RAW_COUNT": "Number of raw key bits (46).",
    "RAW_LEFT": "Raw bit of the Left arrow.",
    "RAW_RIGHT": "Raw bit of the Right arrow.",
    "RAW_UP": "Raw bit of the Up arrow.",
    "RAW_DOWN": "Raw bit of the Down arrow.",
    "RAW_SPACE": "Raw bit of the space bar.",
    "RAW_ENTER": "Raw bit of Enter.",
    "raw_bit": "The raw bit of a typed key: letters (either case) 0 to 25, digits 36 to 45, `,` `.` `/` `;` 30 to 33 and space 34. Returns 0 for any other character.",
    "raw_key": "The raw bit of a Loon key event (letters, arrows, punctuation, Space, Enter, digits), or 0.",
    "raw_id": "The Loon key identity of a raw bit index, for the key tracker.",
    "raw_down": "Whether the raw key is held this tick. Pass one of the `RAW_*` constants or a `raw_bit`.",
    "raw_pressed": "Whether the raw key went down since the previous tick.",
    "raw_event": "Whether the raw key got a press or auto-repeat event this tick (the only signal on a terminal without key releases).",
    "typed": "Whether this tick typed the character (case-insensitive for ASCII letters).",
    "type_char": "Append a character to `Input.typed` (ignored when full).",
    "typed_scalar": "The text a key press adds to `Input.typed`: printable characters as themselves, Tab as 9 and Backspace as 8, otherwise 0.",
    "key_mask": "The button mask a key maps to (arrows and WASD to directions, Space and Z to A, X to B, Enter to Start, Esc to Pause), or 0.",
    "MAPPED_COUNT": "Number of keys that map to logical buttons (13).",
    "mapped_id": "The Loon key identity of the mapped key at an index.",
    "mapped_bit": "The button bit that the mapped key at an index produces.",
    "tracker_mask": "The button mask the held-key tracker reports, plus keys pressed since the last frame when `include_pressed`.",
    "tracker_exact": "The held buttons whose keys the terminal reports releases for, so they are exact rather than a timing guess.",
    "tracker_raw": "The raw keys the tracker holds, plus those pressed since the last frame when `include_pressed`.",
    "REPLAY_LETTERS": "The replay letters in button order: `LRUDABSP`. Replay tokens are an optional repeat count, held buttons as these letters or `-`, then `'c` characters typed on the first tick (for example `30-`, `4LA`, `'c`, `2R'x`).",
    "ReplayRun": "One parsed replay token: its repeat count, its held mask and an `Input` carrying the characters typed on the first tick.",
    "parse_run": "Parse one replay token into a `ReplayRun`; returns false for an invalid token.",
    "format_run": "Append a run in replay syntax to `out` (adds a separating space when `out` is not empty); used when recording.",
    "tick_input": "Derive `pressed` and `released` from the held mask and the previous tick's mask. Used live and in replays so both agree.",
    # canvas.goose
    "Label": "A text-layer label queued by a game and written over the rendered pixels.",
    "Scratch": "Reusable buffers owned by the arcade (the text layer, the recorded replay) plus the player's Pixel detail setting, what Auto means on this terminal and the host's sound note.",
    "LayerSlot": "One resolved layer: its mode after the Pixel detail setting, its cell rectangle, z-order, whether it starts opaque and the layer whose surface it draws into.",
    "Layers": "The layers a game declared, resolved for the current frame. `count` 0 means the plain single canvas.",
    "layer_surface_0": "Pixel surface of layer 0, reused every frame.",
    "layer_surface_1": "Pixel surface of layer 1, reused every frame.",
    "layer_surface_2": "Pixel surface of layer 2, reused every frame.",
    "layer_surface_3": "Pixel surface of layer 3, reused every frame.",
    "layer_surface_4": "The engine overlay surface used for the pause text.",
    "OVERLAY_LAYER": "Index of the engine overlay surface (one past the last game layer).",
    "layer_surface": "The surface for a layer index (0 to 3 for game layers, `OVERLAY_LAYER` for the overlay).",
    "rgb": "An opaque pixel from `0xRRGGBB`.",
    "rgba": "A pixel from `0xRRGGBB` and an alpha from 0 to 255.",
    "lighten": "Blend a pixel toward white by `t`/256.",
    "darken": "Blend a pixel toward black by `t`/256.",
    "floor_div": "Integer division rounding toward negative infinity.",
    "dev_x": "Device pixel of a logical x on this layer (the left edge of that logical pixel).",
    "dev_y": "Device pixel of a logical y on this layer (the top edge of that logical pixel).",
    "dev_xf": "Device pixel of a fractional logical x (floored).",
    "dev_yf": "Device pixel of a fractional logical y (floored).",
    "floor_f": "Floor of a float as an `i32`.",
    "device_h": "Device pixels that `logical` logical rows span at the canvas scale.",
    "fill_rect": "Fill a rectangle in logical pixels. Edges are mapped rather than sizes, so neighbouring rectangles never gap or overlap on a finer layer. Clipped and alpha-blended.",
    "plot": "Set one logical pixel.",
    "clear": "Clear this layer's whole surface to a colour (transparent keeps the layer see-through).",
    "outline": "Draw a one-pixel rectangle outline.",
    "gradient": "Fill a rectangle with a vertical gradient from `top` to `bottom`.",
    "line": "Draw a line between logical pixels, through the middle of the pixels it joins.",
    "label_color": "A Loon text style with an RGB foreground from `0xRRGGBB`.",
    "flush_labels": "Write the queued labels over the rendered frame and clear the queue. The arcade calls this after compositing.",
    # fx.goose
    "Motion": "Position, velocity, gravity and drag of one particle (Emden component).",
    "Look": "Colour, remaining and total life and size of one particle (Emden component).",
    "ParticleStores": "The Emden stores that hold particle components.",
    "Particle": "The components spawned for one particle.",
    "Fx": "All effect state a game owns: the particle world, its random generator and the shake, flash and freeze counters. Create it with `fx_create`, update it once per tick with `fx_update`.",
    "fx_world": "Create the Emden world that holds the particles.",
    "fx_create": "Create effect state. `owner` is the arcade's run identity and changes on every restart.",
    "fx_reset": "Reset effect state in place for a fresh run with a new seed and owner identity (invalidates old particle handles).",
    "unit": "A random float in `[0, 1)` from the effect generator.",
    "fx_particle_count": "How many particles are alive.",
    "fx_shake": "Start a screen shake of `power` logical pixels that fades over `ticks`. A weaker shake never replaces a stronger one that is still running.",
    "fx_flash": "Start a full-surface colour flash of `alpha` that fades over `ticks`; draw it with `fx_draw_flash`.",
    "round": "Round a float to the nearest integer, halves away from zero.",
    "ease_in_quad": "Quadratic ease-in: `t * t`.",
    "ease_out_cubic": "Cubic ease-out.",
    "ease_in_out_cubic": "Cubic ease-in-out.",
    "ease_out_back": "Ease-out that overshoots slightly before settling.",
    "ease_out_bounce": "Ease-out with a bouncing finish.",
    "lerp": "Linear interpolation from `a` to `b` by `t`.",
    "tween_start": "Start a tween that lasts `ticks` ticks (at least 1).",
    "tween_tick": "Advance a tween by one tick (stops at its end).",
    "tween_active": "Whether the tween is still running.",
    "tween_t": "Progress from 0.0 to 1.0 (1.0 for a tween that was never started).",
    # scores.goose
    "HighScore": "A stored best: its value (0 when none) and whether reading or writing the store failed.",
    "data_home": "The data directory: `XDG_DATA_HOME`, else `LOCALAPPDATA`, else `~/Library/Application Support` when it exists, else `~/.local/share`.",
    "MAX_LAYERS": "The most pixel layers a game may declare in `GameInfo.layers` (4). Each layer has its own character mode, cell rectangle and z-order; the arcade gives the game one surface per layer and composites them bottom-up.",
    "PARTICLE_CAPACITY": "Particles one `Fx` can hold at once (2048); further emits are dropped.",
    "resolve_layers": "Resolve the declared layers for a game area of `cols` x `rows` cells under the Pixel detail setting. A layer that would be empty keeps a zero size and is skipped when drawing.",
    "detail_directory": "The arcade's settings directory, `termcade` inside the data home; settings live next to the scores.",
    "CUES_PER_STEP": "Cues one simulated step may report (6); further ones are dropped.",
    "SoundLevel": "The player's Sound setting: Off, Low, Medium or High.",
    "ease_out_quad": "Quadratic ease-out. All easing curves map `t` in 0 to 1 to 0 to 1.",
    "label": "Queue text on the text layer at logical pixel coordinates. One text cell is `scale` pixels wide and `scale / 2` tall, so label rows land on even logical rows at 1x. The text keeps the background the pixels already gave each cell.",
    "fx_draw_particles": "Draw the particles at the layer's own device resolution. `map_x`, `map_y`, `shift_x` and `shift_y` map particle positions (not sizes) for games that lay a fixed field out over a bigger view (x' = x * map_x + shift_x, y' = y * map_y + shift_y); `size_mul` scales particle size. On a layer that starts transparent particles stay opaque for most of their life and then vanish instead of fading.",
    "ensure_directory": "Create a directory and its missing parents; returns whether it exists afterwards.",
    "high_score": "Read the best score of a game id and category (lower is better when `timed`). A missing store gives 0; an unreadable one sets `failed`.",
    "record_score": "Record `value` when it beats the stored best; a lower score never replaces a higher one. Sets `failed` when the write fails.",
    "detail_file": "Path of the Pixel detail setting file inside a settings directory.",
    "save_detail_to": "Save a Pixel detail setting into a settings directory; returns false on failure.",
    "load_detail": "The saved Pixel detail setting (Auto when none).",
    "save_detail": "Save the Pixel detail setting in the arcade's settings directory.",
    # sound.goose
    "CUES_PENDING": "Cues kept until the host drains them; extra ones are dropped (64).",
    "Cue": "One reported cue: the game's id, its argument and the simulated step within the wake that raised it.",
    "CueLog": "The bounded cue buffer and its counters (steps, per-step count, dropped cues).",
    "cue_log": "The global cue buffer.",
    "cue": "Report that something sounded during this step: `id` is the game's own cue number (1 and up; 0 is ignored) and `arg` a small number such as a count or level. Dropped when the step already has 6 cues or 64 are pending. Cues are output, never game state.",
    "cue_count": "Number of pending cues.",
    "cue_at": "The pending cue at an index.",
    "level_name": "The level's name: Off, Low, Medium or High.",
    "level_from_name": "Parse a level name; returns false when the text is not a name.",
    "sound_file": "Path of the Sound setting file inside a settings directory.",
    "save_sound_level_to": "Save a sound level into a settings directory; returns false on failure.",
    "load_sound_level": "The saved sound level (Medium when none).",
    "save_sound_level": "Save the sound level in the arcade's settings directory.",
    # replay.goose
    "replay_inner": "Shared implementation of `replay` and `replay_cues`.",
    # project.goose
    "local": "Run a local game from a project's `main.goose`: parses `--seed`, `--replay`, `--record` and `--info FILE` (writes the game's `info_text` and exits), then otherwise plays the game in the terminal or replays a file headlessly and prints `Score` and `Complete`. Returns the process status (0 success, 1 failure, 2 for bad options).",
    # arcade.goose
    "Screen": "The arcade's state for a running game: Playing, Paused or Finished.",
    "GAME_TIMER": "Event-loop timer id of the 8 ms game timer.",
    "CATEGORIES": "Score categories per game (4).",
    "BACKGROUND": "The arcade background colour, `0x090b14`.",
    "MAX_VIEW_H": "Tallest drawable area in logical pixels (200).",
    "Arcade": "The state of one game in the arcade: its `GameInfo`, game value, seed, input tracker, surface, scratch buffers, screen, best scores and recording state.",
    "stage_for": "Where the game's drawing area sits in the terminal, from the rules the arcade paints with (Viewport fills up to the maximum view; Board zooms by whole numbers up to `max_zoom` and centres).",
    "quit_key": "Whether a key press is Q or Ctrl+C.",
    "plain": "Whether a key has no Ctrl, Alt or Super modifier.",
    "running": "Whether the simulation is advancing (playing and the terminal is large enough).",
    "begin_session": "Reset held keys, pointer edges and the clock when play starts or resumes.",
    "set_screen": "Change the arcade screen and reset input state.",
    "restart": "Start a fresh run: bump the owner identity, call the game's `reset`, clear cues and recording.",
    "high": "The stored best for a category, loaded on first use.",
    "record_input": "Append the tick's input to the replay being recorded.",
    "finish": "After each step, record a completed run's score once and move to the Finished screen.",
    "tick": "One wake of the 60 Hz timer: runs up to five steps, each followed by `cue_end_step`, and reports whether to redraw.",
    "handle_key": "Handle one key event: quit, pause, resume, restart and gameplay input.",
    "update_game": "Process one Loon event for a running game (keys, mouse, timer, resize, focus) and manage the game timer. The Library and `play` both call it.",
    "text_style": "A text style on the arcade background colour.",
    "put": "Write text at a terminal cell.",
    "paint_arcade": "Paint the whole arcade frame: status row, composited layers, text labels, pause and finish overlays, and the controls row.",
    "terminal_options": "Terminal options with mouse motion, focus, extended-key and all-key reporting enabled.",
    "poll_shutdown": "Report a pending interrupt (Ctrl+C or SIGTERM) to the event loop.",
    "new_arcade": "Create the arcade state for a game, paused when the terminal is too small.",
    # developer.goose
    "toolkit_files": "Files that make up the toolkit bundle, in the order they are packed and unpacked.",
    "valid_slug": "Whether a name is a valid game slug: 1 to 32 lowercase letters, digits and dashes, not starting or ending with a dash and not a Windows device name.",
    "project_name": "Extract the slug from `name` or `studio/name` (one optional prefix).",
    "write_platform": "Write the git-ignored `<directory>/platform/loon.goose` that selects Loon's operating-system backend (`posix` or `windows`); every command that compiles a project calls it first.",
    "write_toolkit": "Unpack the toolkit bundle into `<slug>/.termcade-sdk`, with the release workflow in `.github/workflows` (its Termcade version filled in).",
    "scaffold": "Create a starter project (`dev new`); removes everything it wrote if any step fails.",
    "run_project": "Run `goose run --offline` for a project (`dev play`), or with `--replay replay.txt` (`dev check`).",
    "command": "Dispatch `termcade dev new`, `play`, `check` and `build`; returns the exit status.",
    # version.goose
    "VERSION": "The Termcade version this source builds.",
    # font.goose
    "font_rows": "The glyph bitmaps, five octal digits per glyph, in `FONT_ORDER`.",
    "GLYPH_WIDTH": "Font glyph width in font pixels (3).",
    "GLYPH_HEIGHT": "Font glyph height in font pixels (5).",
    "glyph_index": "Index of a character in `FONT_ORDER`; lowercase maps to capitals (except `x`) and unknown characters to the blank glyph.",
    "text_px_centered": "Draw pixel-font text centred on a logical x.",
    "FONT_ORDER": "The characters the pixel font draws: `0-9`, `A-Z`, `: . - + ! / % ?`, lowercase `x` and space.",
    "text_width_px": "Width in logical pixels of text at a size (4 columns per character minus the last gap).",
    "text_px": "Draw text with the 3x5 pixel font and return its width. `size` multiplies each font pixel.",
    "text_px_shadow": "Same as `text_px`, with a one-pixel drop shadow; returns the width.",
}

GROUPS = [
    ("game", "Game contract and fit", "What a game declares and what the engine says about it. A game supplies five functions (`create`, `reset`, `step`, `draw`, `result`) and a `GameInfo`; `local` runs them.", [
        ("game-types", "Types", ["GameInfo", "Timing", "Fit", "Result", "LayerSpec", "MAX_LAYERS"]),
        ("game-run", "Running a game", ["local", "valid", "is_timed", "cells_needed", "fits", "pick_scale", "clock_text"]),
        ("game-random", "Random numbers and seeds", ["Rng", "rng", "next_u32", "below", "seed_value"]),
        ("game-detail", "Pixel detail", ["Detail", "detail_name", "detail_from_name", "detail_step", "decimal", "auto_detail_for", "negotiate_terminal", "resolve_detail", "detail_rank", "mode_rank", "rank_mode", "effective_mode"]),
    ]),
    ("input", "Input", "Everything `step` can read. Logical buttons are the portable core; the pointer and raw keys are optional extras.", [
        ("input-core", "Input and buttons", ["Input", "MAX_TYPED", "Button", "buttons", "bit", "slot", "down", "pressed", "released", "steps", "holding", "charged", "Repeat", "repeat", "typed", "type_char", "typed_scalar", "key_mask"]),
        ("input-pointer", "Pointer", ["PointerButton", "pointer_bit", "pointer_down", "pointer_pressed", "pointer_released", "pointer_pixel", "pointer_button_of"]),
        ("input-raw", "Raw keys", ["RAW_COUNT", "RAW_LEFT", "RAW_RIGHT", "RAW_UP", "RAW_DOWN", "RAW_SPACE", "RAW_ENTER", "raw_bit", "raw_key", "raw_id", "raw_down", "raw_pressed", "raw_event"]),
        ("input-tracker", "Key tracker", ["MAPPED_COUNT", "mapped_id", "mapped_bit", "tracker_mask", "tracker_exact", "tracker_raw"]),
        ("input-replay", "Replay tokens", ["REPLAY_LETTERS", "ReplayRun", "parse_run", "format_run", "tick_input"]),
    ]),
    ("canvas", "Canvas and layers", "The drawing surface handed to `draw`, the drawing primitives and the layer machinery behind them.", [
        ("canvas-types", "Canvas", ["Canvas", "Scratch", "Label", "LayerSlot", "Layers"]),
        ("canvas-colour", "Colours", ["rgb", "rgba", "mix", "lighten", "darken", "solid", "over", "fade"]),
        ("canvas-coords", "Coordinates", ["floor_div", "floor_f", "dev_x", "dev_y", "dev_xf", "dev_yf", "device_w", "device_h", "fine"]),
        ("canvas-draw", "Drawing", ["fill_rect", "plot", "clear", "outline", "gradient", "line", "line_f", "fill_ellipse", "fill_circle", "ring", "spark", "fill_device", "draw_art", "dim_surface", "dim_other_layers"]),
        ("canvas-text", "Text layer", ["label", "label_centered", "label_color", "overlay_text", "flush_labels"]),
        ("canvas-layers", "Layers", ["layer", "resolve_layers", "begin_layers", "begin_canvas", "render_layers", "mode_canvas", "layer_surface", "layer_surface_0", "layer_surface_1", "layer_surface_2", "layer_surface_3", "layer_surface_4", "OVERLAY_LAYER"]),
    ]),
    ("draw", "Drawing names", "The `termcade::` spellings of the Loon drawing vocabulary, so a game never writes `loon::`. Every type is an alias of the Loon type and every function forwards one call to Loon; the values are identical. Goose does not resolve enum variants through an alias, so the surface modes are constants.", [
        ("draw-types", "Types", ["Pixel", "Style", "Color", "Rect", "Surface", "SurfaceMode", "Image", "Frame", "TerminalSize"]),
        ("draw-constants", "Modes and colours", ["FULL_BLOCK", "HALF_BLOCK", "QUADRANT", "SEXTANT", "OCTANT", "BRAILLE", "COLOR_DEFAULT", "color_rgb", "color_indexed"]),
        ("draw-functions", "Pixels, surfaces and text", ["pixel", "pixel_rgba", "surface_get", "surface_resize", "surface_draw", "surface_line", "surface_fill_rect", "surface_clear", "surface_cell_size", "text_width", "frame_begin"]),
    ]),
    ("font", "Pixel font", "A 3x5 pixel font for digits, capitals and a little punctuation, drawn with canvas rectangles.", [
        ("font-draw", "Drawing text", ["text_px", "text_px_shadow", "text_px_centered", "text_width_px"]),
        ("font-data", "Font data", ["FONT_ORDER", "font_rows", "GLYPH_WIDTH", "GLYPH_HEIGHT", "glyph_index"]),
    ]),
    ("fx", "Effects", "Juice: Emden-backed particles, screen shake, colour flash, hit-stop, easing and tweens. State lives in an `Fx` the game owns and updates once per tick.", [
        ("fx-state", "Effect state", ["Fx", "Burst", "fx_create", "fx_reset", "fx_update", "fx_particle_count", "fx_world", "unit", "PARTICLE_CAPACITY", "Motion", "Look", "ParticleStores", "Particle"]),
        ("fx-do", "Emitting and drawing", ["fx_emit", "fx_emit_rect", "fx_shake", "fx_flash", "fx_freeze", "shake_offset", "fx_draw_particles", "fx_draw_flash", "round"]),
        ("fx-ease", "Easing and tweens", ["ease_in_quad", "ease_out_quad", "ease_out_cubic", "ease_in_out_cubic", "ease_out_back", "ease_out_bounce", "lerp", "Tween", "tween_start", "tween_tick", "tween_active", "tween_t"]),
    ]),
    ("sound", "Sound cues", "A game reports what happened as numbered cues; the host decides what each one sounds like. Cues are output, like the score.", [
        ("cues", "Cues", ["cue", "cue_end_step", "cue_count", "cue_at", "cues_clear", "Cue", "CueLog", "cue_log", "CUES_PER_STEP", "CUES_PENDING"]),
        ("sound-setting", "Sound setting", ["SoundLevel", "level_name", "level_from_name", "level_step", "level_gain", "mute_from_environment", "sound_file", "load_sound_level_from", "save_sound_level_to", "load_sound_level", "save_sound_level"]),
    ]),
    ("scores", "Scores and settings", "Best scores and the player's saved settings, stored under the data directory.", [
        ("scores-best", "Best scores", ["HighScore", "data_home", "score_directory", "better", "high_score", "record_score", "ensure_directory"]),
        ("scores-detail", "Pixel detail setting", ["detail_directory", "detail_file", "load_detail_from", "save_detail_to", "load_detail", "save_detail"]),
    ]),
    ("replays", "Replays", "Headless play for tests and `dev check`.", [
        ("replay-run", "Replaying", ["replay", "replay_cues", "replay_inner"]),
    ]),
    ("arcade", "Arcade run loop", "The engine that runs a game in the terminal. Games rarely call these; the Library, `play` and tests do.", [
        ("arcade-state", "State", ["Arcade", "Pointer", "Stage", "Screen", "new_arcade", "stage_for", "running", "restart", "high", "begin_session", "set_screen"]),
        ("arcade-events", "Events and steps", ["update_game", "handle_key", "note_key", "note_mouse", "sample", "confirm_holds", "fill_pointer", "tick", "turn", "finish", "quit_key", "plain", "held_timeouts", "record_flush", "record_input"]),
        ("arcade-paint", "Painting", ["paint_arcade", "text_style", "put", "backdrop", "terminal_options", "poll_shutdown", "play", "GAME_TIMER", "CATEGORIES", "BACKGROUND", "MAX_VIEW_W", "MAX_VIEW_H"]),
    ]),
    ("developer", "Developer commands", "The `dev` subcommands in `src/developer.goose` (namespace `termcade_dev`) and the version constant.", [
        ("dev-commands", "Commands", ["command", "scaffold", "run_project", "valid_slug", "project_name", "write_toolkit", "write_platform", "toolkit_files", "VERSION", "SIM_VERSION", "build_project", "replace_all", "VERSION_MARK"]),
    ]),
    ("packaging", "Packaging and installing games", "What `dev build`, `install`, `games` and `uninstall` are made of: `src/packaging.goose` (namespace `termcade_pack`, pure data handling and the `tar` and folder helpers) and `src/install.goose` (namespace `termcade_install`, the commands and the list of installed games the Library shows). `info_text` and `single_line` are in `src/project.goose` because every game gets `--info` from `termcade::local`. See Build and publish a game and Install games for how they are used.", [
        ("pack-sha", "SHA-256 and checksum files", ["sha256_hex", "sha256_file", "SHA_K", "ChecksumLine", "is_hex_digest", "parse_checksums", "checksum_for", "update_checksums", "assets_for", "line_count", "first_line"]),
        ("pack-platform", "Platforms and asset names", ["Platform", "platform_of_executable", "supported", "current_platform", "archive_extension", "executable_name", "asset_name", "parse_asset", "valid_id"]),
        ("pack-release", "Release immutability", ["http_status", "release_is_immutable"]),
        ("pack-facts", "Game facts and references", ["info_text", "single_line", "Facts", "decimal_value", "set_text", "parse_facts", "install_record", "RepoRef", "name_char", "parse_repo", "redirect_tag"]),
        ("pack-tools", "Archives and folders", ["tar_program", "pack_archive", "unpack_archive", "remove_tree"]),
        ("install-commands", "Install, games and uninstall", ["install", "list_games", "uninstall", "install_usage", "confirm", "padded", "fetch", "fetch_headers", "explain_curl", "missing_curl", "missing_tar", "release_base", "base_is_overridden", "DEFAULT_BASE", "RECORD", "games_directory", "game_directory", "lowercase", "DEFAULT_API", "api_base", "api_token", "release_immutability"]),
        ("install-list", "Installed games", ["Span", "Item", "Installed", "field", "add_text", "read_record", "load", "executable"]),
    ]),
]

ITEM = re.compile(r"^(?:(?:root|recursive) )*(fn|struct|enum|type|const|let|var)\s+(\w+)")


def extract(path):
    lines = path.read_text(encoding="utf-8").split("\n")
    items, comment, i = [], [], 0
    while i < len(lines):
        line = lines[i]
        if line.startswith("//"):
            if not line[2:].strip().startswith("----"):
                comment.append(line[2:].strip())
            i += 1
            continue
        m = ITEM.match(line)
        if m:
            kind, name = m.groups()
            if kind == "fn":
                sig = line
                while "{" not in sig and i + 1 < len(lines):
                    i += 1
                    sig += " " + lines[i].strip()
                sig = re.sub(r"\s+", " ", sig.split("{")[0]).strip()
            elif kind in ("struct", "enum"):
                body = [line]
                j = i
                if "}" not in line:
                    while j + 1 < len(lines) and not lines[j + 1].startswith("}"):
                        j += 1
                        body.append(lines[j])
                    body.append("}")
                sig = "\n".join(body)
            else:
                j = i
                text = [line]
                while not text[-1].rstrip().endswith(";") and j + 1 < len(lines):
                    j += 1
                    text.append(lines[j])
                sig = "\n".join(text).rstrip(";")
                if len(text) > 3:
                    sig = text[0].rstrip(" [") + " [ ... ]"
            items.append({"name": name, "kind": kind, "sig": sig, "doc": " ".join(comment), "line": i + 1})
            comment = []
        elif not line.strip() == "" and not line.startswith((" ", "}")):
            comment = []
        i += 1
    return items


def inline(text):
    """Source comments and descriptions use backticks for code."""
    return re.sub(r"`([^`]+)`", lambda m: f"<code>{escape(m.group(1))}</code>", escape(text, quote=False))


def main(checkout, output, sha):
    checkout = Path(checkout)
    found = {}
    for module in FILES:
        for item in extract(checkout / "src" / f"{module}.goose"):
            item["file"] = f"src/{module}.goose"
            if item["name"] in found:
                raise SystemExit(f"Duplicate declaration {item['name']}")
            found[item["name"]] = item
    assigned = [name for _, _, _, subs in GROUPS for _, _, names in subs for name in names]
    missing = sorted(set(found) - set(assigned))
    unknown = sorted(set(assigned) - set(found))
    repeated = sorted({n for n in assigned if assigned.count(n) > 1})
    if missing or unknown or repeated:
        raise SystemExit(f"Unassigned: {missing}\nUnknown: {unknown}\nRepeated: {repeated}")
    blank = sorted(n for n in assigned if not (DESC.get(n) or found[n]["doc"]))
    if blank:
        raise SystemExit(f"No description for: {blank}")
    parts = []
    total = 0
    for gid, title, intro, subs in GROUPS:
        out = [f'<section>\n  <h2 id="{gid}">{escape(title)}</h2>\n  <p>{inline(intro)}</p>']
        for sid, subtitle, names in subs:
            out.append(f'  <h3 id="{sid}">{escape(subtitle)}</h3>')
            for name in names:
                item = found[name]
                total += 1
                doc = DESC.get(name) or item["doc"]
                if not doc:
                    raise SystemExit(f"No description for {name}")
                link = f'{REPO}/blob/{sha}/{item["file"]}#L{item["line"]}'
                if item["kind"] in ("struct", "enum") and "\n" in item["sig"]:
                    code = (f'<div class="listing"><pre tabindex="0"><code>{escape(item["sig"])}</code></pre></div>')
                else:
                    code = f'<p class="signature"><code>{escape(item["sig"])}</code></p>'
                out.append(
                    f'  <div class="api-item" id="{escape(name)}">\n    <h4><a href="#{escape(name)}">{escape(name)}</a>'
                    f' <span class="api-kind">{item["kind"]}</span></h4>\n    {code}\n    <p>{inline(doc)}'
                    f' <a class="source" href="{link}">{item["file"]}:{item["line"]}</a></p>\n  </div>')
        out.append("</section>")
        parts.append("\n".join(out))
    intro = (
        '<section>\n  <h2 id="overview">Overview</h2>\n'
        f'  <p>This reference lists all {total} top-level declarations in the toolkit sources in <a href="{REPO}/tree/{sha}/src"><code>src/</code></a>, '
        f'generated from the Termcade source at <a href="{REPO}/tree/{sha}"><code>{sha}</code></a>. '
        'Everything lives in the <code>termcade</code> namespace except the developer commands (<code>termcade_dev</code>) and the packaging and install code (<code>termcade_pack</code> and <code>termcade_install</code>). '
        'Import it with <code>import termcade from "./.termcade-sdk";</code> in a scaffolded project; Goose has no private declarations, so helper functions are listed too. '
        'The Library, splash and sound host (<code>app/</code>, <code>sound/</code>) are part of the executable, not the toolkit.</p>\n'
        '  <h3 id="how-to-read">How to read this page</h3>\n'
        '  <p>Entries show the Goose signature as written, with <code>fn</code> for functions, <code>struct</code> and <code>enum</code> for types and <code>const</code>, <code>let</code> and <code>var</code> for values. '
        'Generic parameters such as <code>Step</code> and <code>GameResult</code> stand for functions you pass in. '
        'Each entry links to its line in the source. Types and functions most games use are under Game contract, Input, Canvas and layers, Effects and Sound cues.</p>\n</section>')
    html = intro + "\n" + "\n".join(parts) + "\n"
    Path(output).write_text(html, encoding="utf-8")
    print(f"{total} declarations at {sha} written to {output}")


if __name__ == "__main__":
    main(*sys.argv[1:4])
