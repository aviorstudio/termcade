import termcade from "..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import riffle from "nicodes/riffle@v0.3.0";
import .library;
import .splash;
import termcade.src.developer;
import os;
import std;

fn usage() {
    write_stdout(str("Termcade · Local Goose arcade\n\n",
        "  termcade                         Open the Library of bundled games\n",
        "  termcade --no-splash             Open the Library without the start-up splash\n",
        "  termcade --mute                  Open the Library with sound off (also TERMCADE_MUTE=1)\n",
        "  termcade dev new <game>          Create a playable Goose starter\n",
        "  termcade dev play [project]      Demo a local Goose project\n",
        "  termcade dev check [project]     Replay the project headlessly\n",
        "  termcade --version               Show the arcade version\n",
        "\nUse the pinned Goose compiler to develop games.\n"));
}

fn main() {
    let arguments = args();
    if arguments.len == 1 {
        if !termcade_library::open(termcade_splash::enabled(false), false) { termcade_platform::exit_code(1); }
        return;
    }
    let command = arguments[1];
    // Library flags may come in any order: --no-splash and --mute.
    var splash = true;
    var mute = false;
    var flags = true;
    for argument in arguments[1..] {
        if argument == "--no-splash" { splash = false; }
        else if argument == "--mute" { mute = true; }
        else { flags = false; }
    }
    if flags {
        if !termcade_library::open(splash && termcade_splash::enabled(false), mute) { termcade_platform::exit_code(1); }
        return;
    }
    if command == "dev" { termcade_platform::exit_code(termcade_dev::command(arguments[2..])); return; }
    if arguments.len == 2 {
        if command == "help" || command == "--help" || command == "-h" { usage(); return; }
        if command == "version" || command == "--version" { write_stdout(str("termcade ", termcade::VERSION, "\n")); return; }
    }
    write_stderr("Unknown command. See termcade --help.\n");
    termcade_platform::exit_code(2);
}
