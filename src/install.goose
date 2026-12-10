namespace termcade_install;

import .packaging;
import .project;
import .scores;
import os;
import std;

// `termcade install`, `games` and `uninstall`, and the list of installed games the Library shows.
//
// Games live in `<data_home>/termcade/games/<id>/`: the game's executable (`<id>`, or `<id>.exe` on Windows) and
// `install.txt`, the record of where it came from. A release is found without the GitHub API: the redirect of
// `<base>/<owner>/<repo>/releases/latest/download/checksums.txt` names the newest tag, and every other download is a
// `<base>/<owner>/<repo>/releases/download/<tag>/<file>` URL. The system `curl` downloads and the system `tar`
// unpacks; both run as child processes on every operating system. The checksum is verified here, in Goose.

const RECORD = "install.txt";
// Where releases are downloaded from unless `TERMCADE_RELEASE_BASE` says otherwise.
const DEFAULT_BASE = "https://github.com";
// Where the release API is called unless `TERMCADE_API_BASE` says otherwise.
const DEFAULT_API = "https://api.github.com";

// The folder holding installed games, `<data_home>/termcade/games`; empty when there is no data directory.
fn games_directory() -> u8[>..] {
    let home = termcade::data_home();
    return if home.len == 0 { [] } else { str(home, "/termcade/games") };
}

// The folder of the installed game `id`; empty when the id is not a valid game id.
fn game_directory(id: const u8[:]) -> u8[>..] {
    let games = games_directory();
    return if games.len == 0 || !termcade_pack::valid_id(id) { [] } else { str(games, "/", id) };
}

// Where releases are fetched from: `https://github.com`, or the value of `TERMCADE_RELEASE_BASE` (a test hook that
// points the downloads at a local server or `file://` folder with the same layout; plain `http` and `file` are
// accepted only then).
fn release_base() -> u8[>..] {
    var base: u8[>..] = [];
    if env("TERMCADE_RELEASE_BASE", base) && base.len > 0 {
        while base.len > 0 && base[base.len - 1] == '/' { base.pop(); }
        return base;
    }
    return str(DEFAULT_BASE);
}

// Where the release API is called: `https://api.github.com`, or the value of `TERMCADE_API_BASE` (a test hook).
fn api_base() -> u8[>..] {
    var base: u8[>..] = [];
    if env("TERMCADE_API_BASE", base) && base.len > 0 {
        while base.len > 0 && base[base.len - 1] == '/' { base.pop(); }
        return base;
    }
    return str(DEFAULT_API);
}

// Whether `TERMCADE_RELEASE_BASE` or `TERMCADE_API_BASE` is set, which also allows plain `http` and `file` URLs.
fn base_is_overridden() -> bool {
    var base: u8[>..] = [];
    var api:  u8[>..] = [];
    return (env("TERMCADE_RELEASE_BASE", base) && base.len > 0) || (env("TERMCADE_API_BASE", api) && api.len > 0);
}

// ---- Installed games ----

// A range of an `Installed` list's text.
struct Span { start: i32 = 0, end: i32 = 0 }

// One installed game: the ranges of its facts in the list's text, and its time-ranked categories.
struct Item {
    id:    Span, name: Span, controls: Span, repo: Span, tag: Span, exe: Span, dir: Span,
    timed: i64 = 0, mutable: i64 = 0,
}

// The installed games, in the order of their folders. Their text lives in `text` and each `Item` points into it.
root struct Installed {
    text:  u8[>..]   = [],
    items: Item[>..] = [],
}

// The text a span covers.
fn field(list: const Installed&, span: Span) -> const u8[:] { return list.text[span.start..span.end]; }

// Append text to the list and return the span it now occupies.
fn add_text(list: Installed&, value: const u8[:]) -> Span {
    let start = list.text.len as i32;
    list.text.append(value);
    return Span { start, list.text.len as i32 };
}

