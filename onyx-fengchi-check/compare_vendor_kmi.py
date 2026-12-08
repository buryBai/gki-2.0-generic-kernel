"""Compare ACK kernel export CRCs against the Onyx vendor ramdisk inventory."""
import argparse
from collections import defaultdict
import json
from pathlib import Path


def read_kernel_exports(path):
    exports = {}
    for number, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
        fields = line.split()
        if not fields:
            continue
        if len(fields) not in (4, 5):
            raise ValueError(f'{path}:{number}: expected a Module.symvers record')
        crc, symbol, provider = fields[:3]
        if provider == 'vmlinux':
            if symbol in exports:
                raise ValueError(f'{path}:{number}: duplicate kernel export {symbol}')
            exports[symbol] = int(crc, 16)
    if not exports or not any(exports.values()):
        raise ValueError(f'{path}: no versioned vmlinux exports found')
    return exports


def compare(inventory, baseline, candidate):
    users = defaultdict(dict)
    ramdisk_providers = defaultdict(list)
    for path, module in inventory.items():
        for symbol, crc in module['versions'].items():
            users[symbol][path] = int(crc, 16)
        for symbol in module['exports']:
            ramdisk_providers[symbol].append(path)
    if not users:
        raise ValueError('Vendor inventory contains no versioned imports')

    relevant = users.keys() & (baseline.keys() | candidate.keys())
    if not relevant:
        raise ValueError('Vendor inventory has no overlap with ACK kernel exports')
    print(f'versioned_vendor_symbols={len(users)} overlapping_kernel_exports={len(relevant)}')
    print(f'outside_both_kernel_export_tables={len(users) - len(relevant)} '
          f'with_ramdisk_provider={sum(symbol in ramdisk_providers for symbol in users.keys() - relevant)}')
    regressions = preexisting = 0
    for symbol in sorted(relevant):
        before = baseline.get(symbol)
        after = candidate.get(symbol)
        for module, expected in sorted(users[symbol].items()):
            if after == expected:
                continue
            if before == expected:
                status = 'REGRESSION'
                regressions += 1
            elif before == after:
                status = 'PREEXISTING'
                preexisting += 1
            else:
                status = 'CHANGED_MISMATCH'
                regressions += 1
            before_text = 'absent' if before is None else f'{before:#010x}'
            after_text = 'absent' if after is None else f'{after:#010x}'
            print(f'{status} {symbol} stock={expected:#010x} base={before_text} '
                  f'candidate={after_text} module={module}')
    print(f'regressions_or_changed_mismatches={regressions} preexisting_mismatches={preexisting}')
    return 1 if regressions else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inventory', type=Path)
    parser.add_argument('baseline', type=Path)
    parser.add_argument('candidate', type=Path)
    args = parser.parse_args()
    return compare(json.loads(args.inventory.read_text(encoding='utf-8')),
                   read_kernel_exports(args.baseline), read_kernel_exports(args.candidate))


if __name__ == '__main__':
    raise SystemExit(main())
