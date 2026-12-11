namespace termcade_board;

import termcade;
import verify.verify;
import loon.terminal;
import clerk;
import json;
import os;
import std;

// The leaderboard client. Everything that talks to the leaderboard backend (termcade-be) and to the player's Clerk account goes
// through here:
//
//   * Identity is a Clerk account. The player signs up or signs in from the terminal with an email code (goose-clerk, a sans-IO
//     client), and a run is sent with `Authorization: Bearer <session token>`, a token minted for that one submission. The server
//     verifies it and uses its `sub`. The name on the board is the account's Clerk username: the player sets and changes it in
//     Clerk through goose-clerk (`username_update`), and Termcade then takes a fresh session token and calls `POST /v1/me/sync`,
//     which copies the token's `username` claim to the leaderboard profile. A server without that route (404 or 405) is fine: the
//     step is skipped.
//   * The only secret kept on disk is Clerk's client token, in `<data>/termcade/leaderboard/client-token` with mode 0600 (the file
//     is created empty, restricted, then filled atomically). The display name of the account is remembered beside it in
//     `account-name`, which is not secret.
//   * The network is the system `curl`, as for `termcade install`. No token ever appears in a command line: request headers go to
//     curl in a private header file, and the response headers (where Clerk rotates the client token) are read from a private
//     `--dump-header` file.
//   * A run is replayed locally with the same simulation the server uses before anything is sent, so a run that would be
//     refused is explained here and nothing is uploaded.
//   * Nothing is sent unless the player confirms it, and every failure leaves the game, the local scores and the Library
//     working. Signed out or offline, the score is still saved locally.
//
// The API base is `https://api.termcade.avior.studio`, or TERMCADE_API_BASE (https only, unless it is set, which also allows http for a
// backend on this machine). The Clerk instance is the production one, or the one named by the publishable key in
// TERMCADE_CLERK_KEY (for the development instance); TERMCADE_CLERK_ORIGIN names a Frontend API on this machine for tests.

const DEFAULT_BASE = "https://api.termcade.avior.studio";
const PRODUCTION_KEY = "pk_live_Y2xlcmsudGVybWNhLmRlJA";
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
    // The server did not accept the session (sign in again): the account screen is the way forward.
    signin_problem: bool      = false,
    message:        u8[..200] = [],
    score:          i64       = 0,
    best:           i64       = 0,
    rank:           i64       = 0,
    new_best:       bool      = false,
    // The account has no username on the leaderboard yet: choose one on the account screen.
    needs_username: bool = false,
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

