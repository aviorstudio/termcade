"""Built CLI journeys through the generated and checked-in Goose projects."""

import hashlib
import http.server
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tarfile
import tempfile
import threading
import tomllib
import unittest
import zipfile


ROOT = Path(__file__).resolve().parents[1]
# TERMCADE_BINARY points the journeys at another build, such as the one installed from a published release.
BINARY = Path(os.environ.get('TERMCADE_BINARY') or ROOT / '.artifacts/build' / ('termcade.exe' if os.name == 'nt' else 'termcade'))
VERSION = re.search(r'^const VERSION = "(\d+\.\d+\.\d+)";$',
                    (ROOT / 'src/version.goose').read_text(), re.MULTILINE)[1]


def termcade(*args, cwd=ROOT, env=None, input=None):
    return subprocess.run([str(BINARY), *map(str, args)], cwd=cwd, capture_output=True, env=env, input=input,
                          text=True, encoding='utf-8', timeout=180)


SYSTEM = platform.system()
ARCH = {'aarch64': 'arm64', 'amd64': 'x86_64'}.get(platform.machine().lower(), platform.machine().lower())
EXE = '.exe' if SYSTEM == 'Windows' else ''
EXTENSION = 'zip' if SYSTEM == 'Windows' else 'tar.gz'


class Workflows(unittest.TestCase):
    def test_help_and_version(self):
        help_text = termcade('--help')
        self.assertEqual(help_text.returncode, 0, help_text.stderr)
        self.assertIn('dev play', help_text.stdout)
        self.assertEqual(termcade('--version').stdout.strip(), f'termcade {VERSION}')
        self.assertEqual(termcade('publish').returncode, 2)

    def test_scaffold_edit_and_replay(self):
        with tempfile.TemporaryDirectory(prefix='termcade-cli-') as temporary:
            folder = Path(temporary)
            created = termcade('dev', 'new', 'studio/my-game', cwd=folder)
            self.assertEqual(created.returncode, 0, created.stderr)
            project = folder / 'my-game'
            first = termcade('dev', 'check', cwd=project)
            self.assertEqual(first.returncode, 0, first.stderr)
            self.assertEqual(first.stdout.strip(), 'Score 6\nComplete yes')

            game = project / 'game.goose'
            original = game.read_text(encoding='utf-8')
            changed = original.replace('const GOAL = 6;', 'const GOAL = 2;')
            self.assertNotEqual(changed, original)
            game.write_text(changed, encoding='utf-8')
            replay = project / 'replay.txt'
            replay.write_text('14L 4U 28R\n', encoding='utf-8')
            edited = termcade('dev', 'check', project)
            self.assertEqual(edited.returncode, 0, edited.stderr)
            self.assertEqual(edited.stdout.strip(), 'Score 2\nComplete yes')

            replay.write_text('14L invalid\n', encoding='utf-8')
            invalid = termcade('dev', 'check', project)
            self.assertNotEqual(invalid.returncode, 0)
            self.assertIn('Unrecognized replay input at byte 4', invalid.stderr)

    def test_scaffold_passes_the_whole_game_info(self):
        with tempfile.TemporaryDirectory(prefix='termcade-info-') as temporary:
            folder = Path(temporary)
            self.assertEqual(termcade('dev', 'new', 'info-game', cwd=folder).returncode, 0)
            project = folder / 'info-game'
            entry = (project / 'main.goose').read_text(encoding='utf-8')
            # The entry takes the game's own info and only sets the id, so no GameInfo field is dropped.
            self.assertIn('var info = starter::info();', entry)
            self.assertIn('info.id = "info-game";', entry)
            self.assertNotIn('termcade::GameInfo {', entry)
            self.assertIn('nicodes/loon@v0.4.0', entry)
            self.assertIn('nicodes/emden@v0.3.0', entry)
            game = (project / 'game.goose').read_text(encoding='utf-8')
            for field in ('layers:', 'layer_count:', 'pause_key:'):
                self.assertIn(field, game)
            checked = termcade('dev', 'check', project)
            self.assertEqual(checked.returncode, 0, checked.stderr)
            self.assertEqual(checked.stdout.strip(), 'Score 6\nComplete yes')

    def test_examples(self):
        examples = [('starter', 6, 'yes'), ('downstack', 1890, 'yes'), ('glyphstorm', 17993, 'yes'), ('hollowrun', 586, 'yes'), ('cinderwake', 9800, 'yes'), ('wardline', 2915, 'no'), ('gravwell', 0, 'yes'), ('silt', 3, 'yes')]
        for name, score, complete in examples:
            with self.subTest(name=name):
                checked = termcade('dev', 'check', ROOT / 'examples' / name)
                self.assertEqual(checked.returncode, 0, checked.stderr)
                self.assertEqual(checked.stdout.strip(), f'Score {score}\nComplete {complete}')


    def test_replays_recorded_before_aukio_give_the_same_results(self):
        # Played live with Termcade v0.5.0 (Goose 2026.4, the arcade's own wait loop) before the Library moved to Aukio,
        # and recorded with --record. The simulation never touches Aukio or a clock, so a replay gives what it gave then.
        recorded = {'starter': (1, 'no'), 'downstack': (418, 'no'), 'glyphstorm': (0, 'no'), 'hollowrun': (137, 'yes'),
                    'cinderwake': (376, 'no'), 'wardline': (800, 'no'), 'gravwell': (0, 'no'), 'silt': (3, 'no')}
        goose = shutil.which('goose')
        self.assertIsNotNone(goose, 'goose is not on the PATH: run through Mise')
        for name, (score, complete) in recorded.items():
            with self.subTest(name=name):
                done = subprocess.run([goose, 'run', '--offline', str(ROOT / 'examples' / name / 'main.goose'), '--',
                                       '--replay', str(ROOT / 'tests/recorded' / f'{name}.txt')],
                                      cwd=ROOT, capture_output=True, text=True, encoding='utf-8', timeout=300)
                self.assertEqual(done.returncode, 0, done.stderr)
                self.assertEqual(done.stdout.strip(), f'Score {score}\nComplete {complete}')


