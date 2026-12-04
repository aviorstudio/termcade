namespace termcade_os;

import std;

// Opaque STARTUPINFOW storage for the supported 64-bit Windows target.
struct StartupInfo { words: u64[13] = [0; 13] }
struct ProcessInfo { process: u64 = 0, thread: u64 = 0, process_id: u32 = 0, thread_id: u32 = 0 }

extern "kernel32.dll" {
    fn MultiByteToWideChar(page: u32, flags: u32, input: const u8&, count: i32, output: u16&, capacity: i32) -> i32;
    fn CreateProcessW(application: u64, command: u16&, process_attributes: u64, thread_attributes: u64,
        inherit_handles: i32, flags: u32, environment: u64, directory: u64,
        startup: const StartupInfo&, result: ProcessInfo&) -> i32;
    fn CreateDirectoryW(path: const u16&, attributes: u64) -> i32;
    fn GetStdHandle(kind: u32) -> u64;
    fn GetConsoleMode(console: u64, mode: u32&) -> i32;
    fn SetConsoleMode(console: u64, mode: u32) -> i32;
    fn WriteConsoleW(console: u64, buffer: const u16&, length: u32, count: u32&, reserved: u64) -> i32;
    fn WaitForSingleObject(handle: u64, timeout: u32) -> u32;
    fn GetExitCodeProcess(handle: u64, code: u32&) -> i32;
    fn CloseHandle(handle: u64) -> i32;
    fn ExitProcess(code: u32);
}

fn wide(text: const u8[:]) -> u16[>..] {
    if text.len == 0 || text.len > 131068 { return []; }
    var output: u16[>..] = [];
    output.resize(text.len + 1, 0);
    let count = MultiByteToWideChar(65001, 8, text[0], text.len as i32, output[0], text.len as i32);
    if count == 0 { return []; }
    output.resize(count + 1);
    output[count] = 0;
    return output;
}

fn append_quoted(command: u8[>..]&, value: const u8[:]) {
    command.push('"');
    var slashes = 0;
    for byte in value {
        if byte == '\\' { slashes++; continue; }
        let count = if byte == '"' { slashes * 2 + 1 } else { slashes };
        for _ in count { command.push('\\'); }
        command.push(byte);
        slashes = 0;
    }
    for _ in slashes * 2 { command.push('\\'); }
    command.push('"');
}

fn new_dir(path: const u8[:]) -> bool {
    if path.len <= 1 { return false; }
    let name = wide(path[..path.len - 1]);
    return name.len > 0 && CreateDirectoryW(name[0], 0) != 0;
}

// Loon receives Ctrl+C as a key in its raw Windows console session.
fn start_signals() {}
fn stop_signals() {}
fn interrupted() -> bool { return false; }
fn exit_process(status: i32) { ExitProcess(status as! u32); }

fn process(executable: const u8[:], arguments: const u8[:], recovery: const u8[:]) -> i32 {
    if executable.len <= 1 { return 127; }
    var command: u8[>..] = [];
    append_quoted(command, executable[..executable.len - 1]);
    var start = 0;
    for byte, end in arguments {
        if byte != 0 { continue; }
        command.push(' ');
        append_quoted(command, arguments[start..end]);
        start = end + 1;
    }
    var text = wide(command);
    if text.len == 0 || text.len > 32767 { return 127; }

    let input = GetStdHandle(0xfffffff6);
    let output = GetStdHandle(0xfffffff5);
    let error = GetStdHandle(0xfffffff4);
    var startup = StartupInfo { .. };
    startup.words[0] = 104;
    startup.words[7] = (256 as u64) << 32;
    startup.words[10] = input;
    startup.words[11] = output;
    startup.words[12] = error;

    var saved_input:  u32 = 0;
    var saved_output: u32 = 0;
    let terminal = recovery.len > 0 && GetConsoleMode(input, saved_input) != 0 && GetConsoleMode(output, saved_output) != 0;
    var child = ProcessInfo { .. };
    if CreateProcessW(0, text[0], 0, 0, 1, 0, 0, 0, startup, child) == 0 { return 127; }
    CloseHandle(child.thread);
    var status: u32 = 127;
    if WaitForSingleObject(child.process, 0xffffffff) == 0 { GetExitCodeProcess(child.process, status); }
    CloseHandle(child.process);

    if terminal && status != 0 {
        var current_input:  u32 = 0;
        var current_output: u32 = 0;
        GetConsoleMode(input, current_input);
        GetConsoleMode(output, current_output);
        if current_input != saved_input || current_output != saved_output {
            let ansi = wide(recovery);
            var written: u32 = 0;
            if ansi.len > 0 { WriteConsoleW(output, ansi[0], (ansi.len - 1) as u32, written, 0); }
            SetConsoleMode(input, saved_input);
            SetConsoleMode(output, saved_output);
        }
    }
    return status as! i32;
}
