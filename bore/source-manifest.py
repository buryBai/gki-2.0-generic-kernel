#!/usr/bin/env python3
"""Record pristine tracked tree plus integration changes before adding BORE."""
import hashlib
import os
from pathlib import Path
import subprocess
import sys


def git(root, *args):
    return subprocess.check_output(['git', '-C', root, *args])


def record_tree(root, label):
    print(label, 'tree', git(root, 'rev-parse', 'HEAD^{tree}').decode().strip())
    changed = git(root, 'diff', '--name-only', '-z', 'HEAD', '--')
    untracked = git(root, 'ls-files', '--others', '--exclude-standard', '-z')
    for name in sorted(set((changed + untracked).split(b'\0')) - {b''}):
        relative = os.fsdecode(name)
        path = root / relative
        if label == 'ACK' and relative.rstrip('/') in ('KernelSU', '.gki-patches-applied', '.gki-base-commit'):
            continue
        if path.is_symlink():
            kind, payload = 'symlink', os.fsencode(os.readlink(path))
        elif path.is_file():
            kind = 'executable' if path.stat().st_mode & 0o111 else 'file'
            payload = path.read_bytes()
        elif not path.exists():
            kind, payload = 'removed', b''
        else:
            raise RuntimeError(f'Unexpected source entry: {path}')
        print(label, kind, hashlib.sha256(payload).hexdigest(), repr(relative))


source = Path(sys.argv[1])
record_tree(source, 'ACK')
record_tree(source / 'KernelSU', 'KernelSU')