class GitHubFixture:
    """A local stand-in for github.com's release URLs: `/<owner>/<repo>/releases/download/<tag>/<file>` serves files
    from a folder, `/<owner>/<repo>/releases/latest/download/<file>` redirects to the repository's latest tag, and
    `/repos/<owner>/<repo>/releases/tags/<tag>` is the release API (JSON with `immutable`; 404 for an unknown tag)."""

    def __init__(self, root):
        self.root = Path(root)
        self.latest = {}
        self.immutable = {}
        self.api_requests = []
        fixture = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_GET(self):
                parts = self.path.split('/')
                if len(parts) == 7 and parts[1] == 'repos' and parts[4:6] == ['releases', 'tags']:
                    fixture.api_requests.append((self.path, self.headers.get('Authorization')))
                    flag = fixture.immutable.get((f'{parts[2]}/{parts[3]}', parts[6]))
                    if flag is None:
                        return self.send_error(404)
                    data = json.dumps({'id': 1, 'tag_name': parts[6], 'draft': False,
                                       'body': '"immutable": true', 'author': {'immutable': True}, 'immutable': flag}).encode()
                    self.send_response(200)
                    self.send_header('Content-Type', 'application/json')
                    self.send_header('Content-Length', str(len(data)))
                    self.end_headers()
                    self.wfile.write(data)
                    return
                if len(parts) == 7 and parts[3:6] == ['releases', 'latest', 'download']:
                    tag = fixture.latest.get(f'{parts[1]}/{parts[2]}')
                    if tag is None:
                        return self.send_error(404)
                    self.send_response(302)
                    self.send_header('Location', f'{fixture.url}/{parts[1]}/{parts[2]}/releases/download/{tag}/{parts[6]}')
                    self.end_headers()
                    return
                path = fixture.root / self.path.lstrip('/')
                if not path.is_file():
                    return self.send_error(404)
                data = path.read_bytes()
                self.send_response(200)
                self.send_header('Content-Length', str(len(data)))
                self.end_headers()
                self.wfile.write(data)

        self.server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.url = f'http://127.0.0.1:{self.server.server_address[1]}'
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()

    def release(self, repository, tag, files, latest=True, immutable=True):
        self.immutable[(repository, tag)] = immutable
        folder = self.root / repository / 'releases/download' / tag
        folder.mkdir(parents=True, exist_ok=True)
        for name, data in files.items():
            (folder / name).write_bytes(data)
        if latest:
            self.latest[repository] = tag