// Read the record of the game in `<games>/<directory>`. False unless it names the same id as the folder, has a
// name and has its executable.
fn read_record(directory: const u8[:], facts: termcade_pack::Facts&) -> bool {
    var text: u8[>..] = [];
    if !read_file(str(games_directory(), "/", directory, "/", RECORD), text) || !termcade_pack::parse_facts(text, facts) { return false; }
    return facts.id == directory && facts.name.len > 0 && facts.exe.len > 0 && facts.repo.len > 0 && facts.tag.len > 0
        && file_exists(str(games_directory(), "/", directory, "/", facts.exe));
}

// Fill `list` from the games folder; games with a missing or damaged record are skipped.
fn load(list: Installed&) {
    list.text.clear();
    list.items.clear();
    let games = games_directory();
    var names: u8[>..] = [];
    if games.len == 0 || !is_dir(games) || !list_dir(games, names) { return; }
    var start = 0;
    for index in names.len {
        if names[index] != '\n' { continue; }
        let directory = names[start..index];
        start = index + 1;
        var facts = termcade_pack::Facts {};
        if !termcade_pack::valid_id(directory) || !read_record(directory, facts) { continue; }
        list.items.push(Item { add_text(list, facts.id), add_text(list, termcade::single_line(facts.name)),
            add_text(list, termcade::single_line(facts.controls)), add_text(list, termcade::single_line(facts.repo)),
            add_text(list, termcade::single_line(facts.tag)), add_text(list, facts.exe), add_text(list, directory), facts.timed, facts.mutable });
    }
}

// The executable of an installed game.
fn executable(list: const Installed&, index: i64) -> u8[>..] {
    return str(games_directory(), "/", field(list, list.items[index].dir), "/", field(list, list.items[index].exe));
}

// `text` with ASCII capitals made lowercase, for comparing repository names and answers.
fn lowercase(text: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    for byte in text { out.push(if byte >= 'A' && byte <= 'Z' { byte + 32 } else { byte }); }
    return out;
}

// ---- Downloading ----

// Tell the player that `curl` could not be started.
fn missing_curl() {
    write_stderr("termcade: curl was not found. Install curl (it ships with Windows 10 and later and with macOS, and is in every Linux package manager) and try again.\n");
}

// Tell the player that `tar` could not be started.
fn missing_tar() {
    write_stderr("termcade: tar was not found. Install tar (it ships with Windows 10 and later and with macOS, and is in every Linux package manager) and try again.\n");
}

// Say what a `curl` exit status means for `url`: not found, network failure or a missing program.
fn explain_curl(status: i32, url: const u8[:]) {
    if status == 127 { missing_curl(); }
    else if status == 22 { write_stderr(str("termcade: not found: ", url, "\nCheck the repository, the tag and that the release has the files `termcade dev build` produces.\n")); }
    else if status == 6 || status == 7 || status == 28 || status == 35 || status == 52 || status == 55 || status == 56 {
        write_stderr(str("termcade: the network request failed (curl exit ", status, ") for ", url, "\nCheck your connection and try again.\n"));
    } else { write_stderr(str("termcade: curl failed with exit ", status, " for ", url, "\n")); }
}

// The options every download uses: fail on HTTP errors, quiet but with error text, a few retries and time limits, and
// only `https` unless the test base is set.
fn fetch(url: const u8[:], output: const u8[:]) -> i32 {
    let protocols = if base_is_overridden() { "=https,http,file" } else { "=https" };
    return loon_terminal::run_attached("curl", ["--fail", "--silent", "--show-error", "--location", "--retry", "3",
        "--connect-timeout", "10", "--max-time", "300", "--proto", protocols, "--proto-redir", protocols, "--output", output, url]);
}

// Request `url` without following the redirect and save the response headers to `headers`.
fn fetch_headers(url: const u8[:], headers: const u8[:], body: const u8[:]) -> i32 {
    let protocols = if base_is_overridden() { "=https,http,file" } else { "=https" };
    return loon_terminal::run_attached("curl", ["--fail", "--silent", "--show-error", "--retry", "3", "--connect-timeout", "10",
        "--max-time", "60", "--proto", protocols, "--dump-header", headers, "--output", body, url]);
}

