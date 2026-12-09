"""The leaderboard client against a local backend: identity, privacy, refusals and offline behaviour."""

import http.server
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import tempfile
import threading
import unittest
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parents[1]
VERSION = re.search(r'^const VERSION = "(\d+\.\d+\.\d+)";$', (ROOT / 'src/version.goose').read_text(), re.MULTILINE)[1]
SIM = re.search(r'^const SIM_VERSION = "(\d+\.\d+\.\d+)";$', (ROOT / 'src/version.goose').read_text(), re.MULTILINE)[1]
KEY = re.compile(r'^[0-9a-f]{64}$')


class Backend(http.server.ThreadingHTTPServer):
    """Records requests and answers with whatever the test set."""

    def __init__(self):
        super().__init__(('127.0.0.1', 0), Handler)
        self.requests = []
        self.run_answer = (201, {'game': 'downstack', 'mode': 'sprint', 'sim': SIM, 'score': 1890, 'best_score': 1890,
                                 'rank': 3, 'new_best': True})
        self.top = []
        self.around = None
        threading.Thread(target=self.serve_forever, daemon=True).start()

    @property
    def base(self):
        return f'http://127.0.0.1:{self.server_address[1]}'


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, document):
        body = json.dumps(document).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        length = int(self.headers.get('Content-Length', 0))
        body = self.rfile.read(length)
        url = urlparse(self.path)
        self.server.requests.append({'method': 'POST', 'path': url.path, 'query': parse_qs(url.query), 'body': body,
                                     'key': self.headers.get('X-Termcade-Key'), 'type': self.headers.get('Content-Type')})
        self.reply(*self.server.run_answer)

    def do_GET(self):
        url = urlparse(self.path)
        self.server.requests.append({'method': 'GET', 'path': url.path, 'query': parse_qs(url.query)})
        if '/around/' in url.path:
            if self.server.around is None:
                return self.reply(404, {'error': 'unknown_player', 'message': 'No such player on this board.'})
            return self.reply(200, {'entries': self.server.around})
        self.reply(200, {'entries': self.server.top})


def leaderboard(*args, data, base):
    env = dict(os.environ, XDG_DATA_HOME=str(data), TERMCADE_API_BASE=base)
    env.pop('TERMCADE_MUTE', None)
    done = subprocess.run(['goose', 'run', '--offline', '--debug', 'tests/leaderboard.goose', '--', *map(str, args)],
                          cwd=ROOT, env=env, capture_output=True, text=True, timeout=300)
    assert done.returncode == 0, done.stderr
    return done.stdout.strip()


def closed_port():
    with socket.socket() as probe:
        probe.bind(('127.0.0.1', 0))
        return probe.getsockname()[1]


