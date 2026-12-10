namespace termcade_pack;

import os;
import std;

// Packaging helpers shared by `dev build`, `install` and the Library: SHA-256, the release asset naming, the
// platform of the running executable, the `--info` text a game prints and the small files kept per installed
// game. Everything here is pure data handling and works the same on every system.

// ---- SHA-256 ----

let SHA_K: u32[64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

// The SHA-256 digest of `data` as 64 lowercase hexadecimal characters.
fn sha256_hex(data: const u8[:]) -> u8[>..] {
    var h:      u32[8]  = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
    var padded: u8[>..] = [];
    padded.append(data);
    padded.push(0x80);
    while padded.len % 64 != 56 { padded.push(0); }
    let bits = data.len as u64 * 8;
    for index: i32 in 8 { padded.push((bits >> ((7 - index) * 8)) as! u8); }
    var w: u32[64] = [0; 64];
    var offset = 0;
    while offset < padded.len {
        for t in 16 {
            let at = offset + t * 4;
            w[t] = (padded[at] as u32 << 24) | (padded[at + 1] as u32 << 16) | (padded[at + 2] as u32 << 8) | padded[at + 3];
        }
        for t in 16..64 {
            let a = w[t - 15];
            let b = w[t - 2];
            let s0 = rotr(a, 7) ^ rotr(a, 18) ^ (a >> 3);
            let s1 = rotr(b, 17) ^ rotr(b, 19) ^ (b >> 10);
            w[t] = w[t - 16] + s0 + w[t - 7] + s1;
        }
        var a = h[0];
        var b = h[1];
        var c = h[2];
        var d = h[3];
        var e = h[4];
        var f = h[5];
        var g = h[6];
        var k = h[7];
        for t in 64 {
            let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
            let choose = (e & f) ^ (~e & g);
            let first = k + s1 + choose + SHA_K[t] + w[t];
            let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
            let majority = (a & b) ^ (a & c) ^ (b & c);
            let second = s0 + majority;
            k = g;
            g = f;
            f = e;
            e = d + first;
            d = c;
            c = b;
            b = a;
            a = first + second;
        }
        h[0] += a;
        h[1] += b;
        h[2] += c;
        h[3] += d;
        h[4] += e;
        h[5] += f;
        h[6] += g;
        h[7] += k;
        offset += 64;
    }
    var out: u8[>..] = [];
    for word in h {
        for nibble: i32 in 8 {
            let digit = ((word >> ((7 - nibble) * 4)) & 15) as! u8;
            out.push(if digit < 10 { '0' + digit } else { 'a' + digit - 10 });
        }
    }
    return out;
}

// The digest of the file at `path`; false when it cannot be read.
fn sha256_file(path: const u8[:], digest: u8[>..]&) -> bool {
    var data: u8[>..] = [];
    if !read_file(path, data) { return false; }
    digest.clear();
    digest.append(sha256_hex(data));
    return true;
}

// ---- Platforms and asset names ----

// The operating system and CPU a Termcade build runs on, spelled as in release asset names: `Linux`, `Darwin` or
// `Windows`, and `x86_64` or `arm64`. Both are empty when unknown.
struct Platform {
    system: const u8[:] = "",
    arch:   const u8[:] = "",
}

// What an executable file is built for, from its header: ELF (Linux), Mach-O (macOS) or PE (Windows) with an
// x86-64 or Arm64 machine type. Goose has no operating-system query, but the arcade binary is built for exactly
// the system it runs on, so reading its own header is one code path everywhere.
fn platform_of_executable(bytes: const u8[:]) -> Platform {
    if bytes.len >= 20 && bytes[0] == 0x7f && bytes[1] == 'E' && bytes[2] == 'L' && bytes[3] == 'F' && bytes[5] == 1 {
        let machine = bytes[18] | (bytes[19] as u32 << 8);
        if machine == 0x3e { return Platform { "Linux", "x86_64" }; }
        if machine == 0xb7 { return Platform { "Linux", "arm64" }; }
        return Platform { "Linux", "" };
    }
    if bytes.len >= 8 && bytes[0] == 0xcf && bytes[1] == 0xfa && bytes[2] == 0xed && bytes[3] == 0xfe {
        let cpu = bytes[4] | (bytes[5] as u32 << 8) | (bytes[6] as u32 << 16) | (bytes[7] as u32 << 24);
        if cpu == 0x01000007 { return Platform { "Darwin", "x86_64" }; }
        if cpu == 0x0100000c { return Platform { "Darwin", "arm64" }; }
        return Platform { "Darwin", "" };
    }
    if bytes.len >= 64 && bytes[0] == 'M' && bytes[1] == 'Z' {
        let at = bytes[60] | (bytes[61] as i64 << 8) | (bytes[62] as i64 << 16) | (bytes[63] as i64 << 24);
        if at >= 0 && at + 6 <= bytes.len && bytes[at] == 'P' && bytes[at + 1] == 'E' && bytes[at + 2] == 0 && bytes[at + 3] == 0 {
            let machine = bytes[at + 4] | (bytes[at + 5] as u32 << 8);
            if machine == 0x8664 { return Platform { "Windows", "x86_64" }; }
            if machine == 0xaa64 { return Platform { "Windows", "arm64" }; }
            return Platform { "Windows", "" };
        }
    }
    return Platform {};
}

// Whether both the system and the CPU of a platform are known.
fn supported(platform: Platform) -> bool { return platform.system.len > 0 && platform.arch.len > 0; }

// The platform of the running Termcade: read from its own executable, found next to the resource directory under
// the name it was started with or the default names. Unknown (both empty) when no executable is found, which is the
// case when the arcade runs from source.
fn current_platform() -> Platform {
    var directory: u8[>..] = [];
    if !resource_dir(directory) { return Platform {}; }
    let arguments = args();
    var started: const u8[:] = "";
    if arguments.len > 0 {
        var start = 0;
        for index in arguments[0].len { if arguments[0][index] == '/' || arguments[0][index] == '\\' { start = index + 1; } }
        started = arguments[0][start..];
    }
    let names = [started, "termcade", "termcade.exe"];
    for name in names {
        var bytes: u8[>..] = [];
        if name.len == 0 || !read_file(str(directory, name), bytes) { continue; }
        let platform = platform_of_executable(bytes);
        if supported(platform) { return platform; }
    }
    return Platform {};
}

// `tar.gz`, or `zip` on Windows where the system `tar` also reads ZIP archives.
fn archive_extension(system: const u8[:]) -> const u8[:] { return if system == "Windows" { "zip" } else { "tar.gz" }; }

// The file name of the executable inside a game's archive.
fn executable_name(id: const u8[:], system: const u8[:]) -> u8[>..] {
    return if system == "Windows" { str(id, ".exe") } else { str(id) };
}

// The release asset for a game on a platform, `<id>_<System>_<arch>.<tar.gz|zip>` (the scheme of Termcade's own
// release archives).
fn asset_name(id: const u8[:], platform: Platform) -> u8[>..] {
    return str(id, "_", platform.system, "_", platform.arch, ".", archive_extension(platform.system));
}

// Split an asset name into its game id and platform: the length of the id, which is the start of `name`, and the
// platform. 0 when it is not `<id>_<System>_<arch>.<tar.gz|zip>` with a known system and architecture.
fn parse_asset(name: const u8[:], platform: Platform&) -> i64 {
    var stem = name;
    var extension: const u8[:] = "";
    if name.len > 7 && name[name.len - 7..] == ".tar.gz" { stem = name[..name.len - 7]; extension = "tar.gz"; }
    else if name.len > 4 && name[name.len - 4..] == ".zip" { stem = name[..name.len - 4]; extension = "zip"; }
    else { return 0; }
    var first = -1;
    var second = -1;
    for index in stem.len {
        if stem[index] != '_' { continue; }
        if first < 0 { first = index; } else if second < 0 { second = index; }
    }
    if first <= 0 || second < 0 { return 0; }
    let system = stem[first + 1..second];
    let arch = stem[second + 1..];
    var known_system: const u8[:] = "";
    for candidate in ["Linux", "Darwin", "Windows"] { if system == candidate { known_system = candidate; } }
    var known_arch: const u8[:] = "";
    for candidate in ["x86_64", "arm64"] { if arch == candidate { known_arch = candidate; } }
    if known_system.len == 0 || known_arch.len == 0 || archive_extension(known_system) != extension { return 0; }
    platform = Platform { known_system, known_arch };
    return first;
}

// Whether `id` is a usable game id: 1 to 48 characters of lowercase letters, digits and dashes, not starting or
// ending with a dash (so it is also a safe file and directory name on every system).
fn valid_id(id: const u8[:]) -> bool {
    if id.len == 0 || id.len > 48 || id[0] == '-' || id[id.len - 1] == '-' { return false; }
    for byte in id {
        if (byte < 'a' || byte > 'z') && (byte < '0' || byte > '9') && byte != '-' { return false; }
    }
    for reserved in ["con", "prn", "aux", "nul"] { if id == reserved { return false; } }
    return !(id.len == 4 && (id[..3] == "com" || id[..3] == "lpt") && id[3] >= '0' && id[3] <= '9');
}

// ---- checksums.txt ----

// Whether `text` is 64 lowercase hexadecimal characters.
fn is_hex_digest(text: const u8[:]) -> bool {
    if text.len != 64 { return false; }
    for byte in text { if (byte < '0' || byte > '9') && (byte < 'a' || byte > 'f') { return false; } }
    return true;
}

// One well-formed `<sha256>  <name>` line (the `sha256sum` format, with an optional `*` before the name) of a
// checksums file.
struct ChecksumLine { digest: const u8[:], name: const u8[:] }

// The well-formed lines of a checksums file, in order; anything else is skipped.
fn parse_checksums(text: const u8[:]) -> ChecksumLine[>..] {
    var lines: ChecksumLine[>..] = [];
    var start = 0;
    for index in text.len + 1 {
        if index < text.len && text[index] != '\n' { continue; }
        var line = text[start..index];
        start = index + 1;
        if line.len > 0 && line[line.len - 1] == '\r' { line = line[..line.len - 1]; }
        if line.len < 67 || !is_hex_digest(line[..64]) || line[64] != ' ' { continue; }
        var name = line[65..];
        if name.len > 0 && (name[0] == ' ' || name[0] == '*') { name = name[1..]; }
        if name.len == 0 { continue; }
        lines.push(ChecksumLine { line[..64], name });
    }
    return lines;
}

// The digest recorded for `name`. False unless exactly one line names it.
fn checksum_for(text: const u8[:], name: const u8[:], digest: u8[>..]&) -> bool {
    var count = 0;
    for line in parse_checksums(text) {
        if line.name != name { continue; }
        count++;
        digest.clear();
        digest.append(line.digest);
    }
    return count == 1;
}

// `text` with the line for `name` replaced, or added at the end, and every other line kept.
fn update_checksums(text: const u8[:], name: const u8[:], digest: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    var replaced = false;
    for line in parse_checksums(text) {
        if line.name == name {
            if !replaced { out.append(str(digest, "  ", name, "\n")); replaced = true; }
        } else {
            out.append(str(line.digest, "  ", line.name, "\n"));
        }
    }
    if !replaced { out.append(str(digest, "  ", name, "\n")); }
    return out;
}

// The assets of a checksums file built for `platform`, as `<id>_<System>_<arch>.<ext>` names, one per line (each
// ending in a newline).
fn assets_for(text: const u8[:], platform: Platform) -> u8[>..] {
    var found: u8[>..] = [];
    for line in parse_checksums(text) {
        var candidate = Platform {};
        if parse_asset(line.name, candidate) > 0 && candidate.system == platform.system && candidate.arch == platform.arch {
            found.append(line.name);
            found.push('\n');
        }
    }
    return found;
}

// How many lines `text` has (each ends in a newline), and its first line.
fn line_count(text: const u8[:]) -> i64 {
    var count = 0;
    for byte in text { if byte == '\n' { count++; } }
    return count;
}

// `text` up to its first newline.
fn first_line(text: const u8[:]) -> const u8[:] {
    for index in text.len { if text[index] == '\n' { return text[..index]; } }
    return text;
}

// ---- Game facts: `--info` output and the install record ----

// The facts a game reports with `--info` and the arcade records at install time. All of them are lines of
// `key: value`; text values are single lines.
root struct Facts {
    id:       u8[>..] = [],
    name:     u8[>..] = [],
    controls: u8[>..] = [],
    width:    i64     = 0,
    height:   i64     = 0,
    timing:   u8[>..] = [],
    // Bit n set means category n ranks by elapsed ticks (GameInfo.timed).
    timed:   i64     = 0,
    toolkit: u8[>..] = [],
    // Only in an install record.
    repo:  u8[>..] = [],
    tag:   u8[>..] = [],
    asset: u8[>..] = [],
    exe:   u8[>..] = [],
    // The SHA-256 of the installed archive.
    sha256: u8[>..] = [],
    // 1 when the game was installed from a release that is not an immutable GitHub release (`install --mutable`).
    mutable: i64 = 0,
}

// The value of a short decimal number, or -1 when `text` is empty, too long or not all digits.
fn decimal_value(text: const u8[:]) -> i64 {
    if text.len == 0 || text.len > 12 { return -1; }
    var value: i64 = 0;
    for byte in text {
        if byte < '0' || byte > '9' { return -1; }
        value = value * 10 + (byte - '0');
    }
    return value;
}

// Replace the contents of `target` with `value`.
fn set_text(target: u8[>..]&, value: const u8[:]) { target.clear(); target.append(value); }

// Read `key: value` lines into `facts`; unknown keys and malformed lines are ignored, and keys that are not
// present keep their value. False when a numeric field is not a number.
fn parse_facts(text: const u8[:], facts: Facts&) -> bool {
    var start = 0;
    for index in text.len + 1 {
        if index < text.len && text[index] != '\n' { continue; }
        var line = text[start..index];
        start = index + 1;
        if line.len > 0 && line[line.len - 1] == '\r' { line = line[..line.len - 1]; }
        var colon = -1;
        for position in line.len { if line[position] == ':' { colon = position; break; } }
        if colon <= 0 { continue; }
        let key = line[..colon];
        var value = line[colon + 1..];
        if value.len > 0 && value[0] == ' ' { value = value[1..]; }
        if key == "id" { set_text(facts.id, value); }
        else if key == "name" { set_text(facts.name, value); }
        else if key == "controls" { set_text(facts.controls, value); }
        else if key == "timing" { set_text(facts.timing, value); }
        else if key == "toolkit" || key == "termcade" { set_text(facts.toolkit, value); }
        else if key == "repo" { set_text(facts.repo, value); }
        else if key == "tag" { set_text(facts.tag, value); }
        else if key == "asset" { set_text(facts.asset, value); }
        else if key == "exe" { set_text(facts.exe, value); }
        else if key == "sha256" { set_text(facts.sha256, value); }
        else if key == "mutable" { facts.mutable = if value == "yes" { 1 } else { 0 }; }
        else if key == "width" || key == "height" || key == "timed" {
            let number = decimal_value(value);
            if number < 0 { return false; }
            if key == "width" { facts.width = number; } else if key == "height" { facts.height = number; } else { facts.timed = number; }
        }
    }
    return true;
}

// The install record kept in `<games>/<id>/install.txt`: the `--info` facts plus where the game came from.
fn install_record(facts: const Facts&) -> u8[>..] {
    return str("id: ", facts.id[..], "\nname: ", facts.name[..], "\ncontrols: ", facts.controls[..],
        "\nwidth: ", facts.width, "\nheight: ", facts.height, "\ntiming: ", facts.timing[..], "\ntimed: ", facts.timed,
        "\ntoolkit: ", facts.toolkit[..], "\nrepo: ", facts.repo[..], "\ntag: ", facts.tag[..],
        "\nasset: ", facts.asset[..], "\nexe: ", facts.exe[..], "\nsha256: ", facts.sha256[..],
        if facts.mutable != 0 { str("\nmutable: yes") } else { str("") }, "\n");
}

// ---- GitHub release API ----

// The status code of the last HTTP response in dumped headers (`HTTP/2 404`), or 0 when there is none.
fn http_status(headers: const u8[:]) -> i64 {
    var status: i64 = 0;
    var start = 0;
    for index in headers.len + 1 {
        if index < headers.len && headers[index] != '\n' { continue; }
        let line = headers[start..index];
        start = index + 1;
        if line.len < 10 || line[0] != 'H' || line[1] != 'T' || line[2] != 'T' || line[3] != 'P' || line[4] != '/' { continue; }
        var space = 5;
        while space < line.len && line[space] != ' ' { space++; }
        if space + 4 > line.len { continue; }
        let code = decimal_value(line[space + 1..space + 4]);
        if code >= 0 { status = code; }
    }
    return status;
}

// Whether the JSON text of a GitHub release has `"immutable": true` as a key of its top-level object. Strings are
// skipped (with their escapes), so text inside the release notes or nested objects never counts.
fn release_is_immutable(json: const u8[:]) -> bool {
    var depth = 0;
    var index = 0;
    while index < json.len {
        let byte = json[index];
        if byte == '{' || byte == '[' { depth++; index++; continue; }
        if byte == '}' || byte == ']' { depth--; index++; continue; }
        if byte != '"' { index++; continue; }
        let start = index + 1;
        index++;
        while index < json.len && json[index] != '"' {
            if json[index] == '\\' { index++; }
            index++;
        }
        let word = json[start..min(index, json.len)];
        index++;
        if depth != 1 || word != "immutable" { continue; }
        while index < json.len && (json[index] == ' ' || json[index] == '\t' || json[index] == '\n' || json[index] == '\r') { index++; }
        if index >= json.len || json[index] != ':' { continue; }
        index++;
        while index < json.len && (json[index] == ' ' || json[index] == '\t' || json[index] == '\n' || json[index] == '\r') { index++; }
        return index + 4 <= json.len && json[index..index + 4] == "true"
            && (index + 4 == json.len || json[index + 4] == ',' || json[index + 4] == '}' || json[index + 4] == ' '
                || json[index + 4] == '\n' || json[index + 4] == '\r' || json[index + 4] == '\t');
    }
    return false;
}

// ---- Repository references ----

// A parsed `owner/repo` or `owner/repo@tag` reference, pointing into the parsed text; `tag` is empty for the latest
// release.
struct RepoRef { owner: const u8[:], repo: const u8[:], tag: const u8[:] }

// Whether a byte may appear in an owner, repository or tag name: letters, digits, `-` and `_`, and `.` when `allow_dot`.
fn name_char(byte: u8, allow_dot: bool) -> bool {
    return (byte >= 'a' && byte <= 'z') || (byte >= 'A' && byte <= 'Z') || (byte >= '0' && byte <= '9')
        || byte == '-' || byte == '_' || (allow_dot && byte == '.');
}

// Parse `owner/repo[@tag]` with GitHub's character sets. Tags may also contain `+`. False for anything else, so a
// reference can be placed in a URL without escaping.
fn parse_repo(text: const u8[:]) -> RepoRef, bool {
    var slash = -1;
    var at = text.len;
    for index in text.len {
        if text[index] == '/' && slash < 0 && at == text.len { slash = index; }
        else if text[index] == '@' && at == text.len { at = index; }
    }
    let none = RepoRef { text[..0], text[..0], text[..0] };
    if slash <= 0 || slash + 1 >= at { return none, false; }
    let owner = text[..slash];
    let repo = text[slash + 1..at];
    if owner.len > 39 || repo.len > 100 || repo[0] == '.' || owner[0] == '-' { return none, false; }
    for byte in owner { if !name_char(byte, false) || byte == '_' { return none, false; } }
    for byte in repo { if !name_char(byte, true) { return none, false; } }
    if repo == "." || repo == ".." { return none, false; }
    var tag = text[..0];
    if at < text.len {
        tag = text[at + 1..];
        if tag.len == 0 || tag.len > 100 || tag[0] == '-' || tag[0] == '.' { return none, false; }
        for byte in tag { if !name_char(byte, true) && byte != '+' { return none, false; } }
    }
    return RepoRef { owner, repo, tag }, true;
}

// The tag in a `Location` header of a redirect to `.../releases/download/<tag>/<asset>`, taken from the dumped
// response headers of a request. Empty when there is no such redirect.
fn redirect_tag(headers: const u8[:]) -> u8[>..] {
    let marker = "/releases/download/";
    var start = 0;
    for index in headers.len + 1 {
        if index < headers.len && headers[index] != '\n' { continue; }
        var line = headers[start..index];
        start = index + 1;
        if line.len > 0 && line[line.len - 1] == '\r' { line = line[..line.len - 1]; }
        if line.len < 9 { continue; }
        var name_ok = true;
        let label = "location:";
        for position in label.len {
            let byte = line[position];
            let lower = if byte >= 'A' && byte <= 'Z' { byte + 32 } else { byte };
            if lower != label[position] { name_ok = false; }
        }
        if !name_ok { continue; }
        for position in line.len - marker.len + 1 {
            if line[position..position + marker.len] != marker { continue; }
            var tag: u8[>..] = [];
            var cursor = position + marker.len;
            while cursor < line.len && line[cursor] != '/' && line[cursor] != '?' && line[cursor] != '#' { tag.push(line[cursor]); cursor++; }
            return tag;
        }
    }
    return [];
}

// ---- Programs and folders ----

// The `tar` to run. Windows ships a bsdtar in `System32` that reads ZIP archives, but a Git for Windows `tar` earlier
// on the path cannot, so that one is preferred when it exists; everywhere else the name `tar` is looked up on the
// path.
fn tar_program() -> u8[>..] {
    var root: u8[>..] = [];
    if env("SystemRoot", root) && root.len > 0 {
        let system = str(root, "/System32/tar.exe");
        if file_exists(system) { return system; }
    }
    return str("tar");
}

// Create `archive` (a `.tar.gz`, or a `.zip` by extension) holding the one file `name` of `directory`.
fn pack_archive(archive: const u8[:], directory: const u8[:], name: const u8[:]) -> i32 {
    let program = tar_program();
    if archive.len > 4 && archive[archive.len - 4..] == ".zip" {
        return loon_terminal::run_attached(program, ["--format=zip", "-cf", archive, "-C", directory, name]);
    }
    return loon_terminal::run_attached(program, ["-czf", archive, "-C", directory, name]);
}

// Unpack `archive` into the existing folder `destination`.
fn unpack_archive(archive: const u8[:], destination: const u8[:]) -> i32 {
    let program = tar_program();
    if archive.len > 4 && archive[archive.len - 4..] == ".zip" {
        return loon_terminal::run_attached(program, ["-xf", archive, "-C", destination]);
    }
    return loon_terminal::run_attached(program, ["-xzf", archive, "-C", destination]);
}

// Delete a folder and everything in it. Each entry is first removed as a file (which also removes a link without
// following it) and only entered when that fails, so links never lead the deletion outside the folder. Folders are
// found breadth first and deleted last to first, so every folder is empty when its turn comes.
fn remove_tree(path: const u8[:]) -> bool {
    if !is_dir(path) { return !file_exists(path) || delete_file(path); }
    var folders: u8[>..] = [];
    folders.append(path);
    folders.push('\n');
    var cursor = 0;
    while cursor < folders.len {
        var end = cursor;
        while folders[end] != '\n' { end++; }
        let folder = str(folders[cursor..end]);
        cursor = end + 1;
        var names: u8[>..] = [];
        if !list_dir(folder, names) { continue; }
        var start = 0;
        for index in names.len {
            if names[index] != '\n' { continue; }
            let entry = str(folder, "/", names[start..index]);
            start = index + 1;
            if delete_file(entry) { continue; }
            if is_dir(entry) { folders.append(entry); folders.push('\n'); }
        }
    }
    var ok = true;
    var finish = folders.len;
    while finish > 0 {
        var begin = finish - 1;
        while begin > 0 && folders[begin - 1] != '\n' { begin--; }
        if !delete_dir(folders[begin..finish - 1]) { ok = false; }
        finish = begin;
    }
    return ok;
}