// The token for the GitHub API from `GITHUB_TOKEN` or `GH_TOKEN`; empty when neither is set.
fn api_token() -> u8[>..] {
    var token: u8[>..] = [];
    if env("GITHUB_TOKEN", token) && token.len > 0 { return token; }
    token.clear();
    if env("GH_TOKEN", token) && token.len > 0 { return token; }
    return [];
}

// Whether the GitHub release `repository@tag` is immutable, from the release API. The request headers (with the
// token, so it never appears in the process list) come from a file inside `staging`. Returns whether the release
// is immutable and whether the answer could be had at all; on failure the reason is already printed.
fn release_immutability(repository: const u8[:], tag: const u8[:], staging: const u8[:]) -> bool, bool {
    let url = str(api_base(), "/repos/", repository, "/releases/tags/", tag);
    var request = str("Accept: application/vnd.github+json\nX-GitHub-Api-Version: 2022-11-28\nUser-Agent: termcade\n");
    let token = api_token();
    if token.len > 0 { request.append(str("Authorization: Bearer ", token, "\n")); }
    let header_file = str(staging, "/api-request.txt");
    if !write_file_atomic(header_file, request) { write_stderr("termcade: could not write the API request\n"); return false, false; }
    let protocols = if base_is_overridden() { "=https,http,file" } else { "=https" };
    let headers = str(staging, "/api-headers.txt");
    let body = str(staging, "/api-release.json");
    let status = loon_terminal::run_attached("curl", ["--silent", "--show-error", "--retry", "3", "--connect-timeout", "10",
        "--max-time", "60", "--proto", protocols, "--header", str("@", header_file), "--dump-header", headers, "--output", body, url]);
    delete_file(header_file);
    if status != 0 { explain_curl(status, url); return false, false; }
    var text: u8[>..] = [];
    read_file(headers, text);
    let code = termcade_pack::http_status(text);
    if code == 404 {
        write_stderr(str("termcade: release not found: ", repository, "@", tag, "\nCheck the repository, the tag and that the release is published (not a draft).\n"));
        return false, false;
    }
    if code == 401 || code == 403 || code == 429 {
        write_stderr(str("termcade: GitHub refused the release lookup for ", repository, "@", tag, " (HTTP ", code, "). It may be rate limiting you; set GITHUB_TOKEN or GH_TOKEN and try again.\n"));
        return false, false;
    }
    if code != 200 {
        write_stderr(str("termcade: the GitHub release lookup for ", repository, "@", tag, " failed (HTTP ", code, ")\n"));
        return false, false;
    }
    var json: u8[>..] = [];
    read_file(body, json);
    return termcade_pack::release_is_immutable(json), true;
}

// Ask a yes or no question on standard output; only `y` or `yes` (any case) is yes, and a closed standard input is no.
fn confirm(prompt: const u8[:]) -> bool {
    write_stdout(prompt);
    flush_stdout();
    var answer: u8[>..] = [];
    if !read_line(answer) { return false; }
    let reply = lowercase(answer);
    return reply == "y" || reply == "yes";
}

// ---- install ----

// Print the usage of `termcade install` and return its exit status 2.
fn install_usage() -> i32 {
    write_stderr("Use termcade install owner/repo[@tag] [--yes] [--mutable]\n");
    return 2;
}

