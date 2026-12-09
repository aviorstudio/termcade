namespace termcade_dev;

import .packaging;
import .project;
import .scores;
import .version;
import os;
import std;

let toolkit_files = [
    ".termcade-sdk/termcade.goose",
    ".termcade-sdk/src/arcade.goose", ".termcade-sdk/src/canvas.goose", ".termcade-sdk/src/draw.goose",
    ".termcade-sdk/src/font.goose",
    ".termcade-sdk/src/fx.goose", ".termcade-sdk/src/game.goose", ".termcade-sdk/src/input.goose",
    ".termcade-sdk/src/project.goose", ".termcade-sdk/src/replay.goose",
    ".termcade-sdk/src/scores.goose", ".termcade-sdk/src/sound.goose", ".termcade-sdk/src/version.goose",
    "game.goose", "replay.txt", ".github/workflows/release.yml",
];

// The release workflow names the Termcade release the project was created with in place of this text.
const VERSION_MARK = "__TERMCADE_VERSION__";

// `text` with every `from` replaced by `to`.
fn replace_all(text: const u8[:], from: const u8[:], to: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    var index = 0;
    while index < text.len {
        if index + from.len <= text.len && text[index..index + from.len] == from { out.append(to); index += from.len; }
        else { out.push(text[index]); index++; }
    }
    return out;
}

fn valid_slug(value: const u8[:]) -> bool {
    if value.len == 0 || value.len > 32 || value[0] == '-' || value[value.len - 1] == '-' { return false; }
    for byte in value {
        if (byte < 'a' || byte > 'z') && (byte < '0' || byte > '9') && byte != '-' { return false; }
    }
    // Windows treats these basenames as devices even when they have no extension.
    for reserved in ["con", "prn", "aux", "nul"] { if value == reserved { return false; } }
    return !(value.len == 4 && (value[..3] == "com" || value[..3] == "lpt") && value[3] >= '0' && value[3] <= '9');
}

fn project_name(value: const u8[:], slug: u8[>..]&) -> bool {
    var start = 0;
    for index in value.len {
        if value[index] != '/' { continue; }
        if start > 0 || !valid_slug(value[..index]) { return false; }
        start = index + 1;
    }
    if !valid_slug(value[start..]) { return false; }
    slug.append(value[start..]);
    return true;
}

fn write_toolkit(slug: const u8[:], packed: const u8[:]) -> bool {
    for folder in ["/.termcade-sdk", "/.termcade-sdk/src", "/.github", "/.github/workflows"] {
        if !make_dir(str(slug, folder)) { return false; }
    }
    var start = 0;
    var file = 0;
    for byte, end in packed {
        if byte != 0 { continue; }
        if file >= toolkit_files.len || end == start { return false; }
        let contents = if toolkit_files[file] == ".github/workflows/release.yml" { replace_all(packed[start..end], VERSION_MARK, termcade::VERSION) }
            else { str(packed[start..end]) };
        if !write_file_atomic(str(slug, "/", toolkit_files[file]), contents) { return false; }
        file++;
        start = end + 1;
    }
    return file == toolkit_files.len && start == packed.len;
}

// Loon selects its operating-system backend through the project's generated `platform/loon.goose`, which the
// entry file imports first. It is git-ignored, so every command that compiles a project writes it again.
fn write_platform(directory: const u8[:]) -> bool {
    var family: u8[>..] = [];
    let backend = if env("OS", family) && family[..] == "Windows_NT" { "windows" } else { "posix" };
    return termcade::ensure_directory(str(directory, "/platform"))
        && write_file_atomic(str(directory, "/platform/loon.goose"), str("import loon.terminal.", backend, ";\n"));
}

fn scaffold(requested: const u8[:]) -> i32 {
    var slug: u8[>..] = [];
    if !project_name(requested, slug) {
        write_stderr("Use a lowercase game name with letters, digits, and dashes\n");
        return 2;
    }
    let bundle = str(resource_dir(), "termcade-toolkit-v", termcade::VERSION);
    var packed: u8[>..] = [];
    if !read_file(bundle, packed) {
        write_stderr(str("Could not read the Termcade toolkit: ", bundle, "\n"));
        return 1;
    }
    if !(!is_dir(slug) && make_dir(slug)) { write_stderr(str("Could not create new project directory: ", slug, "\n")); return 1; }
    let source = str("import platform.loon;\n",
        "import termcade from \"./.termcade-sdk\";\n",
        "import loon from \"nicodes/loon@v0.3.0\";\n",
        "import emden from \"nicodes/emden@v0.2.0\";\n",
        "import .game;\nimport os;\n\n",
        "fn main() {\n",
        "    var info = starter::info();\n",
        "    info.id = \"", slug, "\";\n",
        "    let status = termcade::local<starter::Game>(info, args()[1..],\n",
        "        starter::create, starter::reset, starter::step, starter::draw, starter::result);\n",
        "    if status != 0 { exit(status); }\n",
        "}\n");
    let entry = str(slug, "/main.goose");
    if !write_toolkit(slug, packed) || !write_platform(slug) || !write_file_atomic(entry, source) || !write_file_atomic(str(slug, "/.gitignore"), "dist/\nplatform/\n") {
        // The folder was created here a moment ago and holds only what was written, so it can all go.
        termcade_pack::remove_tree(slug);
        write_stderr(str("Could not write starter files in ", slug, "\n"));
        return 1;
    }
    write_stdout(str("Created ", slug, "/game.goose, main.goose, replay.txt and .github/workflows/release.yml\n"));
    return 0;
}

