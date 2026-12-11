import platform.loon;
import termcade from "..";
import loon from "nicodes/loon@v0.4.0";
import clerk from "github.com/nicodes/goose-clerk@v0.2.0";
import tls from "github.com/nicodes/goose-tls@v0.2.2";
import emden from "nicodes/emden@v0.3.0";
import termcade.verify.verify;
import termcade.board.board;
import os;
import std;

// The leaderboard client's network and identity steps, driven by tests/test_leaderboard.py against local fake backends:
//   leaderboard submit <game> <category> <replay file>   verify, mint a session token, send; prints one line
//   leaderboard board <game> <category>                  load the board; prints one line per row
//   leaderboard base                                     prints the API base
//   leaderboard name                                     prints the remembered account name
//   leaderboard script                                   reads commands from stdin, one per line, in one process (a sign-in
//                                                        or sign-up spans several steps, so it needs one client):
//       signin <email or username> | signup <email> | code <code> | username <name> | rename <name> | resend | cancel | signout |
//       submit <game> <category> <replay file> | who
//     and prints one `answer=... message=...` line for each.
// TERMCADE_API_BASE, TERMCADE_CLERK_KEY or TERMCADE_CLERK_ORIGIN, and XDG_DATA_HOME come from the test.

fn read_all(path: const u8[:]) -> u8[>..] {
    var text: u8[>..] = [];
    if !read_file(path, text) { write_stderr("cannot read the replay\n"); exit(2); }
    return text;
}

fn answer_name(a: termcade_board::Answer) -> const u8[:] {
    match a {
        CodeSent => { return "code_sent"; },
        NeedsUsername => { return "needs_username"; },
        SignedIn => { return "signed_in"; },
        SignedOut => { return "signed_out"; },
        NotSignedIn => { return "not_signed_in"; },
        Failed => { return "failed"; },
        ChooseUsername => { return "choose_username"; },
        NameSet => { return "name_set"; },
    }
}

fn show(r: termcade_board::Reply) { print("answer=", answer_name(r.answer), " message=", r.message[..]); }

fn submit_line(account: termcade_board::Account&, game: const u8[:], category: const u8[:], replay: const u8[:]) {
    let index = termcade_board::board_of(game, (category[0] - 48) as i32);
    if index < 0 { print("no board"); return; }
    var r = termcade_board::Receipt { .. };
    termcade_board::submit(index, read_all(replay)[..], account, r);
    if r.ok { print("ok score=", r.score, " best=", r.best, " rank=", r.rank, " new_best=", r.new_best); }
    else if r.needs_username { print("failed needs_username message=", r.message[..]); }
    else { print("failed signin_problem=", r.signin_problem, " message=", r.message[..]); }
}

// The words of a line, split on single spaces (the last word keeps the rest of the line).
fn words(line: const u8[:], count: i64) -> const u8[:][>..] {
    var out: const u8[:][>..] = [];
    var start = 0;
    var i = 0;
    while i < line.len {
        if line[i] == ' ' && out.len < count - 1 { out.push(line[start..i]); start = i + 1; }
        i++;
    }
    out.push(line[start..line.len]);
    return out;
}

fn script() {
    var account = termcade_board::Account { .. };
    var line: u8[>..] = [];
    while read_line(line) {
        let w = words(line[..], 4);
        var r = termcade_board::Reply { .. };
        if w[0] == "signin" && w.len > 1 { termcade_board::sign_in_begin(account, w[1], r); show(r); }
        else if w[0] == "signup" && w.len > 1 { termcade_board::sign_up_begin(account, w[1], r); show(r); }
        else if w[0] == "code" && w.len > 1 { termcade_board::code_submit(account, w[1], r); show(r); }
        else if w[0] == "username" && w.len > 1 { termcade_board::username_submit(account, w[1], r); show(r); }
        else if w[0] == "rename" && w.len > 1 { termcade_board::username_change(account, w[1], r); show(r); }
        else if w[0] == "resend" { termcade_board::code_resend(account, r); show(r); }
        else if w[0] == "cancel" { termcade_board::flow_cancel(account); print("cancelled"); }
        else if w[0] == "signout" { termcade_board::sign_out(account, r); show(r); }
        else if w[0] == "who" { print("who=", termcade_board::account_label(account)[..], " has_account=", termcade_board::has_account(account)); }
        else if w[0] == "submit" && w.len > 3 { submit_line(account, w[1], w[2], w[3]); }
        else { print("unknown command"); }
        line.clear();
    }
}

fn main() {
    let a = args();
    if a.len < 2 { exit(2); }
    if a[1] == "base" { print(termcade_board::base_url()[..]); return; }
    if a[1] == "name" { print(termcade_board::account_name()[..]); return; }
    if a[1] == "script" { script(); return; }
    let index = termcade_board::board_of(a[2], (a[3][0] - 48) as i32);
    if index < 0 { print("no board"); return; }
    if a[1] == "submit" {
        var account = termcade_board::Account { .. };
        submit_line(account, a[2], a[3], a[4]);
        return;
    }
    var view = termcade_board::View { .. };
    termcade_board::load_board(index, view);
    if !view.ok { print("failed message=", view.message[..]); return; }
    for i in view.rows.len {
        let row = view.rows[i];
        print("row ", row.rank, " ", row.name[..], " ", row.score, " me=", row.me, if i as i32 == view.gap_at { " after-gap" } else { "" });
    }
    print("rows ", view.rows.len);
}