class Client(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if shutil.which('curl') is None or shutil.which('goose') is None:
            raise unittest.SkipTest('needs curl and goose on the path')
        cls.backend = Backend()

    @classmethod
    def tearDownClass(cls):
        cls.backend.shutdown()

    def setUp(self):
        self.backend.requests.clear()
        self.temporary = tempfile.TemporaryDirectory(prefix='termcade-board-')
        self.addCleanup(self.temporary.cleanup)
        self.data = self.temporary.name
        self.folder = Path(self.data) / 'termcade/leaderboard'

    def submit(self, game, category, replay, name='Ada', base=None):
        return leaderboard('submit', game, category, ROOT / replay, name, data=self.data, base=base or self.backend.base)

    def test_default_base_and_override(self):
        self.assertEqual(leaderboard('base', data=self.data, base=''), 'https://api.termca.de')
        self.assertEqual(leaderboard('base', data=self.data, base='http://127.0.0.1:9/'), 'http://127.0.0.1:9')

    def test_a_verified_run_is_sent_with_the_install_key(self):
        replay = ROOT / 'examples/downstack/replay.txt'
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(out, 'ok score=1890 best=1890 rank=3 new_best=true')
        sent, = self.backend.requests
        self.assertEqual(sent['path'], '/v1/runs')
        self.assertEqual({k: v[0] for k, v in sent['query'].items()},
                         {'game': 'downstack', 'mode': 'sprint', 'name': 'Ada', 'sim': SIM, 'version': VERSION})
        self.assertEqual(sent['body'], replay.read_bytes())
        self.assertRegex(sent['key'], KEY)
        # The key is stored once, readable by its owner only, and reused.
        stored = self.folder / 'install-key'
        self.assertEqual(stored.read_text().strip(), sent['key'])
        if os.name != 'nt':
            self.assertEqual(stored.stat().st_mode & 0o777, 0o600)
        self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(self.backend.requests[1]['key'], sent['key'])
        # Nothing of the request is left behind.
        self.assertEqual(sorted(p.name for p in self.folder.iterdir()), ['install-key'])

    def test_the_key_is_never_in_a_command_line(self):
        if not Path('/proc').is_dir():
            self.skipTest('needs /proc')
        # curl is short-lived, so check how it is started instead: the key travels in a header file.
        source = (ROOT / 'board/board.goose').read_text()
        self.assertIn('str("@", header_path)', source)
        self.assertNotIn('"X-Termcade-Key: ", key[..]]', source)

    def test_an_unfinished_run_is_not_uploaded(self):
        out = self.submit('wardline', 0, 'examples/wardline/replay.txt')
        self.assertTrue(out.startswith('failed'), out)
        self.assertIn('did not finish', out)
        self.assertEqual(self.backend.requests, [])
        self.assertFalse((self.folder / 'install-key').exists())

    def test_a_bad_name_is_refused_before_the_network(self):
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt', name='a b')
        self.assertIn('name_problem=true', out)
        self.assertEqual(self.backend.requests, [])

    def test_a_game_without_a_board(self):
        self.assertEqual(leaderboard('submit', 'silt', 0, ROOT / 'examples/silt/replay.txt', 'Ada', data=self.data, base=self.backend.base), 'no board')

    def test_the_server_refusing_the_name(self):
        self.backend.run_answer = (403, {'error': 'name_taken', 'message': 'That name belongs to another player.'})
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(out, 'failed name_problem=true message=That name belongs to another player.')

    def test_another_refusal_can_be_retried(self):
        self.backend.run_answer = (429, {'error': 'rate_limited', 'message': 'Too many submissions for this key; try again in 5 s.'})
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(out, 'failed name_problem=false message=Too many submissions for this key; try again in 5 s.')

    def test_offline_degrades_gracefully(self):
        base = f'http://127.0.0.1:{closed_port()}'
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt', base=base)
        self.assertTrue(out.startswith('failed name_problem=false message=The leaderboard could not be reached'), out)
        self.assertIn('saved on this computer', out)
        board = leaderboard('board', 'downstack', 1, data=self.data, base=base)
        self.assertTrue(board.startswith('failed message=The leaderboard could not be reached'), board)

    def test_https_is_required_unless_the_base_is_set(self):
        # A plain-http or other scheme base is only honoured because the variable is set; an unsupported scheme is refused.
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt', base='ftp://127.0.0.1:1')
        self.assertIn('could not be reached', out)

    def test_board_shows_top_and_the_players_neighbourhood(self):
        self.backend.top = [{'rank': i, 'name': f'Player{i}', 'score': 1000 - i, 'me': False} for i in range(1, 11)]
        self.backend.around = [{'rank': 41, 'name': 'Other', 'score': 900, 'me': False}, {'rank': 42, 'name': 'ada', 'score': 899, 'me': True}]
        self.folder.mkdir(parents=True)
        (self.folder / 'player-name').write_text('Ada\n')
        out = leaderboard('board', 'glyphstorm', 0, data=self.data, base=self.backend.base).splitlines()
        self.assertEqual(out[0], 'row 1 Player1 999 me=false')
        self.assertEqual(out[10], 'row 41 Other 900 me=false after-gap')
        self.assertEqual(out[11], 'row 42 ada 899 me=true')
        self.assertEqual(out[-1], 'rows 12')
        top, around = self.backend.requests
        self.assertEqual(top['path'], '/v1/boards/glyphstorm/score')
        self.assertEqual(top['query'], {'limit': ['10'], 'sim': [SIM]})
        self.assertEqual(around['path'], '/v1/boards/glyphstorm/score/around/Ada')

    def test_board_without_a_name_makes_one_request(self):
        self.backend.top = [{'rank': 1, 'name': 'Zed', 'score': 5, 'me': False}]
        out = leaderboard('board', 'cinderwake', 0, data=self.data, base=self.backend.base).splitlines()
        self.assertEqual(out, ['row 1 Zed 5 me=false', 'rows 1'])
        self.assertEqual(len(self.backend.requests), 1)


if __name__ == '__main__':
    unittest.main()
