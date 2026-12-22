"""Compare ACK build export CRCs against the Onyx vendor ramdisk inventory."""
import argparse
from collections import defaultdict
import json
from pathlib import Path


def read_kernel_exports(path, *, include_modular=False):
    exports = {}
    versioned_kernel_export = False
    for number, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
        fields = line.split()
        if not fields:
            continue
        if len(fields) not in (4, 5):
            raise ValueError(f'{path}:{number}: expected a Module.symvers record')
        crc, symbol, provider = fields[:3]
        if provider == 'vmlinux' or include_modular:
            if symbol in exports:
                raise ValueError(f'{path}:{number}: duplicate export {symbol}')
            exports[symbol] = int(crc, 16)
            if provider == 'vmlinux' and exports[symbol]:
                versioned_kernel_export = True
    if not versioned_kernel_export:
        raise ValueError(f'{path}: no versioned vmlinux exports found')
    return exports


def compare(inventory, baseline, candidate, *, include_modular=False, strict=False):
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
    scope = 'build' if include_modular else 'kernel'
    if not relevant:
        raise ValueError(f'Vendor inventory has no overlap with ACK {scope} exports')
    print(f'versioned_vendor_symbols={len(users)} overlapping_{scope}_exports={len(relevant)}')
    outside_build = users.keys() - relevant
    missing_provider = outside_build - ramdisk_providers.keys()
    print(f'outside_both_{scope}_export_tables={len(outside_build)} '
          f'with_ramdisk_provider={len(outside_build) - len(missing_provider)}')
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
    if strict:
        for symbol in sorted(missing_provider):
            print(f'NO_PROVIDER {symbol}')
        print(f'inventory_modules={len(inventory)} versioned_imports_without_provider={len(missing_provider)}')
    return int(bool(regressions or (strict and (preexisting or missing_provider))))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inventory', type=Path)
    parser.add_argument('baseline', type=Path)
    parser.add_argument('candidate', type=Path)
    parser.add_argument('--include-modular', action='store_true',
                        help='Also check exports from modules built by ACK')
    parser.add_argument('--strict', action='store_true',
                        help='Also fail on preexisting mismatches or versioned imports without a provider')
    args = parser.parse_args()
    return compare(json.loads(args.inventory.read_text(encoding='utf-8')),
                   read_kernel_exports(args.baseline, include_modular=args.include_modular),
                   read_kernel_exports(args.candidate, include_modular=args.include_modular),
                   include_modular=args.include_modular, strict=args.strict)


if __name__ == '__main__':
    raise SystemExit(main())
