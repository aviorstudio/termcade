import platform.loon;
import termcade from "..";
import loon from "nicodes/loon@v0.3.0";
import emden from "nicodes/emden@v0.2.0";
import termcade.verify.verify;
import termcade.board.board;
import os;
import std;

// The leaderboard client's network and identity steps, driven by tests/test_leaderboard.py against a local backend:
//   leaderboard submit <game> <category> <replay file> <name>   verify, then send; prints one line
//   leaderboard board <game> <category>                         load the board; prints one line per row
//   leaderboard base                                            prints the API base
//   leaderboard name                                            prints the saved name
// TERMCADE_API_BASE and XDG_DATA_HOME come from the test.

fn read_all(path: const u8[:]) -> u8[>..] {
    var text: u8[>..] = [];
    if !read_file(path, text) { write_stderr("cannot read the replay\n"); exit(2); }
    return text;
}

fn main() {
    let a = args();
    if a.len < 2 { exit(2); }
    if a[1] == "base" { print(termcade_board::base_url()[..]); return; }
    if a[1] == "name" { print(termcade_board::saved_name()[..]); return; }
    let index = termcade_board::board_of(a[2], (a[3][0] - 48) as i32);
    if index < 0 { print("no board"); return; }
    if a[1] == "submit" {
        var r = termcade_board::Receipt { .. };
        termcade_board::submit(index, read_all(a[4])[..], a[5], r);
        if r.ok { print("ok score=", r.score, " best=", r.best, " rank=", r.rank, " new_best=", r.new_best); }
        else { print("failed name_problem=", r.name_problem, " message=", r.message[..]); }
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
