#!/usr/bin/env python3
"""Check the combined kernel against the shipped BORE 4.1.1 / ADIOS4 build."""

import argparse
import gzip
import hashlib
import json
from pathlib import Path

from compare_vendor_kmi import compare


INPUTS = Path(__file__).resolve().parent
BASELINE_RUN = '47064892900'
BASELINE_SHA256 = 'cc6c3ecc8ddb38137a4d9217aae41d3fe9fa5c5ee090a673ffeeebfce22df95e'
INVENTORY_SHA256 = 'a922f41122c775829861d2363497a3767e1c18c3f788a8b1d994a44ee7b3349f'


def check_digest(data, expected, label):
    actual = hashlib.sha256(data).hexdigest()
    print(f'{label}_sha256={actual}')
    if actual != expected:
        raise ValueError(f'Unexpected {label} checksum')


def parse_exports(data, label):
    exports = {}
    for number, line in enumerate(data.decode('ascii').splitlines(), 1):
        fields = line.split()
        if len(fields) not in (4, 5):
            raise ValueError(f'{label}:{number}: malformed vmlinux.symvers record')
        crc, symbol, provider, kind, *namespace = fields
        if provider != 'vmlinux' or not kind.startswith('EXPORT_SYMBOL'):
            raise ValueError(f'{label}:{number}: expected a vmlinux export')
        if symbol in exports:
            raise ValueError(f'{label}:{number}: duplicate export {symbol}')
        exports[symbol] = (int(crc, 16), kind, tuple(namespace))
    if not any(crc for crc, _, _ in exports.values()):
        raise ValueError(f'{label}: no versioned vmlinux exports found')
    return exports


def verify(candidate_path):
    print(f'baseline_actions_run={BASELINE_RUN}')
    baseline_data = gzip.decompress((INPUTS / 'bore411-adios4-baseline.symvers.gz').read_bytes())
    check_digest(baseline_data, BASELINE_SHA256, 'baseline_vmlinux_symvers')
    inventory_data = (INPUTS / 'onyx-miport-vendor-kmi.json').read_bytes()
    check_digest(inventory_data, INVENTORY_SHA256, 'xmiport_vendor_inventory')
    inventory = json.loads(inventory_data)
    candidate_data = candidate_path.read_bytes()
    print(f'candidate_vmlinux_symvers_sha256={hashlib.sha256(candidate_data).hexdigest()}')

    baseline = parse_exports(baseline_data, 'original AK3')
    candidate = parse_exports(candidate_data, str(candidate_path))
    dropped = baseline.keys() - candidate.keys()
    added = candidate.keys() - baseline.keys()
    changed = {symbol for symbol in baseline.keys() & candidate.keys() if baseline[symbol] != candidate[symbol]}
    print(f'original_ak3_exports={len(baseline)} candidate_exports={len(candidate)}')
    for symbol in sorted(dropped):
        print(f'EXPORT_REMOVED {symbol}')
    for symbol in sorted(changed):
        print(f'EXPORT_CHANGED {symbol} base={baseline[symbol]} candidate={candidate[symbol]}')
    for symbol in sorted(added):
        print(f'EXPORT_ADDED {symbol}')
    print(f'removed_exports={len(dropped)} changed_exports={len(changed)} added_exports={len(added)}')

    vendor_imports = {symbol for module in inventory.values() for symbol in module['versions']}
    vendor_exports = {symbol for module in inventory.values() for symbol in module['exports']}
    missing = vendor_imports - candidate.keys() - vendor_exports
    shadowed = added & vendor_exports
    unreferenced_changes = (dropped | changed | added) - vendor_imports - vendor_exports
    print(f'unreferenced_kernel_export_changes={len(unreferenced_changes)}')
    for symbol in sorted(missing):
        print(f'NO_PROVIDER {symbol}')
    for symbol in sorted(shadowed):
        print(f'RAMDISK_EXPORT_CONFLICT {symbol}')
    print(f'inventory_modules={len(inventory)} versioned_imports_without_provider={len(missing)} '
          f'new_ramdisk_export_conflicts={len(shadowed)}')

    baseline_crc = {symbol: record[0] for symbol, record in baseline.items()}
    candidate_crc = {symbol: record[0] for symbol, record in candidate.items()}
    print('Comparing X-MiPort vendor CRCs against the original BORE 4.1.1 / ADIOS4 build.')
    vendor_status = compare(inventory, baseline_crc, candidate_crc)
    failed = bool(missing or shadowed or vendor_status)
    print(f'ak3_kmi_regression_check={"FAIL" if failed else "PASS"}')
    return int(failed)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('candidate', type=Path, help='vmlinux.symvers from the combined build')
    args = cli.parse_args()
    try:
        return verify(args.candidate)
    except (ValueError, OSError) as error:
        print(f'ERROR: {error}')
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