fn valid_name(name: const u8[:]) -> bool {
    if name.len < NAME_MIN || name.len > NAME_MAX { return false; }
    for c in name { if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-') { return false; } }
    return true;
}

// ---- The account ----

/// What an account step found.
enum Answer {
    /// A code was emailed: ask for it.
    CodeSent,
    /// The email is verified and the instance needs a username: ask for it.
    NeedsUsername,
    SignedIn,
    SignedOut,
    /// There is no session to use (never signed in, or Clerk no longer accepts it).
    NotSignedIn,
    /// The step failed; `message` says why in words for the terminal.
    Failed,
    /// Signed in, but the account has no username yet: ask for one (`username_change`).
    ChooseUsername,
    /// The username was changed in Clerk and the leaderboard was told.
    NameSet,
}

struct Reply {
    answer:  Answer    = Answer.Failed,
    message: u8[..160] = [],
}

/// The player's account on this computer: the goose-clerk client (which holds the client token) and the display name.
struct Account {
    client: clerk::Client = clerk::Client { .. },
    // False when no usable Clerk configuration exists (a bad TERMCADE_CLERK_KEY); then every step explains it.
    usable:   bool = false,
    loaded:   bool = false,
    loopback: bool = false,
    // The display name shown for the account, from the session's `username` claim; remembered in `account-name`.
    name: u8[..64] = [],
    // What the player typed to start the flow, used as a display name until a session token names the account.
    typed: u8[..64] = [],
}

fn clerk_config(config: clerk::Config&, loopback: bool&) -> bool {
    var origin: u8[>..] = [];
    if env("TERMCADE_CLERK_ORIGIN", origin) && origin.len > 0 {
        loopback = true;
        return clerk::config_with_origin(origin[..], config);
    }
    var key: u8[>..] = [];
    if env("TERMCADE_CLERK_KEY", key) && key.len > 0 { return clerk::config_from_key(key[..], config); }
    return clerk::config_from_key(PRODUCTION_KEY, config);
}

fn trim_line(text: u8[>..]&) {
    while text.len > 0 && (text[text.len - 1] == '\n' || text[text.len - 1] == '\r') { text.pop(); }
}

fn token_path() -> u8[>..] { return str(directory(), "/client-token"); }
fn name_path() -> u8[>..] { return str(directory(), "/account-name"); }

/// The remembered display name of the account, or empty.
fn account_name() -> u8[>..] {
    let dir = directory();
    var text: u8[>..] = [];
    if dir.len == 0 || !read_file(name_path()[..], text) { return []; }
    trim_line(text);
    return if text.len <= 64 { text } else { [] };
}

/// Loads the Clerk configuration, the saved client token and the display name, once.
fn account_load(a: Account&) {
    if a.loaded { return; }
    a.loaded = true;
    var config = clerk::Config { .. };
    a.usable = clerk_config(config, a.loopback);
    if !a.usable { return; }
    a.client = clerk::client_new(config);
    let dir = directory();
    if dir.len == 0 { return; }
    var text: u8[>..] = [];
    if read_file(token_path()[..], text) { clerk::client_set_token(a.client, text[..]); }
    let name = account_name();
    a.name.clear();
    for c in name[..] { a.name.push(c); }
}

/// True when a client token is saved, so a session can be restored. It says nothing about whether Clerk still accepts it.
fn has_account(a: Account&) -> bool {
    account_load(a);
    return a.usable && clerk::client_token(a.client).len > 0;
}

/// The name to show for the account: the `username` of its session, or what the player typed, or empty.
fn account_label(a: Account&) -> u8[>..] {
    account_load(a);
    return if a.name.len > 0 { str(a.name[..]) } else { [] };
}

// Persists the client token when it changed (and removes the file when it is gone).
fn save_token(a: Account&) {
    if !clerk::token_changed(a.client) { return; }
    let token = clerk::client_token(a.client);
    if token.len == 0 { delete_file(token_path()[..]); delete_file(name_path()[..]); a.name.clear(); clerk::token_saved(a.client); return; }
    if make_directory() && write_private(token_path()[..], str(token, "\n")[..]) { clerk::token_saved(a.client); }
}

fn set_reply(r: Reply&, answer: Answer, text: const u8[:]) {
    r.answer = answer;
    r.message.clear();
    for c in text { if r.message.len < 160 { r.message.push(c); } }
}

// Sends the request of `first` and every follow-up it leads to, through curl, until the step is final.
fn drive(a: Account&, first: clerk::Outcome) -> clerk::Outcome {
    var outcome = first;
    var steps = 0;
    while outcome.kind == clerk::Kind.Send && steps < 6 {
        var head: u8[>..] = [];
        var body: u8[>..] = [];
        let req = outcome.request;
        let status = curl_call(req.method[..], req.url[..], req.headers[..], req.body[..], a.loopback, head, body);
        if status <= 0 {
            outcome = clerk::transport_failed(a.client, false);
            if status == -1 { outcome.message.clear(); outcome.message.append("curl is not installed, so accounts cannot be reached."); }
        } else {
            outcome = clerk::receive(a.client, clerk::Response { status: status, headers: head[..], body: body[..] }, now_seconds());
        }
        save_token(a);
        steps++;
    }
    return outcome;
}

fn now_seconds() -> i64 { return time_ns() / 1000000000; }

fn from_outcome(o: clerk::Outcome, r: Reply&) {
    if o.kind == clerk::Kind.Failed {
        let text = if o.error == clerk::ErrorKey.Network { "The account service could not be reached (offline?). Your score is saved on this computer." } else { o.message[..] };
        set_reply(r, Answer.Failed, text);
        return;
    }
    set_reply(r, if o.kind == clerk::Kind.CodeSent { Answer.CodeSent }
        else if o.kind == clerk::Kind.NeedsUsername { Answer.NeedsUsername }
        else if o.kind == clerk::Kind.Authenticated || o.kind == clerk::Kind.Restored || o.kind == clerk::Kind.Token { Answer.SignedIn }
        else if o.kind == clerk::Kind.SignedOut { Answer.SignedOut }
        else { Answer.NotSignedIn }, "");
}

fn remember(text: u8[..64]&, value: const u8[:]) {
    text.clear();
    for c in value { if text.len < 64 { text.push(c); } }
}

/// The `username` claim of a session token, read without verifying it (the server verifies; this is only for display).
fn claim_username(token: const u8[:], out: u8[..64]&) -> bool {
    var d1 = -1;
    var d2 = -1;
    for i in token.len { if token[i] == '.' { if d1 < 0 { d1 = i; } else if d2 < 0 { d2 = i; } } }
    if d1 < 0 || d2 < 0 { return false; }
    var payload: u8[>..] = [];
    if !clerk::base64url_decode(payload, token[d1 + 1..d2]) { return false; }
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, error = json::parse(payload[..], doc, decoded);
    let name, ok = json::as_string(json::member(root, "username"));
    if !ok || name.len == 0 || name.len > 64 { return false; }
    remember(out, name);
    return true;
}

// Mints a session token for the account (restoring the session from the saved client token first when needed). On success
// `token` holds it; otherwise `r` says why. The display name follows the token's `username` claim.
fn session_token(a: Account&, token: u8[>..]&, r: Reply&) -> bool {
    account_load(a);
    if !a.usable { set_reply(r, Answer.Failed, "The Clerk key is not valid (TERMCADE_CLERK_KEY), so accounts are unavailable."); return false; }
    if !clerk::is_signed_in(a.client) {
        if clerk::client_token(a.client).len == 0 { set_reply(r, Answer.NotSignedIn, "Sign in to submit scores: press A for the account screen."); return false; }
        let restored = drive(a, clerk::session_restore(a.client));
        if restored.kind != clerk::Kind.Restored {
            from_outcome(restored, r);
            if r.answer == Answer.NotSignedIn { set_reply(r, Answer.NotSignedIn, "Your session has ended. Sign in again from the account screen (A)."); }
            return false;
        }
    }
    let minted = drive(a, clerk::session_token_request(a.client, now_seconds(), 10));
    if minted.kind != clerk::Kind.Token {
        from_outcome(minted, r);
        if minted.error == clerk::ErrorKey.SessionExpired { set_reply(r, Answer.NotSignedIn, "Your session has ended. Sign in again from the account screen (A)."); }
        return false;
    }
    token.append(clerk::session_token(a.client));
    var claimed: u8[..64] = [];
    if claim_username(token[..], claimed) && claimed[..] != a.name[..] {
        a.name.clear();
        a.name.append(claimed[..]);
        if make_directory() { write_file_atomic(name_path()[..], str(claimed[..], "\n")[..]); }
    }
    return true;
}

// Tells the leaderboard the account's Clerk username: `POST /v1/me/sync` with a session token that carries it. True when the
// leaderboard has it, or has no such route (an older server reads the claim itself on a submission). Otherwise `message` says why.
fn sync_username(token: const u8[:], message: u8[..160]&) -> bool {
    var body: u8[>..] = [];
    let status = request("POST", "/v1/me/sync", "", token, body);
    if status == 200 || status == 404 || status == 405 { return true; }
    message.clear();
    let text = if status <= 0 { unreachable(status) } else { problem(status, body[..]) };
    for c in text[..] { if message.len < 160 { message.push(c); } }
    return false;
}

// After a sign-in or sign-up: name the account from a fresh session token. With a username, the leaderboard is told; without
// one the player is asked to choose it.
fn finish_sign_in(a: Account&, r: Reply&) {
    var token: u8[>..] = [];
    var probe = Reply { .. };
    if session_token(a, token, probe) {
        var claimed: u8[..64] = [];
        if claim_username(token[..], claimed) {
            var ignored: u8[..160] = [];
            sync_username(token[..], ignored);
            set_reply(r, Answer.SignedIn, "");
            return;
        }
        set_reply(r, Answer.ChooseUsername, "Choose a username for the leaderboard.");
        return;
    }
    set_reply(r, Answer.SignedIn, "");
}

fn run_step(a: Account&, first: clerk::Outcome, r: Reply&) {
    let outcome = drive(a, first);
    if outcome.kind == clerk::Kind.Authenticated { finish_sign_in(a, r); return; }
    from_outcome(outcome, r);
}

fn account_ready(a: Account&, r: Reply&) -> bool {
    account_load(a);
    if a.usable { return true; }
    set_reply(r, Answer.Failed, "The Clerk key is not valid (TERMCADE_CLERK_KEY), so accounts are unavailable.");
    return false;
}

/// Starts a sign-in with an email address or a username; Clerk emails a code.
fn sign_in_begin(a: Account&, identifier: const u8[:], r: Reply&) {
    if !account_ready(a, r) { return; }
    remember(a.typed, identifier);
    run_step(a, clerk::sign_in_begin(a.client, identifier), r);
}

/// Starts a sign-up with an email address; Clerk emails a code. A username is asked for afterwards when the instance needs one.
fn sign_up_begin(a: Account&, email: const u8[:], r: Reply&) {
    if !account_ready(a, r) { return; }
    a.typed.clear();
    run_step(a, clerk::sign_up_begin(a.client, email, ""), r);
}

/// Submits the emailed code.
fn code_submit(a: Account&, code: const u8[:], r: Reply&) {
    if !account_ready(a, r) { return; }
    run_step(a, clerk::code_submit(a.client, code), r);
}

/// Asks for the code again (after a cooldown the library enforces).
fn code_resend(a: Account&, r: Reply&) {
    if !account_ready(a, r) { return; }
    run_step(a, clerk::code_resend(a.client, now_seconds()), r);
}

/// Finishes a sign-up with the username the instance asked for.
fn username_submit(a: Account&, username: const u8[:], r: Reply&) {
    if !account_ready(a, r) { return; }
    remember(a.typed, username);
    run_step(a, clerk::username_submit(a.client, username), r);
}

/// Sets the signed-in account's username in Clerk (Clerk applies its own rules and uniqueness, and its message is shown as it
/// is), then tells the leaderboard with a fresh session token. `NameSet` when both worked.
fn username_change(a: Account&, username: const u8[:], r: Reply&) {
    if !account_ready(a, r) { return; }
    if !valid_name(username) { set_reply(r, Answer.Failed, "A username is 3 to 20 letters, digits, _ or -."); return; }
    var first: u8[>..] = [];
    var probe = Reply { .. };
    if !session_token(a, first, probe) { set_reply(r, if probe.answer == Answer.Failed { Answer.Failed } else { Answer.NotSignedIn }, probe.message[..]); return; }
    let changed = drive(a, clerk::username_update(a.client, username));
    if changed.kind != clerk::Kind.UsernameUpdated {
        from_outcome(changed, r);
        if changed.error == clerk::ErrorKey.SessionExpired { set_reply(r, Answer.NotSignedIn, "Your session has ended. Sign in again from the account screen (A)."); }
        return;
    }
    remember(a.name, username);
    if make_directory() { write_file_atomic(name_path()[..], str(username, "\n")[..]); }
    var fresh: u8[>..] = [];
    var again = Reply { .. };
    if !session_token(a, fresh, again) { set_reply(r, Answer.Failed, "Your username was changed, but the leaderboard could not be told yet. It will be sent with your next score."); return; }
    var claimed: u8[..64] = [];
    if !claim_username(fresh[..], claimed) {
        set_reply(r, Answer.NameSet, "");
        return;
    }
    var why: u8[..160] = [];
    if !sync_username(fresh[..], why) {
        set_reply(r, Answer.Failed, str("Your username was changed, but the leaderboard said: ", why[..])[..]);
        return;
    }
    set_reply(r, Answer.NameSet, "");
}

/// Abandons the sign-in or sign-up in progress.
fn flow_cancel(a: Account&) {
    account_load(a);
    if a.usable { clerk::flow_cancel(a.client); }
}

/// Signs out: the session is removed at Clerk and the saved client token and name are deleted. When Clerk cannot be reached
/// the local session is kept and the answer says so.
fn sign_out(a: Account&, r: Reply&) {
    if !account_ready(a, r) { return; }
    if !clerk::is_signed_in(a.client) && clerk::client_token(a.client).len > 0 {
        // Restore first, so the session to end is known.
        let restored = drive(a, clerk::session_restore(a.client));
        if restored.kind == clerk::Kind.Failed { from_outcome(restored, r); return; }
    }
    let outcome = drive(a, clerk::sign_out(a.client));
    save_token(a);
    if outcome.kind == clerk::Kind.SignedOut { a.name.clear(); delete_file(name_path()[..]); }
    from_outcome(outcome, r);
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

// Runs curl: `method` on `url`, with `headers` (lines of "Name: value", given to curl in a private file, never on the command
// line) and `data` as the body for any method but GET. `loopback_ok` allows plain http. Returns the HTTP status, 0 when no HTTP
// answer came (offline, a timeout, a refused or invalid URL) and -1 when curl is not installed. The response headers (as
// `--dump-header` writes them) are appended to `head` and the body to `body`. Every file holding a credential is created empty,
// restricted to the owner and only then filled, and all are removed afterwards.
fn curl_call(method: const u8[:], url: const u8[:], headers: const u8[:], data: const u8[:], loopback_ok: bool, head: u8[>..]&, body: u8[>..]&) -> i64 {
    if !make_directory() { return 0; }
    let dir = directory();
    let head_path = str(dir, "/response-head");
    let out_path = str(dir, "/response-body");
    let header_path = str(dir, "/request-headers");
    let data_path = str(dir, "/request-body");
    delete_file(head_path[..]);
    delete_file(out_path[..]);
    var status: i64 = 0;
    let ready = write_private(head_path[..], "") && write_private(out_path[..], "") && write_private(header_path[..], headers)
        && (method == "GET" || write_private(data_path[..], data));
    if ready {
        let protocols = if loopback_ok { "=https,http" } else { "=https" };
        var args: const u8[:][>..] = [];
        for a in ["--silent", "--show-error", "--connect-timeout", "8", "--max-time", "20", "--proto", protocols,
            "--max-filesize", "1048576", "--dump-header", head_path[..], "--output", out_path[..], "--request", method] { args.push(a); }
        let header_file = str("@", header_path[..]);
        let data_file = str("@", data_path[..]);
        if headers.len > 0 { for a in ["--header", header_file[..]] { args.push(a); } }
        if method != "GET" { for a in ["--data-binary", data_file[..]] { args.push(a); } }
        args.push(url);
        let run = loon_terminal::run_attached("curl", args[..]);
        if run == 127 { status = -1; }
        else if run == 0 && read_file(head_path[..], head) {
            // The status line of the last response: "HTTP/1.1 201 Created".
            var i = 0;
            while i + 12 <= head.len {
                if head[i] == 'H' && head[i + 1] == 'T' && head[i + 2] == 'T' && head[i + 3] == 'P' {
                    var j = i;
                    while j < head.len && head[j] != ' ' && head[j] != '\n' { j++; }
                    var n: i64 = 0;
                    var digits = 0;
                    j++;
                    while j < head.len && head[j] >= '0' && head[j] <= '9' && digits < 3 { n = n * 10 + (head[j] - 48); j++; digits++; }
                    if digits == 3 { status = n; }
                }
                while i < head.len && head[i] != '\n' { i++; }
                i++;
            }
            read_file(out_path[..], body);
        }
    }
    delete_file(head_path[..]);
    delete_file(out_path[..]);
    delete_file(header_path[..]);
    delete_file(data_path[..]);
    return status;
}

// A request to the leaderboard API. `path` follows the base; `bearer` (a session token) is sent as the Authorization header.
fn request(method: const u8[:], path: const u8[:], post_from: const u8[:], bearer: const u8[:], body: u8[>..]&) -> i64 {
    let base = base_url();
    let url = str(base[..], path);
    var headers: u8[>..] = [];
    if post_from.len > 0 { headers.append("Content-Type: text/plain\n"); }
    if bearer.len > 0 { headers.append("Authorization: Bearer "); headers.append(bearer); headers.append("\n"); }
    var head: u8[>..] = [];
    return curl_call(method, url[..], headers[..], post_from, base_is_overridden(), head, body);
}

fn unreachable(status: i64) -> u8[>..] {
    return if status == -1 { str("curl is not installed, so the leaderboard cannot be reached. Your score is saved on this computer.") }
        else { str("The leaderboard could not be reached (offline?). Your score is saved on this computer.") };
}

// The "error" code of an error response, or empty.
fn problem_code(body: const u8[:]) -> u8[>..] {
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, error = json::parse(body, doc, decoded);
    let text, ok = json::as_string(json::member(root, "error"));
    return if ok && text.len <= 32 { str(text) } else { [] };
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
    let me = account_name();
    var body: u8[>..] = [];
    let status = request("GET", str("/v1/boards/", game, "/", mode, "?limit=", TOP, "&sim=", termcade::SIM_VERSION)[..], "", "", body);
    if status != 200 {
        let text = if status <= 0 { unreachable(status) } else { problem(status, body[..]) };
        for c in text[..] { if view.message.len < 160 { view.message.push(c); } }
        return;
    }
    if !read_entries(body[..], me[..], view) { for c in "The leaderboard sent something unexpected." { view.message.push(c); } return; }
    view.ok = true;
    if me.len == 0 || !valid_name(me[..]) { return; }
    for row in view.rows[..] { if row.me { return; } }
    var near: u8[>..] = [];
    let around = request("GET", str("/v1/boards/", game, "/", mode, "/around/", me[..], "?span=2&sim=", termcade::SIM_VERSION)[..], "", "", near);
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

// Replays are verified here first, then sent with a session token minted for this submission. `replay` is the text the arcade
// recorded for the run. The display name is the account's: the server takes it from the session.
fn submit(index: i32, replay: const u8[:], account: Account&, r: Receipt&) {
    r.ok = false;
    r.signin_problem = false;
    r.needs_username = false;
    if replay.len == 0 { finish_receipt(r, "This run was not recorded, so it cannot be submitted."); return; }
    if replay.len > termcade_verify::MAX_REPLAY_BYTES { finish_receipt(r, "This run is too long to submit."); return; }
    let checked = termcade_verify::verify(index, replay);
    if checked.status != termcade_verify::Status.Ok {
        finish_receipt(r, if checked.status == termcade_verify::Status.Incomplete { "This run did not finish, so it cannot be submitted." }
            else { "This run cannot be verified, so it is not submitted." });
        return;
    }
    var token: u8[>..] = [];
    var reply = Reply { .. };
    if !session_token(account, token, reply) {
        r.signin_problem = reply.answer == Answer.NotSignedIn;
        finish_receipt(r, reply.message[..]);
        return;
    }
    var body: u8[>..] = [];
    let path = str("/v1/runs?game=", board_game(index), "&mode=", board_mode(index), "&sim=", termcade::SIM_VERSION,
        "&version=", termcade::VERSION);
    var status = request("POST", path[..], replay, token[..], body);
    if status == 403 && problem_code(body[..])[..] == "username_required" {
        // The leaderboard has no username for this account yet. When the session token carries one (Clerk has it), tell the
        // leaderboard and send again; otherwise the player has to choose one.
        var claimed: u8[..64]  = [];
        var why:     u8[..160] = [];
        if claim_username(token[..], claimed) && sync_username(token[..], why) {
            body.clear();
            status = request("POST", path[..], replay, token[..], body);
        }
        if status == 403 && problem_code(body[..])[..] == "username_required" {
            r.needs_username = true;
            finish_receipt(r, "Choose a username first.");
            return;
        }
    }
    if status <= 0 { finish_receipt(r, unreachable(status)[..]); return; }
    if status != 201 {
        r.signin_problem = status == 401;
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
