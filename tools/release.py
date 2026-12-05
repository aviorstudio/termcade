"""Package the tested Termcade build and validate the release archive set."""

import argparse
import hashlib
from pathlib import Path
import platform
import subprocess
import tarfile
import tempfile
import zipfile

from build import BINARY, OUTPUT, ROOT, TOOLKIT_FILES, version


DIST = ROOT / 'dist'
TARGETS = (
    ('Linux', 'x86_64'), ('Linux', 'arm64'),
    ('Darwin', 'x86_64'), ('Darwin', 'arm64'), ('Windows', 'x86_64'),
)


def archive_name(system, arch):
    extension = 'zip' if system == 'Windows' else 'tar.gz'
    return f'termcade_{system}_{arch}.{extension}'


def files(binary):
    return binary, f'termcade-toolkit-v{version()}', 'THIRD_PARTY_NOTICES.txt'


def verify_archive(path, binary):
    expected = list(files(binary))
    if path.suffix == '.zip':
        with zipfile.ZipFile(path) as archive:
            entries = archive.infolist()
            if sorted(item.filename for item in entries) != sorted(expected):
                raise ValueError(f'Unexpected entries in {path.name}')
            if any(item.is_dir() or (item.external_attr >> 16) & 0o170000 == 0o120000 for item in entries):
                raise ValueError(f'Non-regular files in {path.name}')
            payloads = {name: archive.read(name) for name in expected}
    else:
        with tarfile.open(path, 'r:gz') as archive:
            entries = archive.getmembers()
            if sorted(item.name for item in entries) != sorted(expected) or not all(item.isfile() for item in entries):
                raise ValueError(f'Unexpected entries in {path.name}')
            payloads = {name: archive.extractfile(name).read() for name in expected}
    kit = b'\0'.join((ROOT / name).read_bytes() for name in TOOLKIT_FILES) + b'\0'
    if payloads[expected[1]] != kit or payloads[expected[2]] != (ROOT / expected[2]).read_bytes():
        raise ValueError(f'Toolkit or notices differ from source in {path.name}')
    magic = {'Linux': b'\x7fELF', 'Darwin': b'\xcf\xfa\xed\xfe', 'Windows': b'MZ'}
    system = path.name.split('_', 2)[1]
    if not payloads[binary].startswith(magic[system]):
        raise ValueError(f'Executable format does not match {path.name}')
    return payloads


def package():
    system = platform.system()
    machine = platform.machine().lower()
    arch = {'aarch64': 'arm64', 'amd64': 'x86_64'}.get(machine, machine)
    if (system, arch) not in TARGETS:
        raise ValueError(f'Unsupported release target {system} {arch}')
    DIST.mkdir(exist_ok=True)
    path = DIST / archive_name(system, arch)
    if path.suffix == '.zip':
        with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED) as archive:
            for name in files(BINARY):
                archive.write(OUTPUT / name, name)
    else:
        with tarfile.open(path, 'w:gz') as archive:
            for name in files(BINARY):
                archive.add(OUTPUT / name, arcname=name)
    payloads = verify_archive(path, BINARY)
    with tempfile.TemporaryDirectory(prefix='archive-test-', dir=ROOT / '.artifacts') as scratch:
        extracted = Path(scratch)
        for name, data in payloads.items():
            (extracted / name).write_bytes(data)
        executable = extracted / BINARY
        executable.chmod(0o755)
        subprocess.run([str(executable), 'dev', 'new', 'archive-check'], cwd=extracted, check=True)
        result = subprocess.check_output([str(executable), 'dev', 'check', 'archive-check'], cwd=extracted, text=True)
        if result.strip() != 'Score 6\nComplete yes':
            raise ValueError(f'Unexpected archive replay result: {result}')
    print(path)


def checksums():
    names = sorted(archive_name(*target) for target in TARGETS)
    actual = sorted(item.name for item in DIST.iterdir() if item.name != 'checksums.txt')
    if actual != names:
        raise ValueError(f'Unexpected archive set: {actual}')
    checks = []
    for name in names:
        path = DIST / name
        verify_archive(path, 'termcade.exe' if name.endswith('.zip') else 'termcade')
        checks.append(f'{hashlib.sha256(path.read_bytes()).hexdigest()}  {name}\n')
    (DIST / 'checksums.txt').write_text(''.join(checks), encoding='ascii', newline='\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation', choices=['version', 'package', 'checksums'])
    operation = parser.parse_args().operation
    if operation == 'version':
        print(version())
    elif operation == 'package':
        package()
    else:
        checksums()
