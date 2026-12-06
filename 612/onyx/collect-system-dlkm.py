#!/usr/bin/env python3
"""Collect same-build system DLKM modules and their hard dependencies."""
import csv
import hashlib
from pathlib import Path, PurePosixPath
import shutil
import subprocess
import sys


def module_key(path):
    return PurePosixPath(path).stem.replace('-', '_')


def module_path(entry):
    path = PurePosixPath(entry)
    if path.is_absolute() or '..' in path.parts or '\\' in entry or path.suffix not in ('.o', '.ko'):
        raise ValueError(f'Invalid module path: {entry}')
    return path.with_suffix('.ko').as_posix()


def roots(manifest, group='system-dlkm'):
    with manifest.open(encoding='utf-8', newline='') as stream:
        rows = list(csv.DictReader(stream, delimiter='\t'))
    load = sorted((int(row['load_order']), module_path(row['ack_module'])) for row in rows if row['load_order'])
    targets = [module_path(row['ack_module']) for row in rows]
    orders = [order for order, _ in load]
    expected = {'system-dlkm': (96, 78), 'vendor-ipc': (12, 12)}[group]
    if (len(targets), len(load)) != expected or len(set(targets)) != len(targets) or orders != list(range(1, len(load) + 1)):
        raise ValueError(f'Invalid {group} manifest: expected {expected[0]} distinct targets and {expected[1]} ordered roots')
    return [path for _, path in load], targets


def modinfo(path, field):
    return subprocess.check_output(['modinfo', '-F', field, str(path)], text=True).strip()


def collect(out, evidence, manifest, group='system-dlkm'):
    load, targets = roots(manifest, group)
    release = (out / 'include/config/kernel.release').read_text().strip()
    indexed = {}
    for line in (out / 'modules.order').read_text().splitlines():
        relative = module_path(line)
        key = module_key(relative)
        if key in indexed:
            raise ValueError(f'Duplicate module key: {relative} and {indexed[key]}')
        indexed[key] = relative
    builtin = {module_key(line) for line in (out / 'modules.builtin').read_text().splitlines()}
    for path in targets:
        if indexed.get(module_key(path)) != path:
            raise ValueError(f'Stock target missing from same-build modules.order: {path}')

    ordered = {}
    visiting = set()

    def visit(key):
        if key in ordered:
            return
        if key in visiting:
            raise ValueError(f'Module dependency cycle at {key}')
        if key not in indexed:
            if key in builtin:
                return
            raise ValueError(f'Missing module dependency: {key}')
        relative = indexed[key]
        path = out / relative
        with path.open('rb') as stream:
            header = stream.read(20)
        if header[:6] != b'\x7fELF\x02\x01' or header[16:20] != b'\x01\x00\xb7\x00':
            raise ValueError(f'Expected AArch64 relocatable ELF: {relative}')
        if modinfo(path, 'vermagic').split()[:1] != [release]:
            raise ValueError(f'Kernel release mismatch: {relative}')
        deps = [dep for dep in modinfo(path, 'depends').split(',') if dep]
        visiting.add(key)
        for dep in deps:
            visit(module_key(dep))
        visiting.remove(key)
        ordered[key] = (relative, deps)

    for path in load:
        visit(module_key(path))
    load_paths = [relative for relative, _ in ordered.values()]
    for path in targets:
        visit(module_key(path))

    dest = evidence / f'{group}-modules'
    dest.mkdir()
    with (dest / 'SHA256SUMS').open('w', encoding='ascii', newline='\n') as sums, \
         (evidence / f'{group}-module-dependencies.tsv').open('w', encoding='utf-8', newline='') as report:
        writer = csv.writer(report, delimiter='\t', lineterminator='\n')
        writer.writerow(('module', 'ELF_depends'))
        for relative, deps in ordered.values():
            copy = dest / 'kernel' / relative
            copy.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(out / relative, copy)
            with copy.open('rb') as stream:
                digest = hashlib.file_digest(stream, 'sha256').hexdigest()
            sums.write(f'{digest}  kernel/{relative}\n')
            writer.writerow((f'kernel/{relative}', ','.join(deps)))
    (evidence / f'{group}-modules.load.candidate').write_text(
        ''.join(f'kernel/{relative}\n' for relative in load_paths), encoding='ascii', newline='\n')
    print(f'Collected {len(ordered)} {group} modules, {len(load_paths)} in the candidate load order')


if __name__ == '__main__':
    if len(sys.argv) not in (3, 4):
        raise SystemExit('Usage: collect-system-dlkm.py OUT EVIDENCE [vendor-ipc]')
    out, evidence = map(Path, sys.argv[1:3])
    group = sys.argv[3] if len(sys.argv) == 4 else 'system-dlkm'
    if group not in ('system-dlkm', 'vendor-ipc'):
        raise SystemExit(f'Unknown module group: {group}')
    collect(out, evidence, Path(__file__).with_name(f'{group}-targets.tsv'), group)
