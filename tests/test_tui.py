"""Exercise the actual Loon arcade in a POSIX pseudo-terminal."""

import codecs
import os
from pathlib import Path
import select
import signal
import struct
import subprocess
import sys
import tempfile
import time
import unittest

from test_cli import BINARY, ROOT, termcade


if os.name != 'nt':
    import fcntl
    import pty
    import termios

    sys.path.insert(0, str(ROOT / '.artifacts/pty-python'))
    import pyte


class Arcade:
    def __init__(self, *args, columns=80, rows=24, data_dir, splash=False, env=None):
        self.master, self.slave = pty.openpty()
        self.screen = pyte.Screen(columns, rows)
        self.stream = pyte.Stream(self.screen)
        self.decoder = codecs.getincrementaldecoder('utf-8')('replace')
        self.raw = bytearray()
        self.reports = bytearray()
        self.resize(columns, rows)

        def attach_terminal():
            os.setsid()
            fcntl.ioctl(0, termios.TIOCSCTTY, 0)

        self.report, reply = os.pipe()
        release, self.release = os.pipe()
        try:
            self.process = subprocess.Popen(
                [sys.executable, ROOT / 'tests/pty_session.py', str(reply), str(release), BINARY, *args],
                stdin=self.slave, stdout=self.slave, stderr=self.slave, cwd=ROOT,
                preexec_fn=attach_terminal, pass_fds=(reply, release),
                env=self.environment(data_dir, splash, env),
            )
        except BaseException:
            for descriptor in (self.master, self.slave, self.report, self.release):
                os.close(descriptor)
            raise
        finally:
            os.close(reply)
            os.close(release)

    @staticmethod
    def environment(data_dir, splash, extra=None):
        # Sound is muted unless a test asks for it, so the suite never makes noise.
        env = dict(os.environ, TERM='xterm-256color', XDG_DATA_HOME=str(data_dir), TERMCADE_MUTE='1')
        # The host terminal must not leak into what the arcade guesses about the test terminal.
        for name in ('WT_SESSION', 'TERM_PROGRAM', 'KITTY_WINDOW_ID', 'VTE_VERSION', 'TMUX'):
            env[name] = ''
        env.update(extra or {})
        if splash:
            env.pop('TERMCADE_NO_SPLASH', None)
        else:
            env['TERMCADE_NO_SPLASH'] = '1'
        return env

    def __enter__(self):
        try:
            self.game_pid = self.wait_for_report()
        except BaseException:
            self.__exit__()
            raise
        return self

    def __exit__(self, *_):
        try:
            if self.process.poll() is None:
                try:
                    os.killpg(self.process.pid, signal.SIGKILL)
                except (ProcessLookupError, PermissionError):
                    self.process.kill()
                self.process.wait(timeout=5)
        finally:
            os.close(self.master)
            os.close(self.slave)
            os.close(self.report)
            os.close(self.release)

    def resize(self, columns, rows):
        self.screen.resize(lines=rows, columns=columns)
        fcntl.ioctl(self.slave, termios.TIOCSWINSZ, struct.pack('HHHH', rows, columns, 0, 0))

    def send(self, data):
        os.write(self.master, data)

    def pump(self, timeout=.05):
        if not select.select([self.master], [], [], timeout)[0]:
            return False
        try:
            data = os.read(self.master, 65536)
        except OSError:
            return False
        if not data:
            return False
        self.raw.extend(data)
        self.stream.feed(self.decoder.decode(data))
        return True

    def wait_for_report(self):
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            newline = self.reports.find(b'\n')
            if newline >= 0:
                value = int(self.reports[:newline])
                del self.reports[:newline + 1]
                return value
            self.pump()
            if select.select([self.report], [], [], 0)[0]:
                data = os.read(self.report, 128)
                if not data:
                    break
                self.reports.extend(data)
        raise AssertionError(f'Terminal session did not report process state: {self.raw[-500:]!r}')

    def contains(self, text):
        end = time.monotonic() + 15
        while time.monotonic() < end:
            self.pump()
            if text in '\n'.join(self.screen.display):
                return
            if self.process.poll() is not None:
                break
        raise AssertionError(f'Missing {text!r}, exit {self.process.poll()}:\n' + '\n'.join(self.screen.display))

    def restored(self, status=0):
        exit_code = self.wait_for_report()
        restored_mode = self.wait_for_report()
        # A PTY can stay readable at EOF after its controlling process exits.
        while self.pump(0):
            pass
        if exit_code != status:
            raise AssertionError(f'Termcade exited {exit_code}: {self.raw[-500:]!r}')
        if not restored_mode:
            raise AssertionError(f'Terminal mode was not restored: {self.raw[-700:]!r}')
        for sequence in (b'\x1b[?1049l', b'\x1b[?1004l', b'\x1b[<u', b'\x1b[?25h'):
            if sequence not in self.raw:
                raise AssertionError(f'Missing terminal restoration sequence {sequence!r}')
        os.write(self.release, b'1')
        self.process.wait(timeout=5)


def score_file(data, game, value, mode=''):
    folder = Path(data) / 'termcade/goose-scores' / f'game-{game}{mode}'
    folder.mkdir(parents=True)
    (folder / str(value)).write_text('Termcade local high score\n')


# Library order: name, one-line summary, status line text once the game is open.
LIBRARY = [
    ('Downstack', 'Falling-block puzzle', 'Downstack  Score 0'),
    ('Glyphstorm', 'Typing defense', 'Glyphstorm  Score 0'),
    ('Hollowrun', 'Cave flyer', 'Hollowrun  Score 0'),
    ('Cinderwake', 'Swarm survival', 'Cinderwake  Score'),
    ('Wardline', 'Tower defense', 'Wardline  Score'),
    ('Gravwell', 'Space duel with gravity', 'Gravwell  Score'),
    ('Silt', 'Falling-sand puzzles', 'Silt  Score'),
]


def choose(arcade, index):
    """Move from the first Library entry to `index` with Down only, so it is deterministic."""
    for _ in range(index):
        arcade.send(b'\x1b[B')
    name, summary, _ = LIBRARY[index]
    arcade.contains(f'› {name}')
    arcade.contains(summary)