// Install the game released by `owner/repo[@tag]`. `builtin_ids` are the ids of the bundled games, which an
// installed game may not reuse.
fn install(arguments: u8[:][:], builtin_ids: const u8[:][:]) -> i32 {
    var which = -1;
    var yes = false;
    var allow_mutable = false;
    for argument, index in arguments {
        if argument == "--yes" || argument == "-y" { yes = true; }
        else if argument == "--mutable" { allow_mutable = true; }
        else if argument.len > 0 && argument[0] == '-' { return install_usage(); }
        else if which < 0 { which = index; }
        else { return install_usage(); }
    }
    if which < 0 { return install_usage(); }
    let reference, parsed = termcade_pack::parse_repo(arguments[which]);
    if !parsed {
        write_stderr(str("termcade: not a repository reference: ", arguments[which], "\nUse owner/repo or owner/repo@tag, for example aviorstudio/catcher@v1.0.0.\n"));
        return 2;
    }
    let platform = termcade_pack::current_platform();
    if !termcade_pack::supported(platform) {
        write_stderr("termcade: could not tell which system and CPU this Termcade was built for, so no game archive can be chosen. Run an installed release of Termcade, not one started from source.\n");
        return 1;
    }
    let games = games_directory();
    if games.len == 0 || !termcade::ensure_directory(games) {
        write_stderr("termcade: could not create the games folder (no data directory, see XDG_DATA_HOME, LOCALAPPDATA and HOME)\n");
        return 1;
    }
    let staging = str(games, "/.staging-", clock_ns());
    if !termcade::ensure_directory(staging) { write_stderr(str("termcade: could not create ", staging, "\n")); return 1; }
    defer { termcade_pack::remove_tree(staging); }
    let repository = str(reference.owner, "/", reference.repo);
    let base = release_base();
    var tag = str(reference.tag);

    // Which release: the latest one is whatever the redirect of the "latest" download URL points to.
    if tag.len == 0 {
        let url = str(base, "/", repository, "/releases/latest/download/checksums.txt");
        let headers = str(staging, "/headers.txt");
        let status = fetch_headers(url, headers, str(staging, "/redirect.txt"));
        if status != 0 {
            if status == 22 { write_stderr(str("termcade: ", repository, " has no published release with a checksums.txt file\n")); }
            else { explain_curl(status, url); }
            return 1;
        }
        var text: u8[>..] = [];
        read_file(headers, text);
        tag = termcade_pack::redirect_tag(text);
        if tag.len == 0 {
            write_stderr(str("termcade: could not find the latest release of ", repository, ": the download URL did not redirect to a release\nName a tag, for example ", repository, "@v1.0.0.\n"));
            return 1;
        }
    }
    let probe = str(repository, "@", tag);
    let _, usable = termcade_pack::parse_repo(probe);
    if !usable {
        write_stderr(str("termcade: the release tag is not usable: ", tag, "\n"));
        return 1;
    }
    let release = str(base, "/", repository, "/releases/download/", tag);
    let checksums_path = str(staging, "/checksums.txt");
    let status = fetch(str(release, "/checksums.txt"), checksums_path);
    if status != 0 { explain_curl(status, str(release, "/checksums.txt")); return 1; }
    var checksums: u8[>..] = [];
    read_file(checksums_path, checksums);

    // Which file: exactly one archive for this system and CPU.
    let assets = termcade_pack::assets_for(checksums, platform);
    if termcade_pack::line_count(assets) == 0 {
        write_stderr(str("termcade: ", repository, "@", tag, " has no game archive for ", platform.system, " ", platform.arch,
            " (looked for <id>_", platform.system, "_", platform.arch, ".", termcade_pack::archive_extension(platform.system), " in checksums.txt)\n"));
        return 1;
    }
    if termcade_pack::line_count(assets) > 1 {
        write_stderr(str("termcade: ", repository, "@", tag, " has more than one game for this system; a repository must release one game:\n", assets));
        return 1;
    }
    let asset = str(termcade_pack::first_line(assets));
    var found = termcade_pack::Platform {};
    let id = str(asset[..termcade_pack::parse_asset(asset, found)]);
    if !termcade_pack::valid_id(id) {
        write_stderr(str("termcade: the game id in ", asset, " is not usable\n"));
        return 1;
    }

    // Refuse ids that are taken, before asking anything.
    for builtin in builtin_ids {
        if builtin == id {
            write_stderr(str("termcade: the id \"", id, "\" belongs to a bundled game. A game released as ", asset, " must use another id.\n"));
            return 1;
        }
    }
    let target = game_directory(id);
    var previous = termcade_pack::Facts {};
    var replacing = false;
    if is_dir(target) {
        if read_record(id, previous) && lowercase(previous.repo) == lowercase(repository) { replacing = true; }
        else if read_record(id, previous) {
            write_stderr(str("termcade: the id \"", id, "\" is already installed from ", previous.repo, "@", previous.tag, ". Remove it first with: termcade uninstall ", id, "\n"));
            return 1;
        } else {
            write_stderr(str("termcade: ", target, " already exists and is not an installed game. Move it away or run: termcade uninstall ", id, "\n"));
            return 1;
        }
    }

    // Only immutable GitHub releases, unless this game was (or is now) installed with --mutable.
    let mutable = allow_mutable || (replacing && previous.mutable != 0);
    if !mutable {
        let immutable, reachable = release_immutability(repository, tag, staging);
        if !reachable { return 1; }
        if !immutable {
            write_stderr(str("termcade: ", repository, "@", tag, " is not an immutable GitHub release. Ask the author to enable immutable releases and publish a new tag, or install with --mutable.\n"));
            return 1;
        }
    }

    write_stdout(str("Install ", repository, "@", tag, "\n  repository  github.com/", repository, "\n  tag         ", tag, "\n  file        ", asset,
        "\n  game id     ", id, "\n  into        ", target, "\n",
        if mutable { str("  release     NOT immutable: the files at this tag can be changed after publishing (--mutable)\n") }
        else { str("  release     immutable\n") },
        if replacing { str("  replaces    ", previous.repo, "@", previous.tag, "\n") } else { str("") },
        "\nThis downloads a program from that repository and runs it on this computer with your permissions.\n",
        "Termcade checks the download against the release's checksums.txt but cannot tell whether the program is safe.\n",
        "Install only games from people you trust.\n\n"));
    if !yes && !confirm("Install this game? [y/N] ") {
        write_stdout("Cancelled. Nothing was installed.\n");
        return 1;
    }

    // Download, verify, unpack.
    let archive = str(staging, "/", asset);
    write_stdout(str("Downloading ", asset, "\n"));
    let download = fetch(str(release, "/", asset), archive);
    if download != 0 { explain_curl(download, str(release, "/", asset)); return 1; }
    var expected: u8[>..] = [];
    var actual:   u8[>..] = [];
    if !termcade_pack::checksum_for(checksums, asset, expected) {
        write_stderr(str("termcade: checksums.txt does not list ", asset, " exactly once\n"));
        return 1;
    }
    if !termcade_pack::sha256_file(archive, actual) { write_stderr(str("termcade: could not read ", archive, "\n")); return 1; }
    if actual != expected {
        write_stderr(str("termcade: checksum mismatch for ", asset, "\n  expected ", expected, "\n  got      ", actual, "\nNothing was installed.\n"));
        return 1;
    }
    write_stdout("Checksum verified.\n");
    let unpacked = str(staging, "/game");
    if !make_dir(unpacked) { write_stderr(str("termcade: could not create ", unpacked, "\n")); return 1; }
    let extracted = termcade_pack::unpack_archive(archive, unpacked);
    if extracted == 127 { missing_tar(); return 1; }
    let name = termcade_pack::executable_name(id, platform.system);
    let program = str(unpacked, "/", name);
    if extracted != 0 || !file_exists(program) {
        write_stderr(str("termcade: could not unpack ", asset, " (tar exit ", extracted, "); the archive must hold ", name, " at its top level\n"));
        return 1;
    }

    // Ask the game who it is. Running it with --info only writes a file and exits.
    let report = str(staging, "/info.txt");
    let ran = loon_terminal::run_attached(program, ["--info", report]);
    var facts = termcade_pack::Facts {};
    var text: u8[>..] = [];
    if ran != 0 || !read_file(report, text) || !termcade_pack::parse_facts(text, facts) {
        write_stderr(str("termcade: ", name, " did not report its info (--info exit ", ran, "). Was it built with `termcade dev build`?\n"));
        return 1;
    }
    if facts.id != id || facts.name.len == 0 {
        write_stderr(str("termcade: ", name, " reports the id \"", facts.id, "\" but the archive is named for \"", id, "\"\n"));
        return 1;
    }
    termcade_pack::set_text(facts.repo, repository);
    termcade_pack::set_text(facts.tag, tag);
    termcade_pack::set_text(facts.asset, asset);
    termcade_pack::set_text(facts.exe, name);
    termcade_pack::set_text(facts.sha256, actual);
    facts.mutable = if mutable { 1 } else { 0 };
    if !write_file_atomic(str(unpacked, "/", RECORD), termcade_pack::install_record(facts)) {
        write_stderr("termcade: could not write the install record\n");
        return 1;
    }

    // Put it in place.
    if replacing && !termcade_pack::remove_tree(target) {
        write_stderr(str("termcade: could not remove the previous version in ", target, "\n"));
        return 1;
    }
    if !rename_file(unpacked, target) {
        write_stderr(str("termcade: could not move the game into ", target, "\n"));
        return 1;
    }
    write_stdout(str("Installed ", termcade::single_line(facts.name), " (", id, ") from ", repository, "@", tag, ".\nPlay it from the Termcade Library or run ",
        target, "/", name, ". Remove it with: termcade uninstall ", id, "\n"));
    return 0;
}

