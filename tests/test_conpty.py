"""Drive the built Termcade arcade through a Windows pseudoconsole (ConPTY), with ctypes and pyte only.

The POSIX journeys in test_tui.py use a pseudo-terminal; this is the Windows counterpart for the same loop: the Library
waits on the console through Aukio (`watch_console`), so typed keys, a window resize and the game's 60 Hz timer must all
wake it. A ConPTY host starts the child with STARTF_USESTDHANDLES and null standard handles, or the child would inherit
the host's own redirected handles instead of the pseudoconsole.
"""

import os
from pathlib import Path
import sys
import tempfile
import threading
import time
import unittest

from test_cli import BINARY, ROOT

if os.name == 'nt':
    import ctypes
    from ctypes import wintypes as wt

    sys.path.insert(0, str(ROOT / '.artifacts/pty-python'))
    import pyte

    k32 = ctypes.WinDLL('kernel32', use_last_error=True)
    H = ctypes.c_void_p

    class COORD(ctypes.Structure):
        _fields_ = [('X', ctypes.c_short), ('Y', ctypes.c_short)]

    class STARTUPINFOW(ctypes.Structure):
        _fields_ = [('cb', wt.DWORD), ('lpReserved', wt.LPWSTR), ('lpDesktop', wt.LPWSTR), ('lpTitle', wt.LPWSTR),
                    ('dwX', wt.DWORD), ('dwY', wt.DWORD), ('dwXSize', wt.DWORD), ('dwYSize', wt.DWORD),
                    ('dwXCountChars', wt.DWORD), ('dwYCountChars', wt.DWORD), ('dwFillAttribute', wt.DWORD),
                    ('dwFlags', wt.DWORD), ('wShowWindow', wt.WORD), ('cbReserved2', wt.WORD),
                    ('lpReserved2', ctypes.c_void_p), ('hStdInput', H), ('hStdOutput', H), ('hStdError', H)]

    class STARTUPINFOEXW(ctypes.Structure):
        _fields_ = [('StartupInfo', STARTUPINFOW), ('lpAttributeList', ctypes.c_void_p)]

    class PROCESS_INFORMATION(ctypes.Structure):
        _fields_ = [('hProcess', H), ('hThread', H), ('dwProcessId', wt.DWORD), ('dwThreadId', wt.DWORD)]

    k32.CreatePipe.argtypes = [ctypes.POINTER(H), ctypes.POINTER(H), ctypes.c_void_p, wt.DWORD]
    k32.CreatePseudoConsole.argtypes = [COORD, H, H, wt.DWORD, ctypes.POINTER(H)]
    k32.CreatePseudoConsole.restype = ctypes.c_long
    k32.ResizePseudoConsole.argtypes = [H, COORD]
    k32.ResizePseudoConsole.restype = ctypes.c_long
    k32.ClosePseudoConsole.argtypes = [H]
    k32.InitializeProcThreadAttributeList.argtypes = [ctypes.c_void_p, wt.DWORD, wt.DWORD, ctypes.POINTER(ctypes.c_size_t)]
    k32.UpdateProcThreadAttribute.argtypes = [ctypes.c_void_p, wt.DWORD, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t,
                                              ctypes.c_void_p, ctypes.c_void_p]
    k32.CreateProcessW.argtypes = [wt.LPCWSTR, wt.LPWSTR, ctypes.c_void_p, ctypes.c_void_p, wt.BOOL, wt.DWORD,
                                   ctypes.c_void_p, wt.LPCWSTR, ctypes.c_void_p, ctypes.POINTER(PROCESS_INFORMATION)]
    k32.ReadFile.argtypes = [H, ctypes.c_void_p, wt.DWORD, ctypes.POINTER(wt.DWORD), ctypes.c_void_p]
    k32.WriteFile.argtypes = [H, ctypes.c_void_p, wt.DWORD, ctypes.POINTER(wt.DWORD), ctypes.c_void_p]
    k32.WaitForSingleObject.argtypes = [H, wt.DWORD]
    k32.TerminateProcess.argtypes = [H, wt.UINT]
    k32.GetExitCodeProcess.argtypes = [H, ctypes.POINTER(wt.DWORD)]
    k32.CloseHandle.argtypes = [H]

    STILL_ACTIVE = 259
    WAIT_TIMEOUT = 258

    class ConPty:
        def __init__(self, command, columns, rows, env):
            self.columns, self.rows = columns, rows
            in_r, in_w, out_r, out_w = H(), H(), H(), H()
            assert k32.CreatePipe(ctypes.byref(in_r), ctypes.byref(in_w), None, 0)
            assert k32.CreatePipe(ctypes.byref(out_r), ctypes.byref(out_w), None, 0)
            self.hpc = H()
            result = k32.CreatePseudoConsole(COORD(columns, rows), in_r, out_w, 0, ctypes.byref(self.hpc))
            if result != 0:
                raise OSError(f'CreatePseudoConsole failed: 0x{result & 0xFFFFFFFF:x}')
            self.in_w, self.out_r = in_w, out_r
            k32.CloseHandle(in_r)
            k32.CloseHandle(out_w)
            size = ctypes.c_size_t(0)
            k32.InitializeProcThreadAttributeList(None, 1, 0, ctypes.byref(size))
            self.attributes = (ctypes.c_char * size.value)()
            assert k32.InitializeProcThreadAttributeList(self.attributes, 1, 0, ctypes.byref(size))
            # PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE; the value is the HPCON itself.
            assert k32.UpdateProcThreadAttribute(self.attributes, 0, 0x20016, self.hpc, ctypes.sizeof(H), None, None), \
                ctypes.get_last_error()
            info = STARTUPINFOEXW()
            info.StartupInfo.cb = ctypes.sizeof(STARTUPINFOEXW)
            info.StartupInfo.dwFlags = 0x100
            info.lpAttributeList = ctypes.addressof(self.attributes)
            process = PROCESS_INFORMATION()
            block = ''.join(f'{key}={value}\0' for key, value in env.items()) + '\0'
            created = k32.CreateProcessW(None, ctypes.create_unicode_buffer(command), None, None, False,
                                         0x80000 | 0x400, ctypes.create_unicode_buffer(block), str(ROOT),
                                         ctypes.byref(info), ctypes.byref(process))
            if not created:
                raise OSError(f'CreateProcessW failed: {ctypes.get_last_error()}')
            self.process = process.hProcess
            self.screen = pyte.Screen(columns, rows)
            self.stream = pyte.Stream(self.screen)
            self.raw = bytearray()
            self.lock = threading.Lock()
            threading.Thread(target=self.reader, daemon=True).start()

        def reader(self):
            buffer = (ctypes.c_char * 4096)()
            count = wt.DWORD()
            while True:
                if not k32.ReadFile(self.out_r, buffer, 4096, ctypes.byref(count), None) or count.value == 0:
                    break
                with self.lock:
                    self.raw.extend(buffer[:count.value])
                    self.stream.feed(bytes(buffer[:count.value]).decode('utf-8', 'replace'))

        def send(self, text):
            data = text.encode()
            written = wt.DWORD()
            k32.WriteFile(self.in_w, data, len(data), ctypes.byref(written), None)

        def resize(self, columns, rows):
            result = k32.ResizePseudoConsole(self.hpc, COORD(columns, rows))
            if result != 0:
                raise OSError(f'ResizePseudoConsole failed: 0x{result & 0xFFFFFFFF:x}')
            with self.lock:
                self.screen.resize(lines=rows, columns=columns)

        def alive(self):
            return k32.WaitForSingleObject(self.process, 0) == WAIT_TIMEOUT

        def exit_code(self):
            code = wt.DWORD()
            k32.GetExitCodeProcess(self.process, ctypes.byref(code))
            return code.value

        def display(self):
            with self.lock:
                return '\n'.join(self.screen.display)

        def contains(self, text, seconds=60):
            end = time.monotonic() + seconds
            while time.monotonic() < end:
                if text in self.display():
                    return
                if not self.alive():
                    break
                time.sleep(0.05)
            raise AssertionError(f'Missing {text!r}, exit {self.exit_code() if not self.alive() else "running"}:\n{self.display()}')

        def close(self):
            if self.alive():
                k32.TerminateProcess(self.process, 1)
            k32.ClosePseudoConsole(self.hpc)


