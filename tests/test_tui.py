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
    def __init__(self, *args, columns=80, rows=24, data_dir):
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
                env=dict(os.environ, TERM='xterm-256color', XDG_DATA_HOME=str(data_dir)),
            )
        except BaseException:
            for descriptor in (self.master, self.slave, self.report, self.release):
                os.close(descriptor)
            raise
        finally:
            os.close(reply)
            os.close(release)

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


@unittest.skipIf(os.name == 'nt', 'POSIX PTY checks run on Linux and macOS')
class Journeys(unittest.TestCase):
    def test_bundled_library(self):
        with tempfile.TemporaryDirectory(prefix='termcade-library-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            games = [
                ('Paddle Rally', 'CPU 0'),
                ('Downstack', 'NEXT'),
                ('Coil Run', 'Arrow keys to start'),
                ('Brick Circuit', 'BRICKS 36'),
                ('Drift Field', 'ROCKS 7'),
                ('Signal Siege', 'WAVE 1/3'),
            ]
            for i, (name, playfield) in enumerate(games):
                with self.subTest(game=name):
                    if i:
                        arcade.send(b'\x1b[B')
                    arcade.contains(f'› {name}')
                    arcade.send(b'\r')
                    arcade.contains(f'{name}  Score 0')
                    arcade.contains(playfield)
                    arcade.contains('Ready')
                    arcade.send(b' ')
                    arcade.contains('Esc pause')
                    arcade.send(b'\x1b')
                    arcade.contains('Paused')
                    arcade.send(b'\x1b')
                    arcade.contains(f'› {name}')
            arcade.resize(30, 7)
            arcade.contains('› Signal Siege')
            arcade.send(b'\x1b[B')
            arcade.contains('› Paddle Rally')
            arcade.send(b'\x03')
            arcade.restored()

    def test_library_preserves_queued_keys(self):
        with tempfile.TemporaryDirectory(prefix='termcade-input-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            clears = arcade.raw.count(b'\x1b[2J')
            arcade.send(b'\x1b[B\x1b[B\r\x1b[C')
            arcade.contains('SPARKS')
            arcade.send(b'\x1b\x1b\x1b[B\r ')
            arcade.contains('Brick Circuit  Score 0')
            arcade.contains('Esc pause')
            self.assertEqual(arcade.raw.count(b'\x1b[2J'), clears)
            arcade.send(b'q')
            arcade.restored()

    def test_resize_stops_gameplay(self):
        with tempfile.TemporaryDirectory(prefix='termcade-resize-') as data, Arcade(data_dir=data) as arcade:
            arcade.contains('Library')
            arcade.send(b'\x1b[B\r')
            arcade.contains('Downstack  Score 0')
            arcade.resize(34, 13)
            arcade.contains('Resize to 41×23')
            arcade.send(b' ')
            arcade.resize(80, 24)
            arcade.contains('Ready')
            arcade.contains('Downstack  Score 0')
            arcade.send(b' ')
            arcade.contains('Downstack  Score 1')
            arcade.resize(38, 16)
            arcade.contains('Resize to 41×23')
            arcade.send(b'\r ')
            arcade.resize(80, 24)
            arcade.contains('Paused')
            arcade.contains('Downstack  Score 1')
            arcade.send(b'\r ')
            arcade.contains('Downstack  Score 2')
            arcade.send(b'q')
            arcade.restored()

    def test_bundled_score_persists(self):
        with tempfile.TemporaryDirectory(prefix='termcade-scores-') as data:
            with Arcade(data_dir=data) as arcade:
                arcade.contains('Library')
                arcade.send(b'\x1b[B' * 2)
                arcade.contains('› Coil Run')
                arcade.send(b'\r')
                arcade.contains('Coil Run  Score 0')
                arcade.send(b'\x1b[C')
                arcade.contains('Game complete')
                arcade.contains('Score 2')
                arcade.contains('Best 2')
                arcade.send(b'r')
                arcade.contains('Ready')
                arcade.send(b'\x1b[C')
                arcade.contains('Esc pause')
                arcade.send(b'\x1b[O')
                arcade.contains('Paused · Focus lost')
                arcade.send(b'\r')
                arcade.contains('Esc pause')
                arcade.resize(42, 5)
                arcade.contains('Resize to 28×19')
                arcade.send(b'q')
                arcade.restored()
            with Arcade(data_dir=data) as arcade:
                arcade.contains('Library')
                arcade.send(b'\x1b[B' * 2)
                arcade.contains('› Coil Run')
                arcade.send(b'\r')
                arcade.contains('Best 2')
                arcade.send(b'q')
                arcade.restored()

    def test_generated_game_and_signal_cleanup(self):
        with tempfile.TemporaryDirectory(prefix='termcade-pty-') as temporary:
            folder = Path(temporary)
            result = termcade('dev', 'new', 'example', cwd=folder)
            self.assertEqual(result.returncode, 0, result.stderr)
            project = folder / 'example'
            with Arcade('dev', 'play', project, columns=35, rows=10, data_dir=folder / 'data') as arcade:
                arcade.contains('Spark Run  Score 0')
                arcade.send(b'\x1b[C')
                arcade.contains('..@...*...')
                os.kill(arcade.game_pid, signal.SIGTERM)
                arcade.restored()

    def test_fixed_step_example(self):
        with tempfile.TemporaryDirectory(prefix='termcade-fixed-') as data:
            with Arcade('dev', 'play', ROOT / 'examples/signal-relay', data_dir=data) as arcade:
                arcade.contains('Signal Relay  Score 0')
                arcade.contains('Time 25s')
                arcade.send(b'\x1b')
                arcade.contains('Paused')
                arcade.send(b'r')
                arcade.contains('Time 26s')
                arcade.send(b'q')
                arcade.restored()

    def test_preview_recovers_terminal_after_game_error(self):
        with tempfile.TemporaryDirectory(prefix='termcade-failure-') as temporary:
            folder = Path(temporary)
            created = termcade('dev', 'new', 'failure', cwd=folder)
            self.assertEqual(created.returncode, 0, created.stderr)
            project = folder / 'failure'
            game = project / 'game.goose'
            source = game.read_text(encoding='utf-8')
            edited = source.replace('assert(termcade::move(game.world, game.player, next));', 'assert(false);')
            self.assertNotEqual(edited, source)
            game.write_text(edited, encoding='utf-8')
            with Arcade('dev', 'play', project, data_dir=folder / 'data') as arcade:
                arcade.contains('Spark Run  Score 0')
                arcade.send(b'\x1b[C')
                arcade.restored(status=1)
                self.assertIn(b'The local game exited with status 1', arcade.raw)


if __name__ == '__main__':
    unittest.main(verbosity=2)
