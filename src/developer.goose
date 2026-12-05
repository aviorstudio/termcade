namespace termcade_dev;

import .platform;
import .version;
import os;
import std;

let toolkit_files = [
    ".termcade-sdk/termcade.goose", ".termcade-sdk/termcade.build", ".termcade-sdk/CMakeLists.txt",
    ".termcade-sdk/src/arcade.goose", ".termcade-sdk/src/canvas.goose", ".termcade-sdk/src/font.goose",
    ".termcade-sdk/src/fx.goose", ".termcade-sdk/src/game.goose", ".termcade-sdk/src/input.goose",
    ".termcade-sdk/src/platform.goose", ".termcade-sdk/src/project.goose", ".termcade-sdk/src/replay.goose",
    ".termcade-sdk/src/scores.goose", ".termcade-sdk/src/sound.goose", ".termcade-sdk/src/version.goose", ".termcade-sdk/src/native/backend.goose.in",
    ".termcade-sdk/src/native/posix.goose.in", ".termcade-sdk/src/native/windows.goose",
    "game.goose", "replay.txt",
];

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
    if !make_dir(str(slug, "/.termcade-sdk")) || !make_dir(str(slug, "/.termcade-sdk/src"))
        || !make_dir(str(slug, "/.termcade-sdk/src/native")) { return false; }
    var start = 0;
    var file = 0;
    for byte, end in packed {
        if byte != 0 { continue; }
        if file >= toolkit_files.len || end == start { return false; }
        if !write_file_atomic(str(slug, "/", toolkit_files[file]), packed[start..end]) { return false; }
        file++;
        start = end + 1;
    }
    return file == toolkit_files.len && start == packed.len;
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
    if !termcade_platform::new_dir(slug) { write_stderr(str("Could not create new project directory: ", slug, "\n")); return 1; }
    let source = str("import termcade from \"./.termcade-sdk\";\n",
        "import loon from \"nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb\";\n",
        "import emden from \"aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416\";\n",
        "import .game;\nimport os;\n\n",
        "fn main() {\n",
        "    let base = starter::info();\n",
        "    let info = termcade::GameInfo { name: base.name, controls: base.controls,\n",
        "        width: base.width, height: base.height, timing: base.timing, fit: base.fit, max_zoom: base.max_zoom, id: \"", slug, "\" };\n",
        "    let status = termcade::local<starter::Game>(info, args()[1..],\n",
        "        starter::create, starter::reset, starter::step, starter::draw, starter::result);\n",
        "    if status != 0 { termcade_platform::exit_code(status); }\n",
        "}\n");
    let entry = str(slug, "/main.goose");
    if !write_toolkit(slug, packed) || !write_file_atomic(entry, source) {
        delete_file(entry);
        for name in toolkit_files { delete_file(str(slug, "/", name)); }
        delete_dir(str(slug, "/.termcade-sdk/src/native"));
        delete_dir(str(slug, "/.termcade-sdk/src"));
        delete_dir(str(slug, "/.termcade-sdk"));
        delete_dir(slug);
        write_stderr(str("Could not write starter files in ", slug, "\n"));
        return 1;
    }
    write_stdout(str("Created ", slug, "/game.goose, main.goose, and replay.txt\n"));
    return 0;
}

fn run_project(path: const u8[:], check: bool) -> i32 {
    if path.len == 0 { write_stderr("Project directory cannot be empty\n"); return 2; }
    let directory: u8[>..] = if path[0] == '-' { str("./", path) } else { path };
    let main = str(directory, "/main.goose");
    let replay = str(directory, "/replay.txt");
    if !file_exists(main) { write_stderr(str("Missing game entry point: ", main, "\n")); return 1; }
    if check && !file_exists(replay) { write_stderr(str("Missing replay: ", replay, "\n")); return 1; }
    var compiler: u8[>..] = [];
    if !env("TERMCADE_GOOSE", compiler) || compiler.len == 0 { compiler.append("goose"); }
    let status = if check { termcade_platform::run(compiler, ["run", "--offline", main, "--", "--replay", replay]) }
        else { termcade_platform::run(compiler, ["run", "--offline", main], true) };
    if status == 127 { write_stderr("Could not start Goose. Install the pinned compiler and prepare the toolkit dependencies.\n"); }
    else if status != 0 && !check { write_stderr(str("The local game exited with status ", status, "\n")); }
    return status;
}

fn command(arguments: u8[:][:]) -> i32 {
    if arguments.len > 0 && arguments.len <= 2 {
        let project = if arguments.len == 2 { arguments[1] } else { "." };
        if arguments[0] == "new" && arguments.len == 2 { return scaffold(project); }
        if arguments[0] == "play" { return run_project(project, false); }
        if arguments[0] == "check" { return run_project(project, true); }
    }
    write_stderr("Use termcade dev new <game>, dev play [project], or dev check [project]\n");
    return 2;
}