class Packaging(unittest.TestCase):
    """`dev build`, the release workflow scaffold and `install`, `games` and `uninstall` against a local release server."""

    @classmethod
    def setUpClass(cls):
        cls.work = Path(tempfile.mkdtemp(prefix='termcade-packaging-'))
        created = termcade('dev', 'new', 'catcher', cwd=cls.work)
        assert created.returncode == 0, created.stderr
        cls.project = cls.work / 'catcher'
        cls.build = termcade('dev', 'build', cwd=cls.project)
        cls.fixture = GitHubFixture(cls.work / 'github')

    @classmethod
    def tearDownClass(cls):
        cls.fixture.close()
        shutil.rmtree(cls.work, ignore_errors=True)

    def setUp(self):
        self.data = Path(tempfile.mkdtemp(prefix='termcade-data-', dir=self.work))
        self.env = dict(os.environ, XDG_DATA_HOME=str(self.data), TERMCADE_RELEASE_BASE=self.fixture.url, TERMCADE_API_BASE=self.fixture.url)

    def games(self):
        folder = self.data / 'termcade/games'
        return sorted(item.name for item in folder.iterdir() if not item.name.startswith('.')) if folder.is_dir() else []

    def install(self, *args, **options):
        return termcade('install', *args, env=options.pop('env', self.env), **options)

    def publish(self, repository, tag='v1.2.0', latest=True, tamper=False, name=None, immutable=True):
        asset = (self.project / 'dist' / f'catcher_{SYSTEM}_{ARCH}.{EXTENSION}').read_bytes()
        digest = hashlib.sha256(asset).hexdigest()
        if tamper:
            asset += b'tampered'
        name = name or f'catcher_{SYSTEM}_{ARCH}.{EXTENSION}'
        self.fixture.release(repository, tag, {name: asset, 'checksums.txt': f'{digest}  {name}\n'.encode()}, latest, immutable)

    def test_dev_build_packages_the_game(self):
        self.assertEqual(self.build.returncode, 0, self.build.stderr)
        dist = self.project / 'dist'
        archive = dist / f'catcher_{SYSTEM}_{ARCH}.{EXTENSION}'
        self.assertTrue((dist / f'catcher{EXE}').is_file())
        self.assertTrue(archive.is_file())
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        self.assertEqual((dist / 'checksums.txt').read_text(encoding='ascii'), f'{digest}  {archive.name}\n')
        self.assertIn(digest, self.build.stdout)
        if EXTENSION == 'zip':
            with zipfile.ZipFile(archive) as packed:
                self.assertEqual(packed.namelist(), [f'catcher{EXE}'])
        else:
            with tarfile.open(archive) as packed:
                self.assertEqual(packed.getnames(), ['catcher'])
                self.assertTrue(packed.getmember('catcher').mode & 0o100)
        # The game prints its info with --info (to a file, or standard output with "-").
        info = subprocess.run([str(dist / f'catcher{EXE}'), '--info', '-'], capture_output=True, text=True, encoding='utf-8', timeout=30)
        self.assertEqual(info.returncode, 0, info.stderr)
        lines = dict(line.split(': ', 1) for line in info.stdout.splitlines())
        self.assertEqual(lines['id'], 'catcher')
        self.assertEqual(lines['termcade'], VERSION)
        for key in ('name', 'controls', 'width', 'height', 'timing', 'timed'):
            self.assertIn(key, lines)
        report = self.work / 'info.txt'
        self.assertEqual(subprocess.run([str(dist / f'catcher{EXE}'), '--info', str(report)], timeout=30).returncode, 0)
        self.assertEqual(report.read_text(encoding='utf-8'), info.stdout)
        # Building again replaces the archive and keeps one checksum line for it.
        again = termcade('dev', 'build', cwd=self.project)
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertEqual(len((dist / 'checksums.txt').read_text(encoding='ascii').splitlines()), 1)
        self.assertEqual(sorted(item.name for item in dist.iterdir()), sorted(['checksums.txt', archive.name, f'catcher{EXE}']))

    def test_scaffold_has_a_release_workflow(self):
        workflow = (self.project / '.github/workflows/release.yml').read_text(encoding='utf-8')
        self.assertIn('tags: ["v*"]', workflow)
        self.assertIn(f'github:aviorstudio/termcade@{VERSION}', workflow)
        self.assertNotIn('__TERMCADE_VERSION__', workflow)
        self.assertIn('termcade dev build', workflow)
        for target in ('Linux-x86_64', 'Linux-arm64', 'Darwin-arm64', 'Darwin-x86_64', 'Windows-x86_64'):
            self.assertIn(f'target: {target}', workflow)
        # Immutable releases cannot gain files after publishing: draft, upload everything, then publish.
        self.assertIn('gh release create "$TAG"', workflow)
        self.assertIn('--draft', workflow)
        self.assertIn('gh release upload "$TAG"', workflow)
        self.assertIn('gh release edit "$TAG" --repo "$REPOSITORY" --draft=false', workflow)
        self.assertLess(workflow.index('gh release create'), workflow.index('gh release upload'))
        self.assertLess(workflow.index('gh release upload'), workflow.index('--draft=false'))
        self.assertIn('Immutable releases', workflow)
        self.assertEqual((self.project / '.gitignore').read_text(encoding='utf-8'), 'dist/\nplatform/\n')
        # Every action is pinned by commit.
        for use in re.findall(r'uses: (\S+)', workflow):
            self.assertRegex(use, r'@[0-9a-f]{40}$')

    def test_dev_build_reports_what_is_wrong(self):
        empty = self.work / 'empty'
        empty.mkdir(exist_ok=True)
        self.assertEqual(termcade('dev', 'build', empty).returncode, 1)
        missing_goose = termcade('dev', 'build', self.project, env=dict(os.environ, TERMCADE_GOOSE='goose-does-not-exist'))
        self.assertEqual(missing_goose.returncode, 127)
        self.assertIn('Could not start Goose', missing_goose.stderr)

    def test_install_latest_then_games_and_uninstall(self):
        self.publish('acme/catcher')
        declined = self.install('acme/catcher', input='n\n')
        self.assertEqual(declined.returncode, 1)
        self.assertIn('Cancelled', declined.stdout)
        self.assertEqual(self.games(), [])
        # The prompt shows what will be installed and why it matters.
        for text in ('github.com/acme/catcher', 'v1.2.0', f'catcher_{SYSTEM}_{ARCH}.{EXTENSION}', 'runs it on this computer', 'trust'):
            self.assertIn(text, declined.stdout)

        installed = self.install('acme/catcher', input='y\n')
        self.assertEqual(installed.returncode, 0, installed.stdout + installed.stderr)
        self.assertIn('Checksum verified', installed.stdout)
        folder = self.data / 'termcade/games/catcher'
        self.assertEqual(sorted(item.name for item in folder.iterdir()), sorted([f'catcher{EXE}', 'install.txt']))
        record = dict(line.split(': ', 1) for line in (folder / 'install.txt').read_text(encoding='utf-8').splitlines())
        self.assertEqual((record['id'], record['repo'], record['tag'], record['exe']), ('catcher', 'acme/catcher', 'v1.2.0', f'catcher{EXE}'))
        self.assertEqual(record['sha256'], hashlib.sha256((self.project / 'dist' / f'catcher_{SYSTEM}_{ARCH}.{EXTENSION}').read_bytes()).hexdigest())
        self.assertEqual(self.games(), ['catcher'])
        self.assertEqual([item.name for item in (self.data / 'termcade/games').iterdir()], ['catcher'])
        # The installed program is the game.
        info = subprocess.run([str(folder / f'catcher{EXE}'), '--info', '-'], capture_output=True, text=True, timeout=30)
        self.assertIn('id: catcher', info.stdout)

        listed = termcade('games', env=self.env)
        self.assertEqual(listed.returncode, 0, listed.stderr)
        row = [line.split() for line in listed.stdout.splitlines()][1]
        self.assertEqual((row[0], row[-1]), ('catcher', 'acme/catcher@v1.2.0'))

        # Installing again from the same repository replaces it (here a newer tag).
        self.publish('acme/catcher', tag='v1.3.0')
        updated = self.install('acme/catcher', '--yes')
        self.assertEqual(updated.returncode, 0, updated.stdout + updated.stderr)
        self.assertIn('replaces    acme/catcher@v1.2.0', updated.stdout)
        self.assertIn('acme/catcher@v1.3.0', termcade('games', env=self.env).stdout)
        pinned = self.install('acme/catcher@v1.2.0', '--yes')
        self.assertEqual(pinned.returncode, 0, pinned.stdout + pinned.stderr)
        self.assertIn('acme/catcher@v1.2.0', termcade('games', env=self.env).stdout)

        removed = termcade('uninstall', 'catcher', env=self.env)
        self.assertEqual(removed.returncode, 0, removed.stderr)
        self.assertEqual(self.games(), [])
        self.assertIn('No games installed', termcade('games', env=self.env).stdout)
        self.assertEqual(termcade('uninstall', 'catcher', env=self.env).returncode, 1)
        self.assertEqual(termcade('uninstall', '../catcher', env=self.env).returncode, 2)

    def test_install_refuses_a_bad_checksum(self):
        self.publish('evil/catcher', tamper=True)
        refused = self.install('evil/catcher', '--yes')
        self.assertEqual(refused.returncode, 1)
        self.assertIn('checksum mismatch', refused.stderr)
        self.assertEqual(self.games(), [])
        self.assertEqual([item.name for item in (self.data / 'termcade/games').iterdir()], [])

    def test_install_names_what_is_missing(self):
        # No archive for this system.
        other = 'catcher_Linux_x86_64.tar.gz' if SYSTEM != 'Linux' or ARCH != 'x86_64' else 'catcher_Darwin_arm64.tar.gz'
        self.publish('acme/elsewhere', name=other)
        missing = self.install('acme/elsewhere', '--yes')
        self.assertEqual(missing.returncode, 1)
        self.assertIn(f'no game archive for {SYSTEM} {ARCH}', missing.stderr)
        # No such release or tag.
        self.assertIn('no published release', self.install('acme/unknown', '--yes').stderr)
        self.assertIn('not found', self.install('acme/elsewhere@v9.9.9', '--yes').stderr)
        # Not a repository reference.
        for bad in ('catcher', 'https://github.com/acme/catcher', 'acme/catcher@'):
            self.assertEqual(self.install(bad, '--yes').returncode, 2, bad)
        self.assertEqual(self.install().returncode, 2)
        # No network.
        offline = self.install('acme/catcher', '--yes', env=dict(self.env, TERMCADE_RELEASE_BASE='http://127.0.0.1:9'))
        self.assertEqual(offline.returncode, 1)
        self.assertIn('network request failed', offline.stderr)
        self.assertEqual(self.games(), [])

    def test_install_refuses_taken_ids(self):
        # A bundled game's id.
        self.publish('acme/clone', name=f'downstack_{SYSTEM}_{ARCH}.{EXTENSION}')
        bundled = self.install('acme/clone', '--yes')
        self.assertEqual(bundled.returncode, 1)
        self.assertIn('belongs to a bundled game', bundled.stderr)
        # Another installed game's id.
        self.publish('acme/catcher')
        self.assertEqual(self.install('acme/catcher', '--yes').returncode, 0)
        self.publish('other/catcher')
        taken = self.install('other/catcher', '--yes')
        self.assertEqual(taken.returncode, 1)
        self.assertIn('already installed from acme/catcher@v1.2.0', taken.stderr)
        self.assertIn('acme/catcher', termcade('games', env=self.env).stdout)

    def record(self, game='catcher'):
        text = (self.data / 'termcade/games' / game / 'install.txt').read_text(encoding='utf-8')
        return dict(line.split(': ', 1) for line in text.splitlines())

    def test_install_accepts_an_immutable_release(self):
        self.publish('acme/catcher', immutable=True)
        done = self.install('acme/catcher', '--yes', env=dict(self.env, GITHUB_TOKEN='secret-token'))
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn('immutable', done.stdout)
        self.assertNotIn('mutable', self.record())
        self.assertEqual(self.fixture.api_requests[-1], ('/repos/acme/catcher/releases/tags/v1.2.0', 'Bearer secret-token'))
        self.assertNotIn('(mutable)', termcade('games', env=self.env).stdout)
        # GH_TOKEN is used when GITHUB_TOKEN is not set.
        env = {key: value for key, value in self.env.items() if key != 'GITHUB_TOKEN'}
        self.assertEqual(self.install('acme/catcher', '--yes', env=dict(env, GH_TOKEN='other')).returncode, 0)
        self.assertEqual(self.fixture.api_requests[-1][1], 'Bearer other')

    def test_install_refuses_a_mutable_release_unless_allowed(self):
        self.publish('acme/catcher', immutable=False)
        refused = self.install('acme/catcher', '--yes')
        self.assertEqual(refused.returncode, 1)
        self.assertIn('acme/catcher@v1.2.0 is not an immutable GitHub release', refused.stderr)
        self.assertIn('--mutable', refused.stderr)
        self.assertEqual(self.games(), [])
        self.assertEqual([item.name for item in (self.data / 'termcade/games').iterdir()], [])

        allowed = self.install('acme/catcher', '--yes', '--mutable')
        self.assertEqual(allowed.returncode, 0, allowed.stdout + allowed.stderr)
        self.assertIn('NOT immutable', allowed.stdout)
        self.assertEqual(self.record()['mutable'], 'yes')
        self.assertIn('acme/catcher@v1.2.0 (mutable)', termcade('games', env=self.env).stdout)

    def test_update_keeps_the_recorded_mutable_choice(self):
        self.publish('acme/catcher', immutable=False)
        self.assertEqual(self.install('acme/catcher', '--yes', '--mutable').returncode, 0)
        # A later install or update without the flag still works for this game, and keeps the record.
        self.publish('acme/catcher', tag='v1.3.0', immutable=False)
        updated = self.install('acme/catcher', '--yes')
        self.assertEqual(updated.returncode, 0, updated.stdout + updated.stderr)
        self.assertEqual(self.record()['tag'], 'v1.3.0')
        self.assertEqual(self.record()['mutable'], 'yes')
        # A game installed strictly stays strict: its next mutable release is refused.
        self.assertEqual(termcade('uninstall', 'catcher', env=self.env).returncode, 0)
        self.publish('acme/catcher', tag='v2.0.0', immutable=True)
        self.assertEqual(self.install('acme/catcher@v2.0.0', '--yes').returncode, 0)
        self.assertNotIn('mutable', self.record())
        self.publish('acme/catcher', tag='v2.1.0', immutable=False)
        again = self.install('acme/catcher', '--yes')
        self.assertEqual(again.returncode, 1)
        self.assertIn('is not an immutable GitHub release', again.stderr)
        self.assertEqual(self.record()['tag'], 'v2.0.0')

    def test_install_reports_release_lookup_failures(self):
        self.publish('acme/catcher')
        # The release API does not know the tag: release not found.
        self.fixture.immutable.pop(('acme/catcher', 'v1.2.0'))
        missing = self.install('acme/catcher', '--yes')
        self.assertEqual(missing.returncode, 1)
        self.assertIn('release not found', missing.stderr)
        # The API cannot be reached: the usual network message.
        offline = self.install('acme/catcher', '--yes', env=dict(self.env, TERMCADE_API_BASE='http://127.0.0.1:9'))
        self.assertEqual(offline.returncode, 1)
        self.assertIn('network request failed', offline.stderr)
        self.assertEqual(self.games(), [])

    @unittest.skipIf(os.name == 'nt', 'Windows always finds its own curl and tar')
    def test_install_explains_a_missing_curl_or_tar(self):
        self.publish('acme/catcher')
        empty = self.work / 'empty-path'
        empty.mkdir(exist_ok=True)
        without_curl = self.install('acme/catcher', '--yes', env=dict(self.env, PATH=str(empty)))
        self.assertEqual(without_curl.returncode, 1)
        self.assertIn('curl was not found', without_curl.stderr)
        only_curl = self.work / 'only-curl'
        only_curl.mkdir(exist_ok=True)
        curl = shutil.which('curl')
        if curl and not (only_curl / 'curl').exists():
            (only_curl / 'curl').symlink_to(curl)
        without_tar = self.install('acme/catcher', '--yes', env=dict(self.env, PATH=str(only_curl)))
        self.assertEqual(without_tar.returncode, 1)
        self.assertIn('tar was not found', without_tar.stderr)
        self.assertEqual(self.games(), [])


