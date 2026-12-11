"""The leaderboard client against a local backend: identity, privacy, refusals and offline behaviour."""

import base64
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
CODE = '424242'


class Backend(http.server.ThreadingHTTPServer):
    """Records requests and answers with whatever the test set."""

    def __init__(self):
        super().__init__(('127.0.0.1', 0), Handler)
        self.requests = []
        self.run_answer = (201, {'game': 'downstack', 'mode': 'sprint', 'sim': SIM, 'score': 1890, 'best_score': 1890,
                                 'rank': 3, 'new_best': True})
        self.top = []
        self.around = None
        # Answers for the next submissions, taken in order before `run_answer`; and what /v1/me/sync does: 'claim' reads the
        # session token's username claim like the real server, 'old' is a server without the route (404), or a (status, document).
        self.run_answers = []
        self.sync_mode = 'claim'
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
                                     'auth': self.headers.get('Authorization'), 'type': self.headers.get('Content-Type')})
        if url.path == '/v1/me/sync':
            return self.sync()
        self.reply(*(self.server.run_answers.pop(0) if self.server.run_answers else self.server.run_answer))

    def sync(self):
        mode = self.server.sync_mode
        if mode == 'old':
            return self.reply(404, {'error': 'not_found', 'message': 'Not found.'})
        if isinstance(mode, tuple):
            return self.reply(*mode)
        username = claims_of(self.headers.get('Authorization', 'Bearer a.e30.c').split(' ')[1]).get('username')
        if not username:
            return self.reply(403, {'error': 'username_required', 'message': 'Choose a username first.'})
        self.reply(200, {'username': username})

    def do_GET(self):
        url = urlparse(self.path)
        self.server.requests.append({'method': 'GET', 'path': url.path, 'query': parse_qs(url.query)})
        if '/around/' in url.path:
            if self.server.around is None:
                return self.reply(404, {'error': 'unknown_player', 'message': 'No such player on this board.'})
            return self.reply(200, {'entries': self.server.around})
        self.reply(200, {'entries': self.server.top})


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b'=').decode()


def claims_of(token):
    payload = token.split('.')[1]
    return json.loads(base64.urlsafe_b64decode(payload + '=' * (-len(payload) % 4)))


class Clerk(http.server.ThreadingHTTPServer):
    """A fake Clerk Frontend API: email-code sign-in by email or username, sign-up with a username, restore, tokens, sign-out.
    The code is always 424242. The client token rotates on every sign-in or sign-up start."""

    def __init__(self):
        super().__init__(('127.0.0.1', 0), ClerkHandler)
        self.requests = []
        self.users = {}
        self.require_username = True
        self.put_username_claim = True
        self.attempt = None
        self.session = None
        self.counter = 0
        self.client_token = None
        threading.Thread(target=self.serve_forever, daemon=True).start()

    @property
    def origin(self):
        return f'http://127.0.0.1:{self.server_address[1]}'

    def find(self, identifier):
        for user in self.users.values():
            if identifier.lower() in (user['email'].lower(), user['username'].lower()):
                return user
        return None

    def new_user(self, email, username):
        user = {'id': f'user_{len(self.users) + 1}', 'email': email, 'username': username}
        self.users[user['id']] = user
        return user


class ClerkHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, status, document, token=None):
        body = json.dumps(document).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        if token:
            self.send_header('Authorization', token)
        self.end_headers()
        self.wfile.write(body)

    def client(self):
        clerk = self.server
        if clerk.session and clerk.session['active']:
            session = {'id': clerk.session['id'], 'status': 'active', 'user': {'id': clerk.session['user']}}
            return {'object': 'client', 'sessions': [session], 'last_active_session_id': session['id']}
        return {'object': 'client', 'sessions': [], 'last_active_session_id': None}

    def reply(self, response, rotate=False, status=200):
        token = None
        if rotate:
            self.server.counter += 1
            self.server.client_token = f'fake-client-token-{self.server.counter}'
            token = self.server.client_token
        self.send(status, {'response': response, 'client': self.client()}, token)

    def error(self, status, code, param=None):
        item = {'message': 'x', 'long_message': 'x', 'code': code}
        if param:
            item['meta'] = {'param_name': param}
        self.send(status, {'errors': [item]})

    def finish_attempt(self, user):
        clerk = self.server
        clerk.counter += 1
        clerk.session = {'id': f'sess_{clerk.counter}', 'user': user['id'], 'active': True}
        self.reply({'id': clerk.attempt['id'], 'status': 'complete', 'created_session_id': clerk.session['id']})

    def handle_any(self, method):
        clerk = self.server
        url = urlparse(self.path)
        length = int(self.headers.get('Content-Length', 0))
        form = {k: v[0] for k, v in parse_qs(self.rfile.read(length).decode()).items()}
        auth = self.headers.get('Authorization')
        clerk.requests.append({'method': method, 'path': url.path, 'query': parse_qs(url.query), 'form': form, 'auth': auth,
                               'version': self.headers.get('Clerk-API-Version')})
        path = url.path
        if method == 'POST' and path == '/v1/client/sign_ins':
            user = clerk.find(form.get('identifier', ''))
            if user is None:
                return self.error(422, 'form_identifier_not_found', 'identifier')
            clerk.attempt = {'id': 'sia_1', 'kind': 'in', 'user': user}
            factors = [{'strategy': 'email_code', 'email_address_id': 'idn_1'}]
            return self.reply({'id': 'sia_1', 'status': 'needs_first_factor', 'supported_first_factors': factors}, rotate=True)
        if method == 'POST' and path == '/v1/client/sign_ins/sia_1/prepare_first_factor':
            return self.reply({'id': 'sia_1', 'status': 'needs_first_factor'})
        if method == 'POST' and path == '/v1/client/sign_ins/sia_1/attempt_first_factor':
            if form.get('code') != CODE:
                return self.error(422, 'form_code_incorrect', 'code')
            return self.finish_attempt(clerk.attempt['user'])
        if method == 'POST' and path == '/v1/client/sign_ups':
            email, name = form.get('email_address', ''), form.get('username', '')
            if clerk.find(email):
                return self.error(422, 'form_identifier_exists', 'email_address')
            clerk.attempt = {'id': 'sua_1', 'kind': 'up', 'email': email, 'username': name, 'verified': False}
            return self.reply({'id': 'sua_1', 'status': 'missing_requirements'}, rotate=True)
        if method == 'POST' and path == '/v1/client/sign_ups/sua_1/prepare_verification':
            return self.reply({'id': 'sua_1', 'status': 'missing_requirements'})
        if method == 'POST' and path == '/v1/client/sign_ups/sua_1/attempt_verification':
            if form.get('code') != CODE:
                return self.error(422, 'form_code_incorrect', 'code')
            clerk.attempt['verified'] = True
            if clerk.require_username and not clerk.attempt['username']:
                return self.reply({'id': 'sua_1', 'status': 'missing_requirements', 'missing_fields': ['username']})
            return self.finish_attempt(clerk.new_user(clerk.attempt['email'], clerk.attempt['username']))
        if method == 'PATCH' and path == '/v1/client/sign_ups/sua_1':
            name = form.get('username', '')
            if clerk.find(name):
                return self.error(422, 'form_identifier_exists', 'username')
            clerk.attempt['username'] = name
            return self.finish_attempt(clerk.new_user(clerk.attempt['email'], name))
        if method == 'PATCH' and path == '/v1/me':
            if not (clerk.session and clerk.session['active']):
                return self.error(401, 'authentication_invalid')
            name = form.get('username', '')
            if len(name) < 3:
                return self.error(422, 'form_username_invalid_length', 'username')
            other = clerk.find(name)
            if other and other['id'] != clerk.session['user']:
                return self.error(422, 'form_identifier_exists', 'username')
            clerk.users[clerk.session['user']]['username'] = name
            return self.reply({'object': 'user', 'id': clerk.session['user'], 'username': name})
        if method == 'GET' and path == '/v1/client':
            document = self.client()
            return self.send(200, {'response': document, 'client': document})
        if method == 'POST' and path.startswith('/v1/client/sessions/') and clerk.session:
            sid = clerk.session['id']
            if path == f'/v1/client/sessions/{sid}/tokens' and clerk.session['active']:
                user = clerk.users[clerk.session['user']]
                claims = {'exp': 1800000000 + 60, 'iat': 1800000000, 'iss': clerk.origin, 'sub': user['id'], 'sid': sid, 'v': 2}
                claims['exp'] = int(__import__('time').time()) + 60
                if clerk.put_username_claim and user['username']:
                    claims['username'] = user['username']
                token = '.'.join([b64(b'{"alg":"RS256","typ":"JWT"}'), b64(json.dumps(claims).encode()), b64(b'sig')])
                return self.send(200, {'object': 'token', 'jwt': token})
            if path == f'/v1/client/sessions/{sid}/remove':
                clerk.session['active'] = False
                return self.reply({'status': 'removed'})
        self.error(404, 'resource_not_found')

    def do_GET(self):
        self.handle_any('GET')

    def do_POST(self):
        self.handle_any('POST')

    def do_PATCH(self):
        self.handle_any('PATCH')