@unittest.skipIf(os.name == 'nt', 'POSIX PTY checks run on Linux and macOS')
class Journeys(unittest.TestCase):
    def test_splash_holds_until_a_key_then_hands_off(self):
        def wait(arcade, seconds):
            end = time.monotonic() + seconds
            while time.monotonic() < end:
                arcade.pump()

        def screen(arcade):
            return '\n'.join(arcade.screen.display)

        with tempfile.TemporaryDirectory(prefix='termcade-splash-') as data:
            # Left alone it shows the logo, the studio and the prompt, and stays there.
            with Arcade(data_dir=data, splash=True) as arcade:
                arcade.contains('Termcade v')
                arcade.contains('press any key')
                arcade.contains('A V I O R   S T U D I O')
                wait(arcade, 4)
                self.assertIn('A V I O R   S T U D I O', screen(arcade))
                self.assertIn('press any key', screen(arcade))
                self.assertNotIn('› Downstack', screen(arcade))
                # A key on the held frame enters the Library and is not passed on to it.
                arcade.send(b'\r')
                arcade.contains('› Downstack')
                wait(arcade, 1)
                self.assertNotIn('Score 0', screen(arcade))
                self.assertNotIn('A V I O R', screen(arcade))
                arcade.send(b'q')
                arcade.restored()
            # A key during the intro only jumps to the held frame; the second one continues.
            with Arcade(data_dir=data, splash=True) as arcade:
                wait(arcade, .3)
                arcade.send(b'q')
                arcade.contains('A V I O R   S T U D I O')
                arcade.contains('press any key')
                wait(arcade, 1)
                self.assertNotIn('› Downstack', screen(arcade))
                arcade.send(b'q')
                arcade.contains('› Downstack')
                arcade.send(b'q')
                arcade.restored()
            # Ctrl-C quits at once, even from the splash.
            with Arcade(data_dir=data, splash=True) as arcade:
                arcade.contains('A V I O R')
                arcade.send(b'\x03')
                arcade.restored()
            # The flag turns it off from the start.
            with Arcade('--no-splash', data_dir=data, splash=True) as arcade:
                arcade.contains('› Downstack')
                self.assertNotIn('A V I O R', screen(arcade))
                arcade.send(b'q')
                arcade.restored()

    def test_installed_games_in_the_library(self):
        with tempfile.TemporaryDirectory(prefix='termcade-installed-') as data:
            games = Path(data) / 'termcade/games'
            for game_id, name, body in (('alpha-run', 'Alpha Run', 'printf "HELLO FROM ALPHA\\n"; sleep 1; exit 0'),
                                        ('broken-one', 'Broken One', 'exit 3')):
                folder = games / game_id
                folder.mkdir(parents=True)
                program = folder / game_id
                program.write_text(f'#!/bin/sh\n{body}\n')
                program.chmod(0o755)
                (folder / 'install.txt').write_text(
                    f'id: {game_id}\nname: {name}\ncontrols: Arrows move\nwidth: 64\nheight: 36\ntiming: fixed\ntimed: 0\n'
                    f'repo: acme/{game_id}\ntag: v1.0.0\nasset: x\nexe: {game_id}\nsha256: 0\n')
            score_file(data, 'alpha-run', 77)
            with Arcade(data_dir=data) as arcade:
                # The bundled games stay first; the list says there are installed ones below.
                arcade.contains('› Downstack')
                arcade.contains('Library (2 installed below)')
                for _ in range(len(LIBRARY)):
                    arcade.send(b'\x1b[B')
                arcade.contains('› Alpha Run')
                arcade.contains('Installed (2)')
                arcade.contains('Installed game')
                arcade.contains('acme/alpha-run@v1.0.0')
                arcade.contains('Best')
                arcade.contains('77')
                # Enter hands the terminal to the game; when it ends the Library comes back where it was.
                arcade.send(b'\r')
                arcade.contains('HELLO FROM ALPHA')
                arcade.contains('› Alpha Run')
                arcade.contains('acme/alpha-run@v1.0.0')
                # A game that fails is reported, and Up and Down still wrap over the whole list.
                arcade.send(b'\x1b[B')
                arcade.contains('› Broken One')
                arcade.send(b'\r')
                arcade.contains('Broken One exited with status 3')
                arcade.send(b'\x1b[B')
                arcade.contains('› Downstack')
                arcade.send(b'\x1b[A')
                arcade.contains('› Broken One')
                arcade.send(b'q')
                arcade.restored()

    def test_bundled_library(self):
        with tempfile.TemporaryDirectory(prefix='termcade-library-') as data, Arcade(data_dir=data) as arcade:
            score_file(data, 'downstack', 1234)
            score_file(data, 'downstack', 4231, '-mode1')
            arcade.contains('Library')
            arcade.contains('› Downstack')
            arcade.contains('Best Marathon')
            arcade.contains('Best Sprint')
            arcade.contains('1:10.51')
            # Every game is listed, Down walks the list in order and Up wraps to the last entry.
            for name, _, _ in LIBRARY:
                arcade.contains(name)
            for index in range(1, len(LIBRARY)):
                arcade.send(b'\x1b[B')
                arcade.contains(f'› {LIBRARY[index][0]}')
                arcade.contains(LIBRARY[index][1])
            arcade.send(b'\x1b[B')
            arcade.contains('› Downstack')
            arcade.send(b'\x1b[A')
            arcade.contains(f'› {LIBRARY[-1][0]}')
            arcade.send(b'\x1b[B')
            arcade.contains('› Downstack')
            arcade.send(b'\r')
            arcade.contains('Downstack  Score 0')
            arcade.contains('MARATHON')
            arcade.contains('Best 1234')
            arcade.send(b'\x1b[B')
            arcade.contains('Downstack  Time 0:00.00')
            arcade.contains('Best 1:10.51')
            arcade.send(b'\r')
            arcade.contains('NEXT')
            arcade.contains('Rotate')
            arcade.send(b'\x1b')
            arcade.contains('Paused')
            arcade.send(b'\x1b')
            arcade.contains('› Downstack')
            arcade.resize(30, 7)
            arcade.contains('› Downstack')
            arcade.send(b'\x03')
            arcade.restored()

    def test_glyphstorm_typing_journey(self):
        with tempfile.TemporaryDirectory(prefix='termcade-typing-') as data, Arcade(data_dir=data) as arcade:
            score_file(data, 'glyphstorm', 4321)
            arcade.contains('Library')
            choose(arcade, 1)
            arcade.contains('Best Score')
            arcade.contains('4321')
            arcade.send(b'\r')
            arcade.contains('Glyphstorm  Score 0')
            arcade.contains('Best 4321')
            arcade.contains('Type to defend the base')
            arcade.send(b'\r')
            arcade.contains('SCORE')
            arcade.contains('STREAK')
            arcade.contains('LOCK')
            # No enemy yet: a stray letter is a miss and changes nothing but the accuracy.
            time.sleep(.3)
            arcade.send(b'q')
            arcade.send(b'\t')
            arcade.send(b'\x7f')
            arcade.contains('Tab or Backspace')
            arcade.send(b'\x1b')
            arcade.contains('Paused')
            arcade.send(b'\x1b')
            arcade.contains('› Glyphstorm')
            arcade.send(b'\x03')
            arcade.restored()

    def test_hollowrun_from_library(self):
        with tempfile.TemporaryDirectory(prefix='termcade-cave-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            choose(arcade, 2)
            arcade.send(b'\r')
            arcade.contains('Hollowrun  Score 0')
            arcade.contains('CAVE FLYER')
            arcade.send(b' ')
            arcade.contains('HULL')
            arcade.contains('FUEL')
            arcade.send(b'\x1b')
            arcade.contains('Paused')
            arcade.send(b'\x1b')
            arcade.contains('› Hollowrun')
            arcade.send(b'\x03')
            arcade.restored()

    def test_cinderwake_from_the_library(self):
        with tempfile.TemporaryDirectory(prefix='termcade-swarm-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            choose(arcade, 3)
            arcade.send(b'\r')
            arcade.contains('Cinderwake  Score')
            arcade.contains('HP 120/120')
            arcade.contains('KILLS 0')
            # Held keys without releases keep the ember moving; the clock keeps running.
            for _ in range(12):
                arcade.send(b'd')
                end = time.monotonic() + .08
                while time.monotonic() < end:
                    arcade.pump(.02)
            arcade.send(b'x')
            arcade.contains('DASH ')
            arcade.contains('TIME 0:0')
            arcade.send(b'\x1b')
            arcade.contains('Paused')
            arcade.send(b'\x1b')
            arcade.contains('› Cinderwake')
            arcade.send(b'\x03')
            arcade.restored()

    def test_silt_from_the_library(self):
        with tempfile.TemporaryDirectory(prefix='termcade-silt-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            choose(arcade, 6)
            arcade.send(b'\r')
            arcade.contains('Silt  Score')
            arcade.contains('Challenges')
            arcade.contains('Sandbox')
            # Enter opens the level list, Enter again the first challenge.
            arcade.send(b'\r')
            arcade.contains('CHALLENGES')
            arcade.send(b'\r')
            arcade.contains('First Pour')
            arcade.contains('GOAL')
            # Pick sand, move and pour for a moment.
            arcade.send(b'1')
            for _ in range(10):
                arcade.send(b'd')
                arcade.send(b' ')
                end = time.monotonic() + .06
                while time.monotonic() < end:
                    arcade.pump(.02)
            arcade.contains('Sand')
            arcade.send(b'm')
            arcade.contains('CHALLENGES')
            arcade.send(b'\x1b')
            arcade.contains('Paused')
            arcade.send(b'\x1b')
            arcade.contains('› Silt')
            arcade.send(b'\x03')
            arcade.restored()

    def test_cinderwake_scales_up(self):
        with tempfile.TemporaryDirectory(prefix='termcade-swarm-scale-') as data:
            with Arcade('dev', 'play', ROOT / 'examples/cinderwake', columns=160, rows=48, data_dir=data) as arcade:
                arcade.contains('Cinderwake  Score')
                arcade.contains('/120')
                arcade.contains('KILLS')
                # The right-aligned kill counter sits at twice the 1x column once the layout is doubled.
                self.assertTrue(any(line.find('KILLS') >= 2 * 60 for line in arcade.screen.display))
                arcade.send(b'\x03')
                arcade.restored()

    def test_wardline_from_the_library(self):
        with tempfile.TemporaryDirectory(prefix='termcade-wardline-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            choose(arcade, 4)
            arcade.send(b'\r')
            arcade.contains('Wardline  Score')
            arcade.contains('GOLD')
            arcade.contains('LIVES 20')
            # Pick the Bolt tower, move the cursor and build with Space; gold drops and the tower row shows.
            arcade.send(b'2')
            arcade.send(b'd')
            arcade.send(b' ')
            arcade.contains('GOLD  13')
            arcade.send(b'u')
            arcade.send(b'n')
            arcade.contains('WAVE 1/20')
            arcade.send(b'\x1b')
            arcade.contains('Paused')
            arcade.send(b'\x1b')
            arcade.contains('› Wardline')
            arcade.send(b'\x03')
            arcade.restored()

    def test_wardline_mouse_click_builds(self):
        with tempfile.TemporaryDirectory(prefix='termcade-wardline-mouse-') as data:
            with Arcade('dev', 'play', ROOT / 'examples/wardline', columns=120, rows=36, data_dir=data) as arcade:
                arcade.contains('Wardline  Score')
                arcade.send(b'2')
                # SGR press and release on a field cell (column 21, row 8 are 1-based).
                arcade.send(b'\x1b[<0;21;8M')
                arcade.send(b'\x1b[<0;21;8m')
                arcade.contains('GOLD  13')
                arcade.send(b'\x03')
                arcade.restored()
    @staticmethod
    def settle(arcade, seconds):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            arcade.pump(.02)

    def start_gravwell_versus(self, arcade):
        arcade.contains('Library')
        choose(arcade, 5)
        arcade.send(b'\r')
        arcade.contains('Gravwell  Score')
        arcade.contains('MODE')
        # Right on the first row switches Solo to Versus.
        arcade.send(b'\x1b[C')
        arcade.contains('[VERSUS]')
        arcade.send(b'\r')
        arcade.contains('turn left')
        self.settle(arcade, .4)
        arcade.send(b'\r')
        arcade.contains('ROUND 1')

    def test_gravwell_two_players_hold_keys_with_releases(self):
        # Kitty keyboard protocol: press and release events for keys of both players at once.
        def key(code, event, final='u', mods=1):
            return f'\x1b[{code};{mods}:{event}{final}'.encode()
        with tempfile.TemporaryDirectory(prefix='termcade-gravwell-') as data, Arcade(data_dir=data) as arcade:
            self.start_gravwell_versus(arcade)
            arcade.contains('P1  J2 M3')
            arcade.contains('P2  J2 M3')
            self.settle(arcade, 3.2)
            # P1 holds W (thrust) and P2 holds Up while both lay a mine, all in one burst.
            arcade.send(key(119, 1) + b'\x1b[1;1:1A' + key(103, 1) + key(47, 1))
            for _ in range(10):
                arcade.pump(.05)
            arcade.send(key(103, 3) + key(47, 3))
            arcade.contains('P1  J2 M2')
            arcade.contains('P2  J2 M2')
            # Releasing the thrust keys and jumping with both at once costs both a jump.
            arcade.send(key(119, 3) + b'\x1b[1;1:3A')
            arcade.send(key(115, 1) + b'\x1b[1;1:1B')
            arcade.send(key(115, 3) + b'\x1b[1;1:3B')
            arcade.contains('P1  J1 M2')
            arcade.contains('P2  J1 M2')
            arcade.send(b'\x03')
            arcade.restored()

    def test_gravwell_without_key_releases_still_plays(self):
        # A terminal with no release events: plain bytes. Taps still register and rolling between
        # the two players' keys does not break anything.
        with tempfile.TemporaryDirectory(prefix='termcade-gravwell-legacy-') as data, Arcade(data_dir=data) as arcade:
            self.start_gravwell_versus(arcade)
            self.settle(arcade, 3.2)
            for _ in range(30):
                arcade.send(b'wd' + b'\x1b[A' + b'\x1b[C')
                arcade.pump(.03)
            arcade.send(b'g')
            arcade.contains('P1  J2 M2')
            arcade.send(b'/')
            arcade.contains('P2  J2 M2')
            arcade.send(b'\x1b')
            arcade.contains('Paused')
            arcade.send(b'\x1b')
            arcade.contains('› Gravwell')
            arcade.send(b'\x03')
            arcade.restored()

    def test_every_game_opens_and_returns(self):
        # One session walks the Library: open each game, see its status line, pause, and come back.
        with tempfile.TemporaryDirectory(prefix='termcade-all-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            for index, (name, summary, status) in enumerate(LIBRARY):
                if index:
                    arcade.send(b'\x1b[B')
                arcade.contains(f'› {name}')
                arcade.contains(summary)
                arcade.send(b'\r')
                arcade.contains(status)
                arcade.send(b'\x1b')
                arcade.contains('Paused')
                arcade.send(b'\x1b')
                arcade.contains(f'› {name}')
                arcade.contains('Enter Play')
            arcade.send(b'\x03')
            arcade.restored()

    def test_large_library_lists_every_game(self):
        with tempfile.TemporaryDirectory(prefix='termcade-large-') as data:
            with Arcade(columns=160, rows=48, data_dir=data) as arcade:
                for name, _, _ in LIBRARY:
                    arcade.contains(name)
                arcade.contains('CONTROLS')
                arcade.send(b'\x03')
                arcade.restored()

    def test_library_preserves_queued_keys(self):
        with tempfile.TemporaryDirectory(prefix='termcade-input-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            clears = arcade.raw.count(b'\x1b[2J')
            arcade.send(b'\r\r')
            arcade.contains('NEXT')
            arcade.send(b'\x1b\x1b\r')
            arcade.contains('MARATHON')
            self.assertEqual(arcade.raw.count(b'\x1b[2J'), clears)
            arcade.send(b'\x03')
            arcade.restored()

    def test_resize_stops_gameplay(self):
        with tempfile.TemporaryDirectory(prefix='termcade-resize-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            arcade.send(b'\r')
            arcade.contains('Downstack  Score 0')
            arcade.resize(34, 13)
            arcade.contains('need 70×24')
            arcade.send(b' ')
            arcade.resize(80, 24)
            arcade.contains('Paused')
            arcade.contains('Downstack  Score 0')
            arcade.send(b'\r')
            arcade.contains('Move')
            arcade.send(b'\r')
            arcade.contains('NEXT')
            arcade.resize(38, 16)
            arcade.contains('need 70×24')
            arcade.resize(80, 24)
            arcade.contains('Paused')
            arcade.send(b'\r')
            arcade.contains('NEXT')
            arcade.send(b'\x03')
            arcade.restored()

    def test_big_terminal_scales_up(self):
        with tempfile.TemporaryDirectory(prefix='termcade-scale-') as data:
            with Arcade('dev', 'play', ROOT / 'examples/downstack', columns=150, rows=50, data_dir=data) as arcade:
                arcade.contains('Downstack  Score 0')
                arcade.send(b'\r')
                arcade.contains('NEXT')
                # Labels sit at twice the 1x column once the layout is doubled.
                self.assertTrue(any(line.find('NEXT') >= 2 * 47 + 5 for line in arcade.screen.display))
                arcade.send(b'\x03')
                arcade.restored()

    def test_bundled_score_persists(self):
        with tempfile.TemporaryDirectory(prefix='termcade-scores-') as data:
            with Arcade(data_dir=data) as arcade:
                arcade.contains('Library')
                arcade.send(b'\r\r')
                arcade.contains('NEXT')
                time.sleep(2.4)
                for _ in range(80):
                    arcade.send(b' ')
                    end = time.monotonic() + .3
                    while time.monotonic() < end:
                        arcade.pump(.05)
                    if 'Run complete' in '\n'.join(arcade.screen.display):
                        break
                arcade.contains('Run complete')
                arcade.send(b'\x03')
                arcade.restored()
            scores = list((Path(data) / 'termcade/goose-scores/game-downstack').iterdir())
            self.assertEqual(len(scores), 1)
            best = scores[0].name
            self.assertGreater(int(best), 0)
            with Arcade(data_dir=data) as arcade:
                arcade.contains(f'Best Marathon')
                arcade.contains(best)
                arcade.send(b'\r')
                arcade.contains(f'Best {best}')
                arcade.send(b'\x03')
                arcade.restored()

    def finish_downstack(self, arcade):
        arcade.contains('Library')
        arcade.send(b'\r\r')
        arcade.contains('NEXT')
        time.sleep(2.4)
        for _ in range(80):
            arcade.send(b' ')
            end = time.monotonic() + .3
            while time.monotonic() < end:
                arcade.pump(.05)
            if 'Run complete' in '\n'.join(arcade.screen.display):
                break
        arcade.contains('Run complete')

    def clerk_env(self, backend, clerk):
        return {'TERMCADE_API_BASE': backend.base, 'TERMCADE_CLERK_ORIGIN': clerk.origin}

    def sign_up_in_the_account_screen(self, arcade, email='ada@example.com', username='ada_lovelace'):
        arcade.contains('Account')
        arcade.send(b'u')
        arcade.contains('Your email address:')
        arcade.send(email.encode())
        arcade.contains(f'{email}_')
        arcade.send(b'\r')
        arcade.contains('Enter the code from the email')
        arcade.send(b'424242\r')
        arcade.contains('Choose a username')
        arcade.send(username.encode() + b'\r')
        arcade.contains(f'You are signed in as {username}')

    def test_a_finished_run_can_be_submitted_after_signing_up(self):
        from test_leaderboard import Backend, Clerk
        backend, clerk = Backend(), Clerk()
        self.addCleanup(backend.shutdown)
        self.addCleanup(clerk.shutdown)
        backend.run_answer = (201, {'score': 1, 'best_score': 1, 'rank': 2, 'new_best': True})
        backend.top = [{'rank': 1, 'name': 'Zed', 'score': 99999, 'me': False}]
        with tempfile.TemporaryDirectory(prefix='termcade-submit-') as data:
            with Arcade(data_dir=data, env=self.clerk_env(backend, clerk)) as arcade:
                self.finish_downstack(arcade)
                arcade.contains('S Submit score')
                arcade.contains('L Leaderboard')
                # Signed out, the submit screen asks for an account and nothing is sent.
                arcade.send(b's')
                arcade.contains('Sign in to put this score on the leaderboard')
                self.assertEqual(backend.requests, [])
                arcade.send(b'a')
                self.sign_up_in_the_account_screen(arcade)
                # Back at the submit screen, ready to send as the account.
                arcade.send(b'\r')
                arcade.contains('Send this run as ada_lovelace')
                self.assertEqual([r['path'] for r in backend.requests], ['/v1/me/sync'])
                arcade.send(b'\r')
                arcade.contains('Accepted: rank #2')
                # Signing up told the leaderboard the account's username (a sync with a fresh token), then the run was sent.
                synced, sent = backend.requests
                self.assertEqual(synced['path'], '/v1/me/sync')
                self.assertEqual(sent['path'], '/v1/runs')
                self.assertEqual(sent['query']['mode'], ['marathon'])
                self.assertNotIn('name', sent['query'])
                self.assertTrue(sent['auth'].startswith('Bearer '))
                self.assertTrue(sent['body'].strip())
                arcade.send(b'l')
                arcade.contains('Leaderboard · Downstack · marathon')
                arcade.contains('#1  Zed  99999')
                arcade.send(b'\x1b')
                arcade.contains('Run complete')
                arcade.send(b'\x03')
                arcade.restored()
            token = Path(data) / 'termcade/leaderboard/client-token'
            self.assertEqual((Path(data) / 'termcade/leaderboard/account-name').read_text().strip(), 'ada_lovelace')
            self.assertEqual(oct(token.stat().st_mode & 0o777), '0o600')

    def test_a_new_account_chooses_a_username_before_its_first_submission(self):
        from test_leaderboard import Backend, Clerk
        backend, clerk = Backend(), Clerk()
        self.addCleanup(backend.shutdown)
        self.addCleanup(clerk.shutdown)
        backend.run_answer = (201, {'score': 1, 'best_score': 1, 'rank': 2, 'new_best': True})
        # The account exists in Clerk without a username (an email-only sign-up).
        user = clerk.new_user('ada@example.com', '')
        with tempfile.TemporaryDirectory(prefix='termcade-onboarding-') as data:
            with Arcade(data_dir=data, env=self.clerk_env(backend, clerk)) as arcade:
                self.finish_downstack(arcade)
                arcade.send(b's')
                arcade.contains('Sign in to put this score on the leaderboard')
                arcade.send(b'a')
                arcade.contains('Account')
                arcade.send(b'i')
                arcade.contains('Your email address or username:')
                arcade.send(b'ada@example.com\r')
                arcade.contains('Enter the code from the email')
                arcade.send(b'424242\r')
                # Signed in with no username: the account screen goes straight to onboarding.
                arcade.contains('Choose your username')
                self.assertEqual(backend.requests, [])
                # Clerk's own refusal is shown where the name was typed (a name Clerk finds too short, then a taken one).
                clerk.new_user('grace@example.com', 'taken_name')
                arcade.send(b'taken_name\r')
                arcade.contains('That username is taken.')
                self.assertEqual(user['username'], '')
                arcade.send(b'\x7f' * 10 + b'ada_lovelace\r')
                arcade.contains('Your username is now ada_lovelace.')
                self.assertEqual(user['username'], 'ada_lovelace')
                sync, = backend.requests
                self.assertEqual(sync['path'], '/v1/me/sync')
                arcade.send(b'\r')
                arcade.contains('Send this run as ada_lovelace')
                arcade.send(b'\r')
                arcade.contains('Accepted: rank #2')
                arcade.send(b'\x03')
                arcade.restored()

    def test_a_submission_the_leaderboard_refuses_for_want_of_a_username_routes_to_onboarding(self):
        from test_leaderboard import Backend, Clerk
        backend, clerk = Backend(), Clerk()
        self.addCleanup(backend.shutdown)
        self.addCleanup(clerk.shutdown)
        backend.run_answers = [(403, {'error': 'username_required', 'message': 'Choose a username first.'})]
        backend.run_answer = (201, {'score': 1, 'best_score': 1, 'rank': 2, 'new_best': True})
        user = clerk.new_user('ada@example.com', '')
        with tempfile.TemporaryDirectory(prefix='termcade-onboarding-') as data:
            with Arcade(data_dir=data, env=self.clerk_env(backend, clerk)) as arcade:
                self.finish_downstack(arcade)
                arcade.send(b's')
                arcade.contains('Sign in to put this score on the leaderboard')
                arcade.send(b'a')
                arcade.contains('Account')
                arcade.send(b'i')
                arcade.contains('Your email address or username:')
                arcade.send(b'ada@example.com\r')
                arcade.contains('Enter the code from the email')
                arcade.send(b'424242\r')
                arcade.contains('Choose your username')
                # The player skips it for now and tries to send the run anyway.
                arcade.send(b'\x1b')
                arcade.contains('Signed in')
                arcade.send(b'\x1b')
                arcade.contains('Send this run as')
                arcade.send(b'\r')
                arcade.contains('Choose a username first.')
                arcade.contains('Enter Choose a username')
                arcade.send(b'\r')
                arcade.contains('Choose your username')
                arcade.send(b'ada_lovelace\r')
                arcade.contains('Your username is now ada_lovelace.')
                arcade.send(b'\r')
                arcade.contains('Send this run as ada_lovelace')
                arcade.send(b'\r')
                arcade.contains('Accepted: rank #2')
                self.assertEqual(user['username'], 'ada_lovelace')
                self.assertEqual([r['path'] for r in backend.requests], ['/v1/runs', '/v1/me/sync', '/v1/runs'])
                arcade.send(b'\x03')
                arcade.restored()

    def test_the_account_screen_shows_and_changes_the_username(self):
        from test_leaderboard import Backend, Clerk
        backend, clerk = Backend(), Clerk()
        self.addCleanup(backend.shutdown)
        self.addCleanup(clerk.shutdown)
        user = clerk.new_user('ada@example.com', 'ada_lovelace')
        clerk.new_user('grace@example.com', 'grace_hopper')
        with tempfile.TemporaryDirectory(prefix='termcade-rename-') as data:
            with Arcade(data_dir=data, env=self.clerk_env(backend, clerk)) as arcade:
                arcade.contains('L Board')
                arcade.send(b'a')
                arcade.send(b'i')
                arcade.contains('Your email address or username:')
                arcade.send(b'ada@example.com\r')
                arcade.contains('Enter the code from the email')
                arcade.send(b'424242\r')
                arcade.contains('You are signed in as ada_lovelace')
                arcade.send(b'\r')
                arcade.contains('Username: ada_lovelace')
                arcade.contains('N Change username')
                backend.requests.clear()
                arcade.send(b'n')
                arcade.contains('Choose your username')
                arcade.send(b'Grace_Hopper\r')
                arcade.contains('That username is taken.')
                self.assertEqual(backend.requests, [])
                arcade.send(b'\x7f' * 12 + b'ada_new\r')
                arcade.contains('Your username is now ada_new.')
                self.assertEqual(user['username'], 'ada_new')
                sync, = backend.requests
                self.assertEqual(sync['path'], '/v1/me/sync')
                arcade.send(b'\r')
                arcade.contains('Username: ada_new')
                arcade.send(b'\x1b')
                arcade.contains('L Board')
                arcade.send(b'\x03')
                arcade.restored()
            self.assertEqual((Path(data) / 'termcade/leaderboard/account-name').read_text().strip(), 'ada_new')

    def test_the_account_screen_signs_in_by_email_and_by_username_and_out(self):
        from test_leaderboard import Backend, Clerk
        backend, clerk = Backend(), Clerk()
        self.addCleanup(backend.shutdown)
        self.addCleanup(clerk.shutdown)
        clerk.new_user('ada@example.com', 'ada_lovelace')
        with tempfile.TemporaryDirectory(prefix='termcade-account-') as data:
            with Arcade(data_dir=data, env=self.clerk_env(backend, clerk)) as arcade:
                arcade.contains('L Board')
                for identifier in ('ada@example.com', 'ada_lovelace'):
                    arcade.send(b'a')
                    arcade.contains('Not signed in')
                    arcade.send(b'i')
                    arcade.contains('Your email address or username:')
                    arcade.send(identifier.encode() + b'\r')
                    arcade.contains('Enter the code from the email')
                    arcade.send(b'000000\r')
                    arcade.contains('The verification code is invalid')
                    arcade.send(b'\x7f' * 6 + b'424242\r')
                    arcade.contains('You are signed in as ada_lovelace')
                    arcade.send(b'\r')
                    arcade.contains('Signed in as ada_lovelace')
                    arcade.send(b'o')
                    arcade.contains('You are signed out')
                    arcade.send(b'\x1b')
                    arcade.contains('L Board')
                arcade.send(b'\x03')
                arcade.restored()
            self.assertFalse((Path(data) / 'termcade/leaderboard/client-token').exists())

    def test_a_submission_survives_being_offline(self):
        from test_leaderboard import Clerk
        clerk = Clerk()
        self.addCleanup(clerk.shutdown)
        clerk.new_user('ada@example.com', 'ada_lovelace')
        with tempfile.TemporaryDirectory(prefix='termcade-offline-') as data:
            env = {'TERMCADE_API_BASE': 'http://127.0.0.1:9', 'TERMCADE_CLERK_ORIGIN': clerk.origin}
            with Arcade(data_dir=data, env=env) as arcade:
                self.finish_downstack(arcade)
                arcade.send(b's')
                arcade.contains('Sign in to put this score on the leaderboard')
                arcade.send(b'\x1b')
                end = time.monotonic() + 15
                while 'Sign in to put this score' in '\n'.join(arcade.screen.display) and time.monotonic() < end:
                    arcade.pump()
                arcade.contains('Run complete')
                self.assertNotIn('Sign in to put this score', '\n'.join(arcade.screen.display))
                arcade.send(b'\x03')
                arcade.restored()
            scores = list((Path(data) / 'termcade/goose-scores/game-downstack').iterdir())
            self.assertEqual(len(scores), 1)

    def test_the_library_shows_a_board(self):
        from test_leaderboard import Backend
        backend = Backend()
        self.addCleanup(backend.shutdown)
        backend.top = [{'rank': 1, 'name': 'Zed', 'score': 4242, 'me': False}]
        with tempfile.TemporaryDirectory(prefix='termcade-board-') as data:
            with Arcade(data_dir=data, env={'TERMCADE_API_BASE': backend.base}) as arcade:
                arcade.contains('L Board')
                arcade.send(b'l')
                arcade.contains('Leaderboard · Downstack · marathon')
                arcade.contains('#1  Zed  4242')
                arcade.send(b'\x1b[C')
                arcade.contains('Leaderboard · Downstack · sprint')
                arcade.send(b'\x1b')
                arcade.contains('› Downstack')
                choose(arcade, 5)
                arcade.send(b'l')
                arcade.contains('This game has no leaderboard')
                arcade.send(b'\x03')
                arcade.restored()

    def answer_probe(self, arcade, reply):
        end = time.monotonic() + 10
        while b'\x1b[c' not in arcade.raw and time.monotonic() < end:
            arcade.pump(.02)
        self.assertIn(b'\x1b[?u', arcade.raw)
        self.assertIn(b'\x1b[>0q', arcade.raw)
        arcade.send(reply)

    def test_terminal_probe_chooses_detail_and_keyboard(self):
        with tempfile.TemporaryDirectory(prefix='termcade-probe-') as data:
            # A terminal that names itself and supports the kitty keyboard protocol gets Sextant at once.
            with Arcade(data_dir=data, columns=120, rows=36) as arcade:
                self.answer_probe(arcade, b'\x1b[?27u\x1bP>|ghostty 1.0.1\x1b\\\x1b[?62;22c')
                arcade.contains('Pixel detail: Auto (Sextant)')
                self.assertNotIn(b'\x1b[<u', bytes(arcade.raw))
                arcade.send(b'\x03')
                arcade.restored()
            # An unnamed terminal without the protocol stays on Quadrant and drops the keyboard modes.
            with Arcade(data_dir=data, columns=120, rows=36) as arcade:
                self.answer_probe(arcade, b'\x1b[?62;22c')
                arcade.contains('Pixel detail: Auto (Quadrant)')
                end = time.monotonic() + 5
                while b'\x1b[<u' not in arcade.raw[arcade.raw.find(b'\x1b[c'):] and time.monotonic() < end:
                    arcade.pump(.02)
                self.assertIn(b'\x1b[<u', bytes(arcade.raw)[bytes(arcade.raw).find(b'\x1b[c'):])
                arcade.send(b'\x03')
                arcade.restored()

    def test_pixel_detail_setting(self):
        with tempfile.TemporaryDirectory(prefix='termcade-detail-') as data:
            saved = Path(data) / 'termcade/pixel-detail'
            with Arcade(data_dir=data, columns=120, rows=36) as arcade:
                arcade.contains('Library')
                arcade.contains('Pixel detail: Auto')
                arcade.send(b'p')
                arcade.contains('Octant')
                arcade.contains('Quadrant')
                arcade.send(b'\x1b[C')
                arcade.contains('Exact')
                end = time.monotonic() + 5
                while not saved.exists() and time.monotonic() < end:
                    arcade.pump(.05)
                self.assertEqual(saved.read_text().strip(), 'Exact')
                arcade.send(b'\r')
                arcade.contains('Pixel detail: Exact')
                arcade.send(b'\x03')
                arcade.restored()
            with Arcade(data_dir=data) as arcade:
                arcade.contains('Pixel detail: Exact')
                arcade.send(b'\x03')
                arcade.restored()

    def test_sound_setting(self):
        sound = {'TERMCADE_MUTE': '0', 'SDL_AUDIO_DRIVER': 'dummy'}
        with tempfile.TemporaryDirectory(prefix='termcade-sound-') as data:
            saved = Path(data) / 'termcade/sound'
            with Arcade(data_dir=data, columns=120, rows=36, env=sound) as arcade:
                arcade.contains('Sound: Medium')
                arcade.send(b's')
                arcade.contains('Short synthesized cues')
                arcade.contains('Medium')
                if os.environ.get('CI'):
                    # CI has the dummy driver, so a real mixer must have opened on it.
                    arcade.contains('Press F2 at any time')
                arcade.send(b'\x1b[C')
                end = time.monotonic() + 5
                while not saved.exists() and time.monotonic() < end:
                    arcade.pump(.05)
                self.assertEqual(saved.read_text().strip(), 'High')
                arcade.send(b'\x1b[C')
                arcade.send(b'\x1b[D')
                arcade.send(b'\x1b[D')
                end = time.monotonic() + 5
                while saved.read_text().strip() != 'Medium' and time.monotonic() < end:
                    arcade.pump(.05)
                arcade.send(b'\x1b[D')
                arcade.send(b'\x1b[D')
                end = time.monotonic() + 5
                while saved.read_text().strip() != 'Off' and time.monotonic() < end:
                    arcade.pump(.05)
                self.assertEqual(saved.read_text().strip(), 'Off')
                arcade.send(b'\r')
                arcade.contains('Sound: Off')
                arcade.send(b'\x03')
                arcade.restored()
            with Arcade(data_dir=data, env=sound) as arcade:
                arcade.contains('Sound: Off')
                arcade.send(b'\x03')
                arcade.restored()

    def test_mute_key_and_flag(self):
        sound = {'TERMCADE_MUTE': '0', 'SDL_AUDIO_DRIVER': 'dummy'}
        with tempfile.TemporaryDirectory(prefix='termcade-mute-') as data:
            with Arcade(data_dir=data, columns=120, rows=36, env=sound) as arcade:
                arcade.contains('Sound: Medium')
                arcade.send(b'\x1bOQ')
                arcade.contains('Sound: Muted')
                arcade.send(b'\r\r')
                arcade.contains('NEXT')
                arcade.contains('Muted · F2')
                # F2 is global: it also works inside a game and the saved level is untouched.
                arcade.send(b'\x1b[12~')
                end = time.monotonic() + 5
                while 'Muted · F2' in '\n'.join(arcade.screen.display) and time.monotonic() < end:
                    arcade.pump(.05)
                self.assertNotIn('Muted · F2', '\n'.join(arcade.screen.display))
                arcade.send(b'\x1b')
                arcade.send(b'\x1b')
                arcade.contains('› Downstack')
                arcade.contains('Sound: Medium')
                arcade.send(b'\x03')
                arcade.restored()
            self.assertFalse((Path(data) / 'termcade/sound').exists())
            # The flag and the environment mute a run from the start.
            for arguments, extra in ((('--mute',), {'TERMCADE_MUTE': '0'}), ((), {'TERMCADE_MUTE': '1'})):
                with Arcade(*arguments, data_dir=data, env={'SDL_AUDIO_DRIVER': 'dummy', **extra}) as arcade:
                    arcade.contains('Sound: Muted')
                    arcade.send(b'\x03')
                    arcade.restored()
            with Arcade('--mute', '--no-splash', data_dir=data) as arcade:
                arcade.contains('Sound: Muted')
                arcade.send(b'\x03')
                arcade.restored()

    def test_audio_session_cleanup_with_dummy_and_unavailable_drivers(self):
        # A real mixer on SDL's dummy driver (threads and all), and a driver that cannot open: both
        # play through the Library and a game and shut down cleanly, restoring the terminal.
        for driver in ('dummy', 'termcade-no-such-driver'):
            with self.subTest(driver=driver), tempfile.TemporaryDirectory(prefix='termcade-audio-') as data:
                env = {'TERMCADE_MUTE': '0', 'SDL_AUDIO_DRIVER': driver}
                with Arcade(data_dir=data, columns=100, rows=30, env=env) as arcade:
                    arcade.contains('› Downstack')
                    arcade.send(b'\x1b[B')
                    arcade.contains('› Glyphstorm')
                    arcade.send(b'\x1b[A')
                    arcade.send(b'\r')
                    arcade.contains('MARATHON')
                    arcade.send(b'\r')
                    arcade.contains('NEXT')
                    for key in (b'\x1b[D', b'\x1b[C', b'\x1b[A', b' '):
                        arcade.send(key)
                        for _ in range(4):
                            arcade.pump(.05)
                    arcade.send(b'\x1b')
                    arcade.send(b'\x1b')
                    arcade.contains('› Downstack')
                    os.kill(arcade.game_pid, signal.SIGTERM)
                    arcade.restored()

    def test_splash_plays_without_a_device(self):
        with tempfile.TemporaryDirectory(prefix='termcade-splash-sound-') as data:
            env = {'TERMCADE_MUTE': '0', 'SDL_AUDIO_DRIVER': 'dummy'}
            with Arcade(data_dir=data, splash=True, env=env) as arcade:
                arcade.contains('A V I O R   S T U D I O')
                arcade.contains('press any key')
                # Hold the final frame (the logo lock sting has played by now), then enter the Library.
                end = time.monotonic() + 3
                while time.monotonic() < end:
                    arcade.pump()
                arcade.send(b'x')
                arcade.contains('› Downstack')
                arcade.send(b'\x03')
                arcade.restored()

    def test_focus_loss_pauses(self):
        with tempfile.TemporaryDirectory(prefix='termcade-focus-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            arcade.send(b'\r\r')
            arcade.contains('NEXT')
            arcade.send(b'\x1b[O')
            arcade.contains('Paused · Focus lost')
            arcade.send(b'\r')
            arcade.contains('Move')
            arcade.send(b'\x03')
            arcade.restored()

    def test_signals_end_the_library_cleanly(self):
        # Aukio owns the process's signals: each one is held, reported to the loop and ends it with the terminal restored.
        for name in ('SIGINT', 'SIGTERM', 'SIGHUP'):
            with self.subTest(signal=name), tempfile.TemporaryDirectory(prefix='termcade-signal-') as data:
                with Arcade(data_dir=data) as arcade:
                    arcade.contains('› Downstack')
                    os.kill(arcade.game_pid, getattr(signal, name))
                    arcade.restored()

    def test_signal_while_a_game_runs(self):
        with tempfile.TemporaryDirectory(prefix='termcade-signal-game-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('› Downstack')
            arcade.send(b'\r')
            arcade.contains('MARATHON')
            arcade.send(b'\r')
            arcade.contains('NEXT')
            os.kill(arcade.game_pid, signal.SIGTERM)
            arcade.restored()

    @unittest.skipUnless(os.path.exists('/proc/self/stat'), 'CPU time is read from /proc')
    def test_idle_library_sleeps_in_the_wait(self):
        def cpu_seconds(pid):
            fields = Path(f'/proc/{pid}/stat').read_text().rsplit(')', 1)[1].split()
            return (int(fields[11]) + int(fields[12])) / os.sysconf('SC_CLK_TCK')

        with tempfile.TemporaryDirectory(prefix='termcade-idle-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('› Downstack')
            # Let the start-up probe and the first frames finish, then watch what an idle Library costs.
            end = time.monotonic() + 1
            while time.monotonic() < end:
                arcade.pump()
            before, started = cpu_seconds(arcade.game_pid), time.monotonic()
            while time.monotonic() - started < 3:
                arcade.pump()
            used = cpu_seconds(arcade.game_pid) - before
            # The Library redraws on a 50 ms timer; waiting in the operating system between wakes costs a few percent.
            self.assertLess(used / (time.monotonic() - started), 0.25, f'{used:.2f}s of CPU in 3s')
            arcade.send(b'\x03')
            arcade.restored()

    def test_generated_game_and_signal_cleanup(self):
        with tempfile.TemporaryDirectory(prefix='termcade-pty-') as temporary:
            folder = Path(temporary)
            result = termcade('dev', 'new', 'example', cwd=folder)
            self.assertEqual(result.returncode, 0, result.stderr)
            project = folder / 'example'
            with Arcade('dev', 'play', project, columns=70, rows=24, data_dir=folder / 'data') as arcade:
                arcade.contains('Starter  Score 0')
                arcade.contains('orbs 0/6')
                arcade.send(b'\x1b[C')
                os.kill(arcade.game_pid, signal.SIGTERM)
                arcade.restored()

    def test_example_runs_from_source(self):
        with tempfile.TemporaryDirectory(prefix='termcade-source-') as data:
            with Arcade('dev', 'play', ROOT / 'examples/downstack', data_dir=data) as arcade:
                arcade.contains('Downstack  Score 0')
                arcade.contains('MARATHON')
                arcade.send(b'\x1b')
                arcade.contains('Paused')
                arcade.send(b'r')
                arcade.contains('MARATHON')
                arcade.send(b'\x03')
                arcade.restored()

    def test_preview_recovers_terminal_after_game_error(self):
        with tempfile.TemporaryDirectory(prefix='termcade-failure-') as temporary:
            folder = Path(temporary)
            created = termcade('dev', 'new', 'failure', cwd=folder)
            self.assertEqual(created.returncode, 0, created.stderr)
            project = folder / 'failure'
            game = project / 'game.goose'
            source = game.read_text(encoding='utf-8')
            edited = source.replace('game.x += SPEED;', 'assert(false);')
            self.assertNotEqual(edited, source)
            game.write_text(edited, encoding='utf-8')
            with Arcade('dev', 'play', project, columns=70, rows=24, data_dir=folder / 'data') as arcade:
                arcade.contains('Starter  Score 0')
                arcade.send(b'\x1b[C')
                arcade.restored(status=1)
                self.assertIn(b'The local game exited with status 1', arcade.raw)


if __name__ == '__main__':
    unittest.main(verbosity=2)
