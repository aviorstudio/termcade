namespace termcade_board;

import termcade;
import verify.verify;
import loon.terminal;
import json;
import os;
import std;

// The leaderboard client. Everything that talks to the leaderboard backend (termcade-be) goes through here:
//
//   * Identity is a display name and a per-install key. The key is 32 random bytes as 64 hex digits, made on the first
//     submission and kept in `<data>/termcade/leaderboard/install-key` with mode 0600. The server stores only its hash.
//   * The network is the system `curl`, as for `termcade install`. The key never appears in a command line: it goes to curl
//     in a header file.
//   * A run is replayed locally with the same simulation the server uses before anything is sent, so a run that would be
//     refused is explained here and nothing is uploaded.
//   * Nothing is sent unless the player confirms it, and every failure leaves the game, the local scores and the Library
//     working.
//
// The API base is `https://api.termca.de`, or TERMCADE_API_BASE (https only, unless it is set, which also allows http for a
// backend on this machine).

const DEFAULT_BASE = "https://api.termca.de";
const KEY_BYTES = 32;
const NAME_MIN = 3;
const NAME_MAX = 20;
// Rows kept from a board response.
const ROWS = 24;
const TOP = 10;

struct Row {
    rank:  i64      = 0,
    score: i64      = 0,
    me:    bool     = false,
    name:  u8[..24] = [],
}

// What a board request found: `ok`, or `message` says why not. `gap` is true when `rows` holds the top of the board and
// then the player's neighbourhood, with ranks that do not follow on.
struct View {
    ok:      bool      = false,
    message: u8[..160] = [],
    rows:    Row[..24] = [],
    gap_at:  i32       = -1,
    sim:     u8[..16]  = [],
}

// What a submission found.
struct Receipt {
    ok: bool = false,
    // The server refused the name (taken, or the install already uses another one).
    name_problem: bool      = false,
    message:      u8[..200] = [],
    score:        i64       = 0,
    best:         i64       = 0,
    rank:         i64       = 0,
    new_best:     bool      = false,
}

// ---- Configuration and identity ----

// The API base without a trailing slash.
fn base_url() -> u8[>..] {
    var base: u8[>..] = [];
    if !env("TERMCADE_API_BASE", base) || base.len == 0 { return str(DEFAULT_BASE); }
    while base.len > 1 && base[base.len - 1] == '/' { base.pop(); }
    return base;
}

fn base_is_overridden() -> bool {
    var base: u8[>..] = [];
    return env("TERMCADE_API_BASE", base) && base.len > 0;
}

fn directory() -> u8[>..] {
    let home = termcade::data_home();
    return if home.len == 0 { [] } else { str(home, "/termcade/leaderboard") };
}

fn is_hex_key(text: const u8[:]) -> bool {
    if text.len != KEY_BYTES * 2 { return false; }
    for c in text { if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) { return false; } }
    return true;
}

fn chmod_private(path: const u8[:]) {
    // Windows keeps a user's data directory private to the user already. Elsewhere a file is made owner-only before it holds
    // anything: it is created empty, restricted, and only then filled (an atomic replace keeps the restriction).
    var family: u8[>..] = [];
    if env("OS", family) && family[..] == "Windows_NT" { return; }
    loon_terminal::run_attached("chmod", ["600", path]);
}

// Writes `text` to `path` so that only the owner can read it, atomically. False on any failure.
fn write_private(path: const u8[:], text: const u8[:]) -> bool {
    if !file_exists(path) {
        if !write_file(path, "") { return false; }
        chmod_private(path);
    }
    return write_file_atomic(path, text);
}

fn make_directory() -> bool {
    let dir = directory();
    return dir.len > 0 && termcade::ensure_directory(dir);
}

// The install key, made and saved on first use. Empty when it cannot be made or saved (nothing is then sent).
fn install_key() -> u8[>..] {
    let dir = directory();
    if dir.len == 0 { return []; }
    let path = str(dir, "/install-key");
    var text: u8[>..] = [];
    if read_file(path, text) {
        while text.len > 0 && (text[text.len - 1] == '\n' || text[text.len - 1] == '\r') { text.pop(); }
        if is_hex_key(text[..]) { return text; }
    }
    var raw: u8[32] = [0; 32];
    if !random_bytes(raw[..]) || !make_directory() { return []; }
    var key: u8[>..] = [];
    for b in raw {
        key.push("0123456789abcdef"[(b >> 4) as i64]);
        key.push("0123456789abcdef"[(b & 15) as i64]);
    }
    if !write_private(path, str(key[..], "\n")) { return []; }
    return key;
}

