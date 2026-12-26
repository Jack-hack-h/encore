#!/usr/bin/env python3
"""Check packaged Connect fallback paths, optionally against local Mach-O import tables.

Run on macOS with the extracted rootless package root followed by any app images to check.
No application code is run.
"""
import re
import subprocess
import sys
from pathlib import Path


def read(*args):
    return subprocess.check_output(args, text=True)


def verify(root, images):
    folder = root / 'var/jb/usr/lib/encore-lite'
    runtime = folder / 'EncoreApps16.dylib'
    exports = set(read('nm', '-gjU', runtime).splitlines())
    for module in ('Symbols', 'TipKit', 'libswiftObservation'):
        if module == 'libswiftObservation':
            provider = folder / (module + '.dylib')
            install = '/usr/lib/swift/' + provider.name
        else:
            provider = folder / 'connect' / (module + '.framework') / module
            install = '/System/Library/Frameworks/' + module + '.framework/' + module
        read('codesign', '--verify', '--strict', provider)
        read('xcrun', 'dyld_info', '-validate_only', provider)
        assert read('otool', '-D', provider).splitlines()[1] == install
        loads = read('otool', '-L', provider).splitlines()[2:]
        paths = [line.strip().split(' (')[0] for line in loads if 'EncoreApps16' in line]
        assert len(paths) == 1 and paths[0].startswith('@loader_path/')
        assert (provider.parent / paths[0].split('/', 1)[1]).resolve() == runtime.resolve()
        provided = {line.split()[1] for line in read('xcrun', 'dyld_info', '-exports', provider).splitlines()
                    if '[re-export]' in line and '(from EncoreApps16)' in line}
        assert provided and provided <= exports
        required = set()
        for image in images:
            for line in read('xcrun', 'dyld_info', '-imports', image).splitlines():
                match = re.fullmatch(r'\s*0x[0-9a-fA-F]+\s+(\S+)\s+\(from (\w+)\)\s*', line)
                if match and match[2] == module:
                    required.add(match[1])
        if images:
            assert required, 'No required imports found for ' + module
            assert required <= provided, (module, required - provided)
        print(f'{module}: {len(provided)} re-exports, {len(required)} required imports verified')


if __name__ == '__main__':
    verify(Path(sys.argv[1]), sys.argv[2:])
