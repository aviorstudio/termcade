import platform.loon;
import termcade from "..";
import loon from "nicodes/loon@v0.4.0";
import clerk from "github.com/nicodes/goose-clerk@5f75d5ecb1bbbbb0a0308f1674a58ba40e8171cc";
import tls from "github.com/nicodes/goose-tls@v0.2.2";
import aukio from "github.com/nicodes/aukio@v0.1.0";
import platform.aukio;
import emden from "nicodes/emden@v0.3.0";
import gabble from "nicodes/gabble@v0.4.2";
import .library;
import .splash;
import termcade.src.developer;
import termcade.src.install;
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
        "  termcade dev build [project]     Build and package a game into <project>/dist\n",
        "  termcade install owner/repo[@tag] [--yes]  Install a game released on GitHub\n",
        "  termcade games                   List installed games\n",
        "  termcade uninstall <id>          Remove an installed game\n",
        "  termcade --version               Show the arcade version\n",
        "\nUse the pinned Goose compiler to develop games.\n"));
}

fn main() {
    let arguments = args();
    if arguments.len == 1 {
        if !termcade_library::open(termcade_splash::enabled(false), false) { exit(1); }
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
        if !termcade_library::open(splash && termcade_splash::enabled(false), mute) { exit(1); }
        return;
    }
    if command == "install" { exit(termcade_install::install(arguments[2..], termcade_library::builtin_ids())); return; }
    if command == "uninstall" { exit(termcade_install::uninstall(arguments[2..])); return; }
    if command == "games" && arguments.len == 2 { exit(termcade_install::list_games()); return; }
    if command == "dev" { exit(termcade_dev::command(arguments[2..])); return; }
    if arguments.len == 2 {
        if command == "help" || command == "--help" || command == "-h" { usage(); return; }
        if command == "version" || command == "--version" { write_stdout(str("termcade ", termcade::VERSION, "\n")); return; }
    }
    write_stderr("Unknown command. See termcade --help.\n");
    exit(2);
}