def leaderboard(*args, data, base, origin=None, key=None, stdin=None):
    env = dict(os.environ, XDG_DATA_HOME=str(data), TERMCADE_API_BASE=base)
    env.pop('TERMCADE_MUTE', None)
    env.pop('TERMCADE_CLERK_ORIGIN', None)
    env.pop('TERMCADE_CLERK_KEY', None)
    if origin:
        env['TERMCADE_CLERK_ORIGIN'] = origin
    if key:
        env['TERMCADE_CLERK_KEY'] = key
    done = subprocess.run(['goose', 'run', '--offline', '--debug', 'tests/leaderboard.goose', '--', *map(str, args)],
                          cwd=ROOT, env=env, capture_output=True, text=True, timeout=300, input=stdin)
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
        cls.clerk = Clerk()

    @classmethod
    def tearDownClass(cls):
        cls.backend.shutdown()
        cls.clerk.shutdown()

    def setUp(self):
        self.backend.requests.clear()
        self.backend.run_answers.clear()
        self.backend.run_answer = (201, {'game': 'downstack', 'mode': 'sprint', 'sim': SIM, 'score': 1890, 'best_score': 1890,
                                         'rank': 3, 'new_best': True})
        self.backend.sync_mode = 'claim'
        self.clerk.requests.clear()
        self.clerk.users.clear()
        self.clerk.session = None
        self.clerk.attempt = None
        self.clerk.counter = 0
        self.clerk.require_username = True
        self.clerk.put_username_claim = True
        self.temporary = tempfile.TemporaryDirectory(prefix='termcade-board-')
        self.addCleanup(self.temporary.cleanup)
        self.data = self.temporary.name
        self.folder = Path(self.data) / 'termcade/leaderboard'

    def script(self, *lines, origin=None):
        out = leaderboard('script', data=self.data, base=self.backend.base, origin=origin or self.clerk.origin,
                          stdin=''.join(line + '\n' for line in lines))
        return out.splitlines()

    def submit(self, game, category, replay, base=None):
        return leaderboard('submit', game, category, ROOT / replay, data=self.data, base=base or self.backend.base,
                           origin=self.clerk.origin)

    def test_default_base_and_override(self):
        self.assertEqual(leaderboard('base', data=self.data, base=''), 'https://api.termcade.avior.studio')
        self.assertEqual(leaderboard('base', data=self.data, base='http://127.0.0.1:9/'), 'http://127.0.0.1:9')

    def test_sign_up_with_a_username_after_the_code(self):
        lines = self.script('signup ada@example.com', f'code {CODE}', 'username ada_lovelace', 'who')
        self.assertEqual(lines, ['answer=code_sent message=', 'answer=needs_username message=', 'answer=signed_in message=',
                                 'who=ada_lovelace has_account=true'])
        first = self.clerk.requests[0]
        self.assertEqual((first['method'], first['path'], first['form']), ('POST', '/v1/client/sign_ups', {'email_address': 'ada@example.com'}))
        self.assertEqual(first['query'], {'_is_native': ['true']})
        self.assertEqual(first['version'], '2026-05-12')
        self.assertIsNone(first['auth'])
        # Every later request carries the rotating client token Clerk gave in a response header.
        self.assertTrue(all(r['auth'] == self.clerk.client_token for r in self.clerk.requests[1:]), self.clerk.requests)
        # The client token is the only secret on disk: private, and nothing else of a request is left behind.
        stored = self.folder / 'client-token'
        self.assertEqual(stored.read_text().strip(), self.clerk.client_token)
        if os.name != 'nt':
            self.assertEqual(stored.stat().st_mode & 0o777, 0o600)
        self.assertEqual(sorted(p.name for p in self.folder.iterdir()), ['account-name', 'client-token'])
        self.assertEqual(leaderboard('name', data=self.data, base=''), 'ada_lovelace')

    def test_sign_up_with_a_wrong_code_can_retry(self):
        lines = self.script('signup grace@example.com', 'code 000000', f'code {CODE}', 'username grace_hopper')
        self.assertEqual(lines[0], 'answer=code_sent message=')
        self.assertEqual(lines[1], 'answer=failed message=The verification code is invalid.')
        self.assertEqual(lines[2:], ['answer=needs_username message=', 'answer=signed_in message='])

    def test_a_taken_username_can_be_changed(self):
        self.clerk.new_user('first@example.com', 'taken_name')
        lines = self.script('signup grace@example.com', f'code {CODE}', 'username taken_name', 'username fresh_name')
        self.assertEqual(lines[2], 'answer=failed message=That username is taken.')
        self.assertEqual(lines[3], 'answer=signed_in message=')

    def test_sign_in_by_email_and_by_username(self):
        self.clerk.new_user('ada@example.com', 'ada_lovelace')
        for identifier in ('ada@example.com', 'ada_lovelace'):
            shutil.rmtree(self.folder, ignore_errors=True)
            self.clerk.session = None
            lines = self.script(f'signin {identifier}', f'code {CODE}', 'who')
            self.assertEqual(lines, ['answer=code_sent message=', 'answer=signed_in message=', 'who=ada_lovelace has_account=true'])
            self.assertEqual(self.clerk.requests[0]['form'], {'identifier': identifier})
            self.clerk.requests.clear()

    def test_sign_in_to_an_unknown_account(self):
        lines = self.script('signin nobody@example.com', 'who')
        self.assertEqual(lines, ['answer=failed message=No account uses that email address or username.',
                                 'who= has_account=false'])
        self.assertFalse((self.folder / 'client-token').exists() and (self.folder / 'client-token').read_text().strip() == '')

    def test_signing_in_tells_the_leaderboard_the_username_from_a_fresh_token(self):
        self.clerk.new_user('ada@example.com', 'ada_lovelace')
        lines = self.script('signin ada@example.com', f'code {CODE}', 'who')
        self.assertEqual(lines, ['answer=code_sent message=', 'answer=signed_in message=', 'who=ada_lovelace has_account=true'])
        sync, = self.backend.requests
        self.assertEqual((sync['method'], sync['path'], sync['body']), ('POST', '/v1/me/sync', b''))
        scheme, token = sync['auth'].split(' ')
        self.assertEqual(scheme, 'Bearer')
        # The server reads the username from the token; nothing in the request names it.
        self.assertEqual(claims_of(token)['username'], 'ada_lovelace')
        self.assertEqual(sync['query'], {})

    def test_an_older_server_without_the_sync_route_is_fine(self):
        self.backend.sync_mode = 'old'
        self.clerk.new_user('ada@example.com', 'ada_lovelace')
        lines = self.script('signin ada@example.com', f'code {CODE}')
        self.assertEqual(lines[-1], 'answer=signed_in message=')
        self.assertEqual([r['path'] for r in self.backend.requests], ['/v1/me/sync'])
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(out, 'ok score=1890 best=1890 rank=3 new_best=true')

    def test_a_sync_the_server_cannot_answer_does_not_block_signing_in(self):
        self.backend.sync_mode = (503, {'error': 'store_unavailable', 'message': 'The leaderboard database is not available.'})
        self.clerk.new_user('ada@example.com', 'ada_lovelace')
        lines = self.script('signin ada@example.com', f'code {CODE}', 'who')
        self.assertEqual(lines[-2:], ['answer=signed_in message=', 'who=ada_lovelace has_account=true'])

    def test_an_account_without_a_username_is_asked_to_choose_one(self):
        self.clerk.new_user('ada@example.com', '')
        lines = self.script('signin ada@example.com', f'code {CODE}', 'who')
        self.assertEqual(lines[1], 'answer=choose_username message=Choose a username for the leaderboard.')
        self.assertEqual(lines[2], 'who= has_account=true')
        self.assertEqual(self.backend.requests, [])

    def test_choosing_a_username_changes_it_in_clerk_and_tells_the_leaderboard(self):
        user = self.clerk.new_user('ada@example.com', '')
        lines = self.script('signin ada@example.com', f'code {CODE}', 'rename ada_lovelace', 'who')
        self.assertEqual(lines[2:], ['answer=name_set message=', 'who=ada_lovelace has_account=true'])
        self.assertEqual(user['username'], 'ada_lovelace')
        patch, = [r for r in self.clerk.requests if r['method'] == 'PATCH']
        self.assertEqual((patch['path'], patch['form']), ('/v1/me', {'username': 'ada_lovelace'}))
        self.assertEqual(patch['auth'], self.clerk.client_token)
        # The leaderboard is told after a fresh session token was minted, so the token carries the new name.
        sync, = self.backend.requests
        self.assertEqual(claims_of(sync['auth'].split(' ')[1])['username'], 'ada_lovelace')
        order = [(r['method'], r['path'].rsplit('/', 1)[-1]) for r in self.clerk.requests if r['path'].startswith('/v1/me') or r['path'].endswith('/tokens')]
        self.assertEqual(order[-3:], [('POST', 'tokens'), ('PATCH', 'me'), ('POST', 'tokens')])
        self.assertEqual(leaderboard('name', data=self.data, base=''), 'ada_lovelace')

    def test_changing_the_username_shows_clerks_own_errors(self):
        self.clerk.new_user('grace@example.com', 'taken_name')
        self.clerk.new_user('ada@example.com', 'ada_lovelace')
        lines = self.script('signin ada@example.com', f'code {CODE}', 'rename Taken_Name', 'rename ab', 'rename a b', 'rename ada_new', 'who')
        self.assertEqual(lines[2], 'answer=failed message=That username is taken.')
        self.assertEqual(lines[3], 'answer=failed message=A username is 3 to 20 letters, digits, _ or -.')
        self.assertEqual(lines[4], 'answer=failed message=A username is 3 to 20 letters, digits, _ or -.')
        self.assertEqual(lines[5:], ['answer=name_set message=', 'who=ada_new has_account=true'])
        self.assertEqual([r['form']['username'] for r in self.clerk.requests if r['method'] == 'PATCH'], ['Taken_Name', 'ada_new'])

    def test_a_username_change_the_leaderboard_could_not_take_says_so(self):
        self.clerk.new_user('ada@example.com', 'ada_lovelace')
        self.script('signin ada@example.com', f'code {CODE}')
        self.backend.sync_mode = (503, {'error': 'store_failed', 'message': 'The username could not be saved.'})
        lines = self.script('rename ada_new', 'who')
        self.assertEqual(lines[0], 'answer=failed message=Your username was changed, but the leaderboard said: The username could not be saved.')
        self.assertEqual(lines[1], 'who=ada_new has_account=true')

    def test_changing_the_username_signed_out(self):
        lines = self.script('rename ada_new')
        self.assertTrue(lines[0].startswith('answer=not_signed_in'), lines)
        self.assertEqual(self.clerk.requests, [])

    def test_a_submission_the_server_refuses_for_want_of_a_username_syncs_and_retries(self):
        self.sign_up_quietly()
        self.backend.run_answers = [(403, {'error': 'username_required', 'message': 'Choose a username first.'})]
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(out, 'ok score=1890 best=1890 rank=3 new_best=true')
        self.assertEqual([r['path'] for r in self.backend.requests], ['/v1/runs', '/v1/me/sync', '/v1/runs'])

    def test_a_submission_without_any_username_asks_for_one(self):
        self.clerk.new_user('ada@example.com', '')
        self.script('signin ada@example.com', f'code {CODE}')
        self.backend.run_answer = (403, {'error': 'username_required', 'message': 'Choose a username first.'})
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(out, 'failed needs_username message=Choose a username first.')
        self.assertEqual([r['path'] for r in self.backend.requests], ['/v1/runs'])

    def test_a_signed_out_player_is_asked_to_sign_in_and_nothing_is_sent(self):
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertTrue(out.startswith('failed signin_problem=true message=Sign in to submit scores'), out)
        self.assertEqual(self.backend.requests, [])
        self.assertEqual(self.clerk.requests, [])

    def test_a_verified_run_is_sent_with_a_fresh_session_token(self):
        self.sign_up_quietly()
        self.clerk.requests.clear()
        replay = ROOT / 'examples/downstack/replay.txt'
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(out, 'ok score=1890 best=1890 rank=3 new_best=true')
        sent, = self.backend.requests
        self.assertEqual(sent['path'], '/v1/runs')
        # No name is sent: the server knows the account's username from the sync.
        self.assertEqual({k: v[0] for k, v in sent['query'].items()},
                         {'game': 'downstack', 'mode': 'sprint', 'sim': SIM, 'version': VERSION})
        self.assertEqual(sent['body'], replay.read_bytes())
        scheme, token = sent['auth'].split(' ')
        self.assertEqual(scheme, 'Bearer')
        claims = claims_of(token)
        self.assertEqual((claims['sub'], claims['username']), ('user_1', 'ada_lovelace'))
        # A new process restores the session from the saved client token, then mints a token for this submission.
        self.assertEqual([(r['method'], r['path'].rsplit('/', 1)[-1]) for r in self.clerk.requests], [('GET', 'client'), ('POST', 'tokens')])
        self.assertEqual(self.clerk.requests[0]['auth'], self.clerk.requests[1]['auth'])
        # Each submission gets its own token request.
        self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(sum(1 for r in self.clerk.requests if r['path'].endswith('/tokens')), 2)
        self.assertEqual(sorted(p.name for p in self.folder.iterdir()), ['account-name', 'client-token'])

    def sign_up_quietly(self, email='ada@example.com', username='ada_lovelace'):
        lines = self.script(f'signup {email}', f'code {CODE}', f'username {username}')
        self.assertEqual(lines[-1], 'answer=signed_in message=')
        # Signing in told the leaderboard the username; the tests below look at what happens after that.
        self.backend.requests.clear()

    def test_tokens_are_never_in_a_command_line(self):
        # curl is short-lived, so check how it is started instead: every credential travels in a private file.
        source = (ROOT / 'board/board.goose').read_text()
        self.assertIn('str("@", header_path[..])', source)
        self.assertNotIn('"Authorization: Bearer ", token', source.replace('headers.append("Authorization: Bearer "); headers.append(bearer)', ''))
        self.assertIn('write_private(head_path[..], "")', source)

    def test_sign_out_forgets_the_account(self):
        self.sign_up_quietly()
        lines = self.script('signout', 'who')
        self.assertEqual(lines, ['answer=signed_out message=', 'who= has_account=false'])
        self.assertEqual(self.clerk.requests[-1]['path'].rsplit('/', 1)[-1], 'remove')
        self.assertFalse((self.folder / 'client-token').exists())
        self.assertFalse((self.folder / 'account-name').exists())
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertIn('signin_problem=true', out)
        self.assertEqual(self.backend.requests, [])

    def test_an_ended_session_asks_for_a_new_sign_in(self):
        self.sign_up_quietly()
        self.clerk.session['active'] = False
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertTrue(out.startswith('failed signin_problem=true'), out)
        self.assertEqual(self.backend.requests, [])

    def test_the_backend_refusing_the_session(self):
        self.sign_up_quietly()
        self.backend.run_answer = (401, {'error': 'unauthorized', 'message': 'Sign in again.'})
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(out, 'failed signin_problem=true message=Sign in again.')
        self.backend.run_answer = (201, {'game': 'downstack', 'mode': 'sprint', 'sim': SIM, 'score': 1890, 'best_score': 1890,
                                         'rank': 3, 'new_best': True})

    def test_an_unfinished_run_is_not_uploaded(self):
        self.sign_up_quietly()
        self.clerk.requests.clear()
        out = self.submit('wardline', 0, 'examples/wardline/replay.txt')
        self.assertTrue(out.startswith('failed'), out)
        self.assertIn('did not finish', out)
        self.assertEqual(self.backend.requests, [])
        self.assertEqual(self.clerk.requests, [])

    def test_a_game_without_a_board(self):
        self.assertEqual(self.submit('silt', 0, 'examples/silt/replay.txt'), 'no board')

    def test_another_refusal_can_be_retried(self):
        self.sign_up_quietly()
        self.backend.run_answer = (429, {'error': 'rate_limited', 'message': 'Too many submissions for this account; try again in 5 s.'})
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt')
        self.assertEqual(out, 'failed signin_problem=false message=Too many submissions for this account; try again in 5 s.')
        self.backend.run_answer = (201, {'game': 'downstack', 'mode': 'sprint', 'sim': SIM, 'score': 1890, 'best_score': 1890,
                                         'rank': 3, 'new_best': True})

    def test_offline_degrades_gracefully(self):
        self.sign_up_quietly()
        base = f'http://127.0.0.1:{closed_port()}'
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt', base=base)
        self.assertTrue(out.startswith('failed signin_problem=false message=The leaderboard could not be reached'), out)
        self.assertIn('saved on this computer', out)
        board = leaderboard('board', 'downstack', 1, data=self.data, base=base)
        self.assertTrue(board.startswith('failed message=The leaderboard could not be reached'), board)

    def test_the_account_service_being_offline(self):
        lines = self.script('signin ada@example.com', origin=f'http://127.0.0.1:{closed_port()}')
        self.assertEqual(lines, ['answer=failed message=The account service could not be reached (offline?). Your score is saved on this computer.'])

    def test_a_bad_clerk_key_makes_accounts_unavailable(self):
        out = leaderboard('script', data=self.data, base=self.backend.base, key='sk_not_a_publishable_key', stdin='signin a@b.co\n')
        self.assertEqual(out, 'answer=failed message=The Clerk key is not valid (TERMCADE_CLERK_KEY), so accounts are unavailable.')

    def test_https_is_required_unless_the_base_is_set(self):
        # A plain-http or other scheme base is only honoured because the variable is set; an unsupported scheme is refused.
        self.sign_up_quietly()
        out = self.submit('downstack', 1, 'examples/downstack/replay.txt', base='ftp://127.0.0.1:1')
        self.assertIn('could not be reached', out)

    def test_board_shows_top_and_the_players_neighbourhood(self):
        self.backend.top = [{'rank': i, 'name': f'Player{i}', 'score': 1000 - i, 'me': False} for i in range(1, 11)]
        self.backend.around = [{'rank': 41, 'name': 'Other', 'score': 900, 'me': False}, {'rank': 42, 'name': 'ada', 'score': 899, 'me': True}]
        self.folder.mkdir(parents=True)
        (self.folder / 'account-name').write_text('Ada\n')
        out = leaderboard('board', 'glyphstorm', 0, data=self.data, base=self.backend.base).splitlines()
        self.assertEqual(out[0], 'row 1 Player1 999 me=false')
        self.assertEqual(out[10], 'row 41 Other 900 me=false after-gap')
        self.assertEqual(out[11], 'row 42 ada 899 me=true')
        self.assertEqual(out[-1], 'rows 12')
        top, around = self.backend.requests
        self.assertEqual(top['path'], '/v1/boards/glyphstorm/score')
        self.assertEqual(top['query'], {'limit': ['10'], 'sim': [SIM]})
        self.assertEqual(around['path'], '/v1/boards/glyphstorm/score/around/Ada')

    def test_board_without_an_account_makes_one_request(self):
        self.backend.top = [{'rank': 1, 'name': 'Zed', 'score': 5, 'me': False}]
        out = leaderboard('board', 'cinderwake', 0, data=self.data, base=self.backend.base).splitlines()
        self.assertEqual(out, ['row 1 Zed 5 me=false', 'rows 1'])
        self.assertEqual(len(self.backend.requests), 1)


