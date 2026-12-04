namespace termcade_dev;

import .platform;
import os;
import std;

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

fn import_path(path: const u8[:], out: u8[>..]&) -> bool {
    for byte in path {
        if byte < 32 || byte == '"' { return false; }
        out.push(if byte == '\\' { '/' } else { byte });
    }
    return true;
}

fn scaffold(requested: const u8[:]) -> i32 {
    var slug: u8[>..] = [];
    if !project_name(requested, slug) {
        write_stderr("Use a lowercase game name with letters, digits, and dashes\n");
        return 2;
    }
    let sdk = str(resource_dir(), "toolkit");
    var library_path: u8[>..] = [];
    var starter:      u8[>..] = [];
    var actions:      u8[>..] = [];
    if !import_path(sdk, library_path) || !file_exists(str(sdk, "/termcade.goose"))
        || !read_file(str(sdk, "/starter.goose"), starter) || !read_file(str(sdk, "/replay.txt"), actions) {
        write_stderr("The Termcade toolkit directory is missing or its path is unsupported\n");
        return 1;
    }
    if !termcade_platform::new_dir(slug) { write_stderr(str("Could not create new project directory: ", slug, "\n")); return 1; }
    let source = str("import termcade from \"", library_path, "\";\n",
        "import loon from \"nicodes/loon@aaba7d3ae31c7530b1ee6b6d7e8d62ef8b24fceb\";\n",
        "import emden from \"aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee\";\n",
        "import .game;\nimport os;\n\n",
        "fn main() {\n",
        "    let starter = spark_run::info();\n",
        "    let info = termcade::GameInfo { name: starter.name, controls: starter.controls,\n",
        "        width: starter.width, height: starter.height, timing: starter.timing, id: \"", slug, "\" };\n",
        "    let status = termcade::local<spark_run::Game>(info, args()[1..],\n",
        "        spark_run::create, spark_run::reset, spark_run::step, spark_run::draw, spark_run::result);\n",
        "    if status != 0 { termcade_platform::exit_code(status); }\n",
        "}\n");
    let entry = str(slug, "/main.goose");
    let game = str(slug, "/game.goose");
    let replay = str(slug, "/replay.txt");
    if !write_file_atomic(entry, source) || !write_file_atomic(game, starter) || !write_file_atomic(replay, actions) {
        delete_file(entry);
        delete_file(game);
        delete_file(replay);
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