fn valid_name(name: const u8[:]) -> bool {
    if name.len < NAME_MIN || name.len > NAME_MAX { return false; }
    for c in name { if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-') { return false; } }
    return true;
}

// The saved display name, or empty.
fn saved_name() -> u8[>..] {
    let dir = directory();
    var text: u8[>..] = [];
    if dir.len == 0 || !read_file(str(dir, "/player-name"), text) { return []; }
    while text.len > 0 && (text[text.len - 1] == '\n' || text[text.len - 1] == '\r') { text.pop(); }
    return if valid_name(text[..]) { text } else { [] };
}

fn save_name(name: const u8[:]) -> bool {
    return valid_name(name) && make_directory() && write_file_atomic(str(directory(), "/player-name"), str(name, "\n"));
}

// ---- Boards ----

// The index of the board for `game` and the finished run's `category`, or -1 when the game has none.
fn board_of(game: const u8[:], category: i32) -> i32 {
    let all = termcade_verify::boards();
    for i in termcade_verify::BOARDS { if all[i].game == game && all[i].category == category { return i as i32; } }
    return -1;
}

fn board_game(index: i32) -> const u8[:] { return termcade_verify::boards()[index].game; }
fn board_mode(index: i32) -> const u8[:] { return termcade_verify::boards()[index].mode; }
fn board_timed(index: i32) -> bool { return termcade_verify::boards()[index].timed; }

fn score_text(index: i32, score: i64) -> u8[>..] {
    return if board_timed(index) { termcade::clock_text(score) } else { str(score) };
}

// ---- The network ----

// Runs curl against `path` of the API. `body_path` (a replay file) makes it a POST with the key header file `header_path`.
// Returns the HTTP status, 0 when no HTTP answer came (offline, a timeout, a refused or invalid URL) and -1 when curl is not
// installed. The response body is appended to `body`.
fn request(path: const u8[:], post_from: const u8[:], header_path: const u8[:], body: u8[>..]&) -> i64 {
    if !make_directory() { return 0; }
    let dir = directory();
    let head = str(dir, "/response-head");
    let out = str(dir, "/response-body");
    delete_file(head);
    delete_file(out);
    let base = base_url();
    let url = str(base[..], path);
    let protocols = if base_is_overridden() { "=https,http" } else { "=https" };
    var args: const u8[:][>..] = [];
    for a in ["--silent", "--show-error", "--connect-timeout", "8", "--max-time", "20", "--proto", protocols,
        "--dump-header", head, "--output", out] { args.push(a); }
    let key_header = str("@", header_path);
    let data = str("@", post_from);
    if post_from.len > 0 {
        for a in ["--request", "POST", "--header", "Content-Type: text/plain", "--header", key_header[..], "--data-binary", data[..]] { args.push(a); }
    }
    args.push(url[..]);
    let status = loon_terminal::run_attached("curl", args[..]);
    if status == 127 { return -1; }
    var headers: u8[>..] = [];
    if status != 0 || !read_file(head, headers) { return 0; }
    // The status line of the last response: "HTTP/1.1 201 Created".
    var code: i64 = 0;
    var i = 0;
    while i + 12 <= headers.len {
        if headers[i] == 'H' && headers[i + 1] == 'T' && headers[i + 2] == 'T' && headers[i + 3] == 'P' {
            var j = i;
            while j < headers.len && headers[j] != ' ' && headers[j] != '\n' { j++; }
            var n: i64 = 0;
            var digits = 0;
            j++;
            while j < headers.len && headers[j] >= '0' && headers[j] <= '9' && digits < 3 { n = n * 10 + (headers[j] - 48); j++; digits++; }
            if digits == 3 { code = n; }
        }
        while i < headers.len && headers[i] != '\n' { i++; }
        i++;
    }
    read_file(out, body);
    delete_file(head);
    delete_file(out);
    return code;
}

fn unreachable(status: i64) -> u8[>..] {
    return if status == -1 { str("curl is not installed, so the leaderboard cannot be reached. Your score is saved on this computer.") }
        else { str("The leaderboard could not be reached (offline?). Your score is saved on this computer.") };
}

// The "message" the server gave for an error response, or a plain description.
fn problem(status: i64, body: const u8[:]) -> u8[>..] {
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, error = json::parse(body, doc, decoded);
    let text, ok = json::as_string(json::member(root, "message"));
    if ok && text.len > 0 && text.len <= 160 { return str(text); }
    return str("The leaderboard answered with status ", status, ".");
}

fn copy_name(row: Row&, name: const u8[:]) {
    row.name.clear();
    for i in min(name.len, 24) { row.name.push(name[i]); }
}

fn same_name(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        let x = if a[i] >= 'A' && a[i] <= 'Z' { a[i] + 32 } else { a[i] };
        let y = if b[i] >= 'A' && b[i] <= 'Z' { b[i] + 32 } else { b[i] };
        if x != y { return false; }
    }
    return true;
}