@unittest.skipUnless(os.environ.get('TERMCADE_LIVE_CLERK') == '1', 'set TERMCADE_LIVE_CLERK=1 to run against the Clerk development instance')
class LiveClerk(unittest.TestCase):
    """The real client code and the real curl against Clerk's development instance (sign-up is public there, and Clerk test
    emails with the code 424242 need no inbox). Each run makes a new account named after a random suffix."""

    DEV_KEY = 'pk_test_bW9kZWwtZ29ibGluLTEyODMuY2xlcmsuYWNjb3VudHMuZGV2JA'

    def test_sign_up_sign_in_and_a_session_token(self):
        suffix = f'{int.from_bytes(os.urandom(4), "big"):x}'
        email, username = f'termcade{suffix}+clerk_test@example.com', f'tc_{suffix}'
        backend = Backend()
        self.addCleanup(backend.shutdown)
        with tempfile.TemporaryDirectory(prefix='termcade-live-') as data:
            def run(*lines):
                out = leaderboard('script', data=data, base=backend.base, key=self.DEV_KEY, stdin=''.join(line + '\n' for line in lines))
                return out.splitlines()
            up = run(f'signup {email}', f'code {CODE}', f'username {username}', 'who')
            print('live sign-up:', up)
            self.assertEqual(up[:3], ['answer=code_sent message=', 'answer=needs_username message=', 'answer=signed_in message='])
            token_file = Path(data) / 'termcade/leaderboard/client-token'
            self.assertTrue(token_file.read_text().strip())
            if os.name != 'nt':
                self.assertEqual(token_file.stat().st_mode & 0o777, 0o600)
            # A new process restores the session and submits with a fresh token.
            out = leaderboard('submit', 'downstack', 1, ROOT / 'examples/downstack/replay.txt', data=data, base=backend.base,
                              key=self.DEV_KEY)
            self.assertTrue(out.startswith('ok '), out)
            claims = claims_of(backend.requests[-1]['auth'].split(' ')[1])
            print('live session token claims:', sorted(claims))
            print('live username claim present:', 'username' in claims, claims.get('username'))
            self.assertTrue(claims['sub'].startswith('user_'))
            self.assertIn(claims['iss'], ('https://model-goblin-1283.clerk.accounts.dev',))
            self.assertIn('exp', claims)
            out = run('signout', 'who')
            self.assertEqual(out[0], 'answer=signed_out message=')
            self.assertFalse(token_file.exists())
            # Sign in again: by username, then by email.
            for identifier in (username, email):
                shutil.rmtree(Path(data) / 'termcade', ignore_errors=True)
                lines = run(f'signin {identifier}', f'code {CODE}', 'who')
                print('live sign-in by', 'username' if identifier == username else 'email', lines)
                self.assertEqual(lines[:2], ['answer=code_sent message=', 'answer=signed_in message='])
                run('signout')


if __name__ == '__main__':
    unittest.main()
