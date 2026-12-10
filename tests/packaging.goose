import platform.loon;
import termcade from "..";
import loon from "nicodes/loon@v0.4.0";
import emden from "nicodes/emden@v0.3.0";
import termcade.src.packaging;
import os;
import std;

fn sha256_matches_the_standard_vectors() {
    assert(termcade_pack::sha256_hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    assert(termcade_pack::sha256_hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    assert(termcade_pack::sha256_hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
        == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
    // 55, 56 and 64 bytes straddle the padding boundaries: one block, then two.
    var run: u8[>..] = [];
    for _ in 55 { run.push('a'); }
    assert(termcade_pack::sha256_hex(run) == "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318");
    run.push('a');
    assert(termcade_pack::sha256_hex(run) == "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a");
    for _ in 8 { run.push('a'); }
    assert(termcade_pack::sha256_hex(run) == "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb");
    var million: u8[>..] = [];
    for _ in 1000000 { million.push('a'); }
    assert(termcade_pack::sha256_hex(million) == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0");
}

fn sha256_of_a_file() {
    let path = ".artifacts/test-packaging-file";
    assert(write_file_atomic(path, "abc"));
    var digest: u8[>..] = [];
    assert(termcade_pack::sha256_file(path, digest));
    assert(digest == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    delete_file(path);
    assert(!termcade_pack::sha256_file(path, digest));
}

fn executable_headers_map_to_platforms() {
    var elf: u8[>..] = [0x7f, 'E', 'L', 'F', 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0x3e, 0, 1, 0];
    var platform = termcade_pack::platform_of_executable(elf);
    assert(platform.system == "Linux" && platform.arch == "x86_64");
    elf[18] = 0xb7;
    platform = termcade_pack::platform_of_executable(elf);
    assert(platform.system == "Linux" && platform.arch == "arm64");
    elf[18] = 0x28;
    platform = termcade_pack::platform_of_executable(elf);
    assert(platform.system == "Linux" && platform.arch == "" && !termcade_pack::supported(platform));

    var macho: u8[>..] = [0xcf, 0xfa, 0xed, 0xfe, 7, 0, 0, 1, 3, 0, 0, 0];
    platform = termcade_pack::platform_of_executable(macho);
    assert(platform.system == "Darwin" && platform.arch == "x86_64");
    macho[4] = 0x0c;
    platform = termcade_pack::platform_of_executable(macho);
    assert(platform.system == "Darwin" && platform.arch == "arm64");

    var pe: u8[>..] = [];
    for _ in 200 { pe.push(0); }
    pe[0] = 'M';
    pe[1] = 'Z';
    pe[60] = 0x80;
    pe[0x80] = 'P';
    pe[0x81] = 'E';
    pe[0x84] = 0x64;
    pe[0x85] = 0x86;
    platform = termcade_pack::platform_of_executable(pe);
    assert(platform.system == "Windows" && platform.arch == "x86_64");
    pe[0x84] = 0x64;
    pe[0x85] = 0xaa;
    platform = termcade_pack::platform_of_executable(pe);
    assert(platform.system == "Windows" && platform.arch == "arm64");

    assert(!termcade_pack::supported(termcade_pack::platform_of_executable("#!/bin/sh\n")));
    assert(!termcade_pack::supported(termcade_pack::platform_of_executable("")));
}

fn asset_names_follow_the_release_scheme() {
    assert(termcade_pack::asset_name("catcher", termcade_pack::Platform { "Linux", "x86_64" }) == "catcher_Linux_x86_64.tar.gz");
    assert(termcade_pack::asset_name("catcher", termcade_pack::Platform { "Linux", "arm64" }) == "catcher_Linux_arm64.tar.gz");
    assert(termcade_pack::asset_name("catcher", termcade_pack::Platform { "Darwin", "arm64" }) == "catcher_Darwin_arm64.tar.gz");
    assert(termcade_pack::asset_name("catcher", termcade_pack::Platform { "Darwin", "x86_64" }) == "catcher_Darwin_x86_64.tar.gz");
    assert(termcade_pack::asset_name("catcher", termcade_pack::Platform { "Windows", "x86_64" }) == "catcher_Windows_x86_64.zip");
    assert(termcade_pack::executable_name("catcher", "Windows") == "catcher.exe");
    assert(termcade_pack::executable_name("catcher", "Linux") == "catcher");
    var platform = termcade_pack::Platform {};
    let name = "my-game_Windows_x86_64.zip";
    let length = termcade_pack::parse_asset(name, platform);
    assert(name[..length] == "my-game" && platform.system == "Windows" && platform.arch == "x86_64");
    let other = "a1_Darwin_arm64.tar.gz";
    assert(other[..termcade_pack::parse_asset(other, platform)] == "a1" && platform.system == "Darwin" && platform.arch == "arm64");
    // Not release assets: wrong extension for the system, unknown system or architecture, missing parts.
    for bad in ["x_Windows_x86_64.tar.gz", "x_Linux_x86_64.zip", "x_FreeBSD_x86_64.tar.gz", "x_Linux_riscv.tar.gz", "_Linux_arm64.tar.gz",
        "checksums.txt", "Linux_arm64.tar.gz"] {
        var ignored = termcade_pack::Platform {};
        assert(termcade_pack::parse_asset(bad, ignored) == 0);
    }
}

fn ids_are_safe_names() {
    assert(termcade_pack::valid_id("catcher") && termcade_pack::valid_id("a") && termcade_pack::valid_id("my-game-2"));
    for bad in ["", "-x", "x-", "Upper", "a_b", "a b", "a/b", "..", "con", "lpt1", "com9"] { assert(!termcade_pack::valid_id(bad)); }
    var long: u8[>..] = [];
    for _ in 49 { long.push('a'); }
    assert(!termcade_pack::valid_id(long));
    long.pop();
    assert(termcade_pack::valid_id(long));
}

fn checksum_files_are_read_and_updated() {
    let one = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    let two = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
    let three = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc";
    let text = str(one, "  g_Linux_x86_64.tar.gz\r\n", two, " *g_Windows_x86_64.zip\n", "garbage line\n", "abc  short.tar.gz\n");
    var digest: u8[>..] = [];
    assert(termcade_pack::checksum_for(text, "g_Linux_x86_64.tar.gz", digest) && digest == one);
    assert(termcade_pack::checksum_for(text, "g_Windows_x86_64.zip", digest) && digest == two);
    assert(!termcade_pack::checksum_for(text, "g_Darwin_arm64.tar.gz", digest));
    assert(!termcade_pack::checksum_for(text, "short.tar.gz", digest));
    assert(!termcade_pack::checksum_for(str(one, "  x\n", two, "  x\n"), "x", digest));

    let updated = termcade_pack::update_checksums(text, "g_Linux_x86_64.tar.gz", three);
    assert(updated == str(three, "  g_Linux_x86_64.tar.gz\n", two, "  g_Windows_x86_64.zip\n"));
    let added = termcade_pack::update_checksums(updated, "g_Darwin_arm64.tar.gz", one);
    assert(added == str(three, "  g_Linux_x86_64.tar.gz\n", two, "  g_Windows_x86_64.zip\n", one, "  g_Darwin_arm64.tar.gz\n"));
    assert(termcade_pack::update_checksums("", "a_Linux_arm64.tar.gz", one) == str(one, "  a_Linux_arm64.tar.gz\n"));

    let assets = termcade_pack::assets_for(added, termcade_pack::Platform { "Windows", "x86_64" });
    assert(termcade_pack::line_count(assets) == 1 && termcade_pack::first_line(assets) == "g_Windows_x86_64.zip");
    assert(termcade_pack::line_count(termcade_pack::assets_for(added, termcade_pack::Platform { "Linux", "arm64" })) == 0);
    let both = str(one, "  a_Linux_arm64.tar.gz\n", two, "  b_Linux_arm64.tar.gz\n");
    assert(termcade_pack::assets_for(both, termcade_pack::Platform { "Linux", "arm64" }) == "a_Linux_arm64.tar.gz\nb_Linux_arm64.tar.gz\n");
}

fn info_text_round_trips() {
    var facts = termcade_pack::Facts {};
    let text = str("termcade: 0.4.0\r\nid: catcher\nname: Catcher: the game\ncontrols: Arrows move\nwidth: 64\nheight: 36\ntiming: fixed\ntimed: 5\n",
        "unknown: ignored\nnot a pair\n");
    assert(termcade_pack::parse_facts(text, facts));
    assert(facts.id == "catcher" && facts.name == "Catcher: the game" && facts.controls == "Arrows move");
    assert(facts.width == 64 && facts.height == 36 && facts.timing == "fixed" && facts.timed == 5 && facts.toolkit == "0.4.0");
    facts.repo.append("owner/repo");
    facts.tag.append("v1.2.0");
    facts.asset.append("catcher_Linux_x86_64.tar.gz");
    facts.exe.append("catcher");
    facts.sha256.append("abc");
    var again = termcade_pack::Facts {};
    assert(termcade_pack::parse_facts(termcade_pack::install_record(facts), again));
    assert(again.id == "catcher" && again.name == "Catcher: the game" && again.repo == "owner/repo" && again.tag == "v1.2.0");
    assert(again.asset == "catcher_Linux_x86_64.tar.gz" && again.exe == "catcher" && again.sha256 == "abc" && again.timed == 5);
    assert(again.width == 64 && again.height == 36 && again.mutable == 0);
    assert(termcade_pack::install_record(facts).len > 0 && !contains_mutable(termcade_pack::install_record(facts)));
    facts.mutable = 1;
    var recorded = termcade_pack::Facts {};
    assert(termcade_pack::parse_facts(termcade_pack::install_record(facts), recorded));
    assert(recorded.mutable == 1 && recorded.repo == "owner/repo");
    var forced = termcade_pack::Facts {};
    assert(termcade_pack::parse_facts("mutable: no\n", forced) && forced.mutable == 0);
    assert(termcade_pack::parse_facts("mutable: yes\n", forced) && forced.mutable == 1);
    var bad = termcade_pack::Facts {};
    assert(!termcade_pack::parse_facts("width: wide\n", bad));
    assert(!termcade_pack::parse_facts("timed: -1\n", bad));
    assert(termcade::single_line("a\x1b[31mb\n") == "a [31mb ");
}

fn contains_mutable(text: const u8[:]) -> bool {
    let word = "mutable";
    for index in text.len - word.len + 1 { if text[index..index + word.len] == word { return true; } }
    return false;
}

fn release_api_answers_are_read() {
    assert(termcade_pack::http_status("HTTP/2 200 \r\ncontent-type: application/json\r\n\r\n") == 200);
    assert(termcade_pack::http_status("HTTP/1.1 404 Not Found\r\n\r\n") == 404);
    assert(termcade_pack::http_status("HTTP/1.1 301 Moved\r\nlocation: x\r\n\r\nHTTP/2 200\r\n\r\n") == 200);
    assert(termcade_pack::http_status("") == 0);
    assert(termcade_pack::http_status("garbage\n") == 0);
    assert(termcade_pack::release_is_immutable("{\"id\": 1, \"immutable\": true, \"draft\": false}"));
    assert(termcade_pack::release_is_immutable("{\"immutable\":true}"));
    assert(termcade_pack::release_is_immutable("{\"tag_name\":\"v1\",\n  \"immutable\" :\n true\n}"));
    assert(!termcade_pack::release_is_immutable("{\"id\": 1, \"immutable\": false}"));
    assert(!termcade_pack::release_is_immutable("{\"id\": 1}"));
    assert(!termcade_pack::release_is_immutable("{\"immutable\": \"true\"}"));
    assert(!termcade_pack::release_is_immutable("{\"immutable\": trueish}"));
    assert(!termcade_pack::release_is_immutable(""));
    assert(!termcade_pack::release_is_immutable("{\"immutable\": tru"));
    // Only the release's own key counts: not nested objects, not text inside a string.
    assert(!termcade_pack::release_is_immutable("{\"author\": {\"immutable\": true}, \"assets\": [{\"immutable\": true}]}"));
    assert(!termcade_pack::release_is_immutable("{\"body\": \"\\\"immutable\\\": true\", \"immutable\": false}"));
    assert(!termcade_pack::release_is_immutable("{\"body\": \"unterminated"));
}

fn repository_references_parse() {
    let plain, ok = termcade_pack::parse_repo("owner/repo");
    assert(ok && plain.owner == "owner" && plain.repo == "repo" && plain.tag == "");
    let tagged, tagged_ok = termcade_pack::parse_repo("My-Org/my.game_1@v1.2.3-rc.1+build");
    assert(tagged_ok && tagged.owner == "My-Org" && tagged.repo == "my.game_1" && tagged.tag == "v1.2.3-rc.1+build");
    for bad in ["", "owner", "owner/", "/repo", "owner/repo@", "owner/repo/extra", "owner/re po", "o_w/repo", "-o/repo", "owner/.hidden",
        "owner/repo@-x", "owner/repo@a/b", "owner/..", "https://github.com/o/r", "owner/repo@v1?x=1"] {
        let _, accepted = termcade_pack::parse_repo(bad);
        assert(!accepted);
    }
}

fn release_redirects_name_the_tag() {
    let headers = "HTTP/2 302\r\ncontent-type: text/html\r\nLocation: https://github.com/o/r/releases/download/v1.2.0/checksums.txt\r\n\r\n";
    assert(termcade_pack::redirect_tag(headers) == "v1.2.0");
    assert(termcade_pack::redirect_tag("HTTP/1.0 302\nlocation: /o/r/releases/download/v2%2B1/checksums.txt?x=1\n") == "v2%2B1");
    assert(termcade_pack::redirect_tag("HTTP/2 404\n") == "");
    assert(termcade_pack::redirect_tag("location: https://example.com/elsewhere\n") == "");
    assert(termcade_pack::redirect_tag("") == "");
}

fn trees_are_removed_without_leaving_the_folder() {
    let root = ".artifacts/test-packaging-tree";
    termcade_pack::remove_tree(root);
    assert(make_dir(root) && make_dir(str(root, "/a")) && make_dir(str(root, "/a/b")) && make_dir(str(root, "/c")));
    assert(write_file_atomic(str(root, "/top.txt"), "x") && write_file_atomic(str(root, "/a/b/deep.txt"), "y"));
    assert(termcade_pack::remove_tree(root));
    assert(!is_dir(root) && !file_exists(root));
    assert(termcade_pack::remove_tree(root));
    assert(write_file_atomic(root, "a file"));
    assert(termcade_pack::remove_tree(root) && !file_exists(root));
}

fn main() {
    sha256_matches_the_standard_vectors();
    sha256_of_a_file();
    executable_headers_map_to_platforms();
    asset_names_follow_the_release_scheme();
    ids_are_safe_names();
    checksum_files_are_read_and_updated();
    info_text_round_trips();
    repository_references_parse();
    release_redirects_name_the_tag();
    release_api_answers_are_read();
    trees_are_removed_without_leaving_the_folder();
    write_stdout("packaging ok\n");
}