fn run_project(path: const u8[:], check: bool) -> i32 {
    if path.len == 0 { write_stderr("Project directory cannot be empty\n"); return 2; }
    let directory: u8[>..] = if path[0] == '-' { str("./", path) } else { path };
    let main = str(directory, "/main.goose");
    let replay = str(directory, "/replay.txt");
    if !file_exists(main) { write_stderr(str("Missing game entry point: ", main, "\n")); return 1; }
    if check && !file_exists(replay) { write_stderr(str("Missing replay: ", replay, "\n")); return 1; }
    if !write_platform(directory) { write_stderr(str("Could not write ", directory, "/platform/loon.goose\n")); return 1; }
    var compiler: u8[>..] = [];
    if !env("TERMCADE_GOOSE", compiler) || compiler.len == 0 { compiler.append("goose"); }
    let status = if check { loon_terminal::run_attached(compiler, ["run", "--offline", main, "--", "--replay", replay]) }
        else { loon_terminal::run_attached(compiler, ["run", "--offline", main], true) };
    if status == 127 { write_stderr("Could not start Goose. Install the pinned compiler and prepare the toolkit dependencies.\n"); }
    else if status != 0 && !check { write_stderr(str("The local game exited with status ", status, "\n")); }
    return status;
}

// Build the project's game and package it for release (`dev build`): `goose build` writes the executable into
// `<project>/dist`, the game reports its id with `--info`, and the executable is archived as
// `<id>_<System>_<arch>.<tar.gz|zip>` with its SHA-256 recorded in `dist/checksums.txt`.
fn build_project(path: const u8[:]) -> i32 {
    if path.len == 0 { write_stderr("Project directory cannot be empty\n"); return 2; }
    let directory: u8[>..] = if path[0] == '-' { str("./", path) } else { path };
    let main = str(directory, "/main.goose");
    if !file_exists(main) { write_stderr(str("Missing game entry point: ", main, "\n")); return 1; }
    if !write_platform(directory) { write_stderr(str("Could not write ", directory, "/platform/loon.goose\n")); return 1; }
    let platform = termcade_pack::current_platform();
    if !termcade_pack::supported(platform) {
        write_stderr("Could not tell which system and CPU this Termcade was built for, so the archive cannot be named. Run an installed release of Termcade.\n");
        return 1;
    }
    var compiler: u8[>..] = [];
    if !env("TERMCADE_GOOSE", compiler) || compiler.len == 0 { compiler.append("goose"); }
    let dist = str(directory, "/dist");
    let work = str(dist, "/.build");
    if !termcade::ensure_directory(dist) || !termcade_pack::remove_tree(work) || !make_dir(work) {
        write_stderr(str("Could not prepare ", dist, "\n"));
        return 1;
    }
    defer { termcade_pack::remove_tree(work); }

    let built = str(work, "/", termcade_pack::executable_name("game", platform.system));
    let status = loon_terminal::run_attached(compiler, ["build", "--offline", main, "-o", built]);
    if status == 127 { write_stderr("Could not start Goose. Install the pinned compiler and prepare the toolkit dependencies.\n"); return 127; }
    if status != 0 || !file_exists(built) { write_stderr(str("goose build failed with status ", status, "\n")); return if status == 0 { 1 } else { status }; }

    let report = str(work, "/info.txt");
    var facts = termcade_pack::Facts {};
    var text: u8[>..] = [];
    let ran = loon_terminal::run_attached(built, ["--info", report]);
    if ran != 0 || !read_file(report, text) || !termcade_pack::parse_facts(text, facts) {
        write_stderr(str("The built game did not report its info (--info exit ", ran, "). Does main.goose call termcade::local with the game's GameInfo?\n"));
        return 1;
    }
    if !termcade_pack::valid_id(facts.id) {
        write_stderr("The game's GameInfo needs an id of lowercase letters, digits and dashes (up to 48 characters); main.goose sets it with info.id\n");
        return 1;
    }
    let name = termcade_pack::executable_name(facts.id, platform.system);
    let executable = str(dist, "/", name);
    let asset = termcade_pack::asset_name(facts.id, platform);
    let archive = str(dist, "/", asset);
    delete_file(archive);
    if !rename_file(built, executable) { write_stderr(str("Could not write ", executable, "\n")); return 1; }
    let packed = termcade_pack::pack_archive(archive, dist, name);
    if packed == 127 { write_stderr("tar was not found. Install tar (it ships with Windows 10 and later and with macOS) and try again.\n"); return 127; }
    if packed != 0 || !file_exists(archive) { write_stderr(str("Could not create ", archive, " (tar exit ", packed, ")\n")); return 1; }
    var digest:   u8[>..] = [];
    var previous: u8[>..] = [];
    read_file(str(dist, "/checksums.txt"), previous);
    if !termcade_pack::sha256_file(archive, digest)
        || !write_file_atomic(str(dist, "/checksums.txt"), termcade_pack::update_checksums(previous, asset, digest)) {
        write_stderr(str("Could not record the checksum in ", dist, "/checksums.txt\n"));
        return 1;
    }
    write_stdout(str("Built ", executable, "\nPacked ", archive, "\nsha256 ", digest, "\nUpdated ", dist, "/checksums.txt\n"));
    return 0;
}

fn command(arguments: u8[:][:]) -> i32 {
    if arguments.len > 0 && arguments.len <= 2 {
        let project = if arguments.len == 2 { arguments[1] } else { "." };
        if arguments[0] == "new" && arguments.len == 2 { return scaffold(project); }
        if arguments[0] == "play" { return run_project(project, false); }
        if arguments[0] == "check" { return run_project(project, true); }
        if arguments[0] == "build" { return build_project(project); }
    }
    write_stderr("Use termcade dev new <game>, dev play [project], dev check [project], or dev build [project]\n");
    return 2;
}