@unittest.skipUnless(os.name == 'nt', 'ConPTY checks run on Windows')
class Console(unittest.TestCase):
    def test_library_and_game_through_conpty(self):
        with tempfile.TemporaryDirectory(prefix='termcade-conpty-') as data:
            env = dict(os.environ, TERMCADE_MUTE='1', TERMCADE_NO_SPLASH='1', LOCALAPPDATA=data, APPDATA=data)
            terminal = ConPty(f'"{BINARY}"', 100, 30, env)
            try:
                terminal.contains('› Downstack')
                # Keys reach the Library through the console wait.
                terminal.send('\x1b[B')
                terminal.contains('› Glyphstorm')
                terminal.send('\x1b[A')
                terminal.contains('› Downstack')
                # A game runs on the 60 Hz timer: Enter opens it and the status row counts.
                terminal.send('\r')
                terminal.contains('Downstack  Score 0')
                terminal.send('\r')
                terminal.contains('NEXT')
                terminal.send(' ')
                time.sleep(1)
                # A resize wakes the wait and the game stays on screen at the new size.
                terminal.resize(90, 28)
                time.sleep(1)
                # ConPTY repaints its own buffer on a resize, so the status row can lag; the playfield proves the repaint.
                terminal.contains('HOLD')
                # Escape pauses, a second Escape returns to the Library, q quits cleanly.
                terminal.send('\x1b')
                terminal.contains('Paused')
                terminal.send('\x1b')
                terminal.contains('› Downstack')
                terminal.send('q')
                end = time.monotonic() + 30
                while terminal.alive() and time.monotonic() < end:
                    time.sleep(0.1)
                self.assertFalse(terminal.alive(), terminal.display())
                self.assertEqual(terminal.exit_code(), 0, terminal.display())
            finally:
                terminal.close()


if __name__ == '__main__':
    unittest.main(verbosity=2)