// ---- games and uninstall ----

// `text` filled with spaces to `width` characters.
fn padded(text: const u8[:], width: i64) -> u8[>..] {
    var out = str(text);
    while out.len < width { out.push(' '); }
    return out;
}

// `termcade games`: print the installed games as a table of id, name and `repo@tag` (marked when mutable).
fn list_games() -> i32 {
    var list = Installed {};
    load(list);
    if list.items.len == 0 {
        write_stdout("No games installed. Install one with: termcade install owner/repo\n");
        return 0;
    }
    var id_width = 2;
    var name_width = 4;
    for item in list.items {
        id_width = max(id_width, item.id.end - item.id.start);
        name_width = max(name_width, item.name.end - item.name.start);
    }
    write_stdout(str(padded("ID", id_width + 2), padded("NAME", name_width + 2), "SOURCE\n"));
    for item in list.items {
        write_stdout(str(padded(field(list, item.id), id_width + 2), padded(field(list, item.name), name_width + 2),
            field(list, item.repo), "@", field(list, item.tag), if item.mutable != 0 { str(" (mutable)") } else { str("") }, "\n"));
    }
    return 0;
}

// `termcade uninstall <id>`: remove an installed game's folder (its high scores stay).
fn uninstall(arguments: u8[:][:]) -> i32 {
    if arguments.len != 1 || !termcade_pack::valid_id(arguments[0]) {
        write_stderr("Use termcade uninstall <id>; termcade games lists the ids\n");
        return 2;
    }
    let directory = game_directory(arguments[0]);
    var facts = termcade_pack::Facts {};
    if directory.len == 0 || !is_dir(directory) {
        write_stderr(str("termcade: no installed game with the id \"", arguments[0], "\"; termcade games lists them\n"));
        return 1;
    }
    // A folder with a damaged record is still removed; its name is then the id.
    if !read_record(arguments[0], facts) { termcade_pack::set_text(facts.name, arguments[0]); }
    if !termcade_pack::remove_tree(directory) {
        write_stderr(str("termcade: could not remove ", directory, "\n"));
        return 1;
    }
    write_stdout(str("Uninstalled ", termcade::single_line(facts.name), " (", arguments[0], "). Its high scores are kept.\n"));
    return 0;
}