// Adds the entries of a board response to `view`; the player's own are marked.
fn read_entries(body: const u8[:], me: const u8[:], view: View&) -> bool {
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, error = json::parse(body, doc, decoded);
    let entries = json::member(root, "entries");
    guard entries else { return false; }
    fn add(n: json::Node&) {
        if view.rows.len >= ROWS { return; }
        let rank, ok1 = json::as_i64(json::member(n, "rank"));
        let score, ok2 = json::as_i64(json::member(n, "score"));
        let name, ok3 = json::as_string(json::member(n, "name"));
        if !ok1 || !ok2 || !ok3 { return; }
        var row = Row { rank: rank, score: score, me: same_name(name, me), .. };
        copy_name(row, name);
        view.rows.push(row);
    }
    json::each(entries, add);
    return true;
}

// Loads the top of board `index` and, when the player has a name that is not among them, their neighbourhood.
fn load_board(index: i32, view: View&) {
    view.ok = false;
    view.rows.clear();
    view.gap_at = -1;
    view.message.clear();
    let game = board_game(index);
    let mode = board_mode(index);
    let me = saved_name();
    var body: u8[>..] = [];
    let status = request(str("/v1/boards/", game, "/", mode, "?limit=", TOP, "&sim=", termcade::SIM_VERSION)[..], "", "", body);
    if status != 200 {
        let text = if status <= 0 { unreachable(status) } else { problem(status, body[..]) };
        for c in text[..] { if view.message.len < 160 { view.message.push(c); } }
        return;
    }
    if !read_entries(body[..], me[..], view) { for c in "The leaderboard sent something unexpected." { view.message.push(c); } return; }
    view.ok = true;
    if me.len == 0 { return; }
    for row in view.rows[..] { if row.me { return; } }
    var near: u8[>..] = [];
    let around = request(str("/v1/boards/", game, "/", mode, "/around/", me[..], "?span=2&sim=", termcade::SIM_VERSION)[..], "", "", near);
    if around == 200 {
        view.gap_at = view.rows.len as i32;
        if !read_entries(near[..], me[..], view) { view.gap_at = -1; }
    }
}

// ---- Submitting ----

fn finish_receipt(r: Receipt&, text: const u8[:]) {
    r.message.clear();
    for c in text { if r.message.len < 200 { r.message.push(c); } }
}

// Replays are verified here first, then sent. `replay` is the text the arcade recorded for the run.
fn submit(index: i32, replay: const u8[:], name: const u8[:], r: Receipt&) {
    r.ok = false;
    r.name_problem = false;
    if replay.len == 0 { finish_receipt(r, "This run was not recorded, so it cannot be submitted."); return; }
    if replay.len > termcade_verify::MAX_REPLAY_BYTES { finish_receipt(r, "This run is too long to submit."); return; }
    let checked = termcade_verify::verify(index, replay);
    if checked.status != termcade_verify::Status.Ok {
        finish_receipt(r, if checked.status == termcade_verify::Status.Incomplete { "This run did not finish, so it cannot be submitted." }
            else { "This run cannot be verified, so it is not submitted." });
        return;
    }
    if !valid_name(name) { r.name_problem = true; finish_receipt(r, "A name is 3 to 20 letters, digits, _ or -."); return; }
    let key = install_key();
    if key.len == 0 { finish_receipt(r, "The install key could not be saved, so nothing was sent."); return; }
    if !make_directory() { finish_receipt(r, "The leaderboard folder could not be created."); return; }
    let dir = directory();
    let replay_path = str(dir, "/request-replay");
    let header_path = str(dir, "/request-headers");
    if !write_file(replay_path, replay) || !write_private(header_path, str("X-Termcade-Key: ", key[..], "\n")) {
        finish_receipt(r, "The leaderboard folder is not writable.");
        return;
    }
    var body: u8[>..] = [];
    let path = str("/v1/runs?game=", board_game(index), "&mode=", board_mode(index), "&name=", name, "&sim=", termcade::SIM_VERSION,
        "&version=", termcade::VERSION);
    let status = request(path[..], replay_path, header_path, body);
    delete_file(replay_path);
    delete_file(header_path);
    if status <= 0 { finish_receipt(r, unreachable(status)[..]); return; }
    if status != 201 {
        r.name_problem = status == 403;
        finish_receipt(r, problem(status, body[..])[..]);
        return;
    }
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, error = json::parse(body[..], doc, decoded);
    let score, a = json::as_i64(json::member(root, "score"));
    let best, b = json::as_i64(json::member(root, "best_score"));
    let rank, c = json::as_i64(json::member(root, "rank"));
    let fresh, d = json::as_bool(json::member(root, "new_best"));
    if !a || !b || !c { finish_receipt(r, "The leaderboard sent something unexpected."); return; }
    r.ok = true;
    r.score = score;
    r.best = best;
    r.rank = rank;
    r.new_best = fresh;
}