class ProjectBoundaries(unittest.TestCase):
    def test_readme_digest(self):
        policy = tomllib.loads((ROOT / '.github/readme-source.toml').read_text(encoding='utf-8'))
        self.assertEqual(hashlib.sha256((ROOT / 'README.md').read_bytes()).hexdigest(), policy['sha256'])

    def test_scaffold_rejects_paths_and_preserves_existing_project(self):
        with tempfile.TemporaryDirectory(prefix='termcade-boundary-') as temporary:
            folder = Path(temporary)
            project = folder / 'existing'
            project.mkdir()
            sentinel = project / 'game.goose'
            sentinel.write_text('keep', encoding='utf-8')
            for name in ('../escape', 'studio/../escape', 'x/y/z', 'bad name', 'con'):
                with self.subTest(name=name):
                    self.assertEqual(termcade('dev', 'new', name, cwd=folder).returncode, 2)
            self.assertNotEqual(termcade('dev', 'new', 'existing', cwd=folder).returncode, 0)
            self.assertEqual(sentinel.read_text(encoding='utf-8'), 'keep')
            self.assertEqual(list(folder.iterdir()), [project])

    def test_project_path_is_a_literal_argument(self):
        with tempfile.TemporaryDirectory(prefix='termcade-path-') as temporary:
            folder = Path(temporary)
            created = termcade('dev', 'new', 'literal', cwd=folder)
            self.assertEqual(created.returncode, 0, created.stderr)
            project = folder / 'café with spaces & an apostrophe\''
            (folder / 'literal').rename(project)
            checked = termcade('dev', 'check', project)
            self.assertEqual(checked.returncode, 0, checked.stderr)
            self.assertIn('Complete yes', checked.stdout)


if __name__ == '__main__':
    unittest.main(verbosity=2)
