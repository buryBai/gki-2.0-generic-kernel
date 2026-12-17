#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Verify the resolved configuration and linked features of the Onyx public AK3 build."""

import argparse
from pathlib import Path


REQUIRED = frozenset({
    'CONFIG_AUTOFDO_CLANG=y',
    'CONFIG_LTO_CLANG_THIN=y',
    'CONFIG_ONYX_PUBLIC_POLICY=y',
    'CONFIG_CPU_FREQ=y',
    'CONFIG_CRYPTO_ZSTD=y',
    'CONFIG_ANDROID_KABI_RESERVE=y',
    'CONFIG_DEBUG_INFO_BTF=y',
    'CONFIG_MODVERSIONS=y',
    'CONFIG_VM_EVENT_COUNTERS=y',
    'CONFIG_XXHASH=y',
    'CONFIG_HMBIRD_SCHED=y',
    'CONFIG_IRQ_WORK=y',
    'CONFIG_PM_SLEEP=y',
    'CONFIG_DAMON=y',
    'CONFIG_DAMON_PADDR=y',
    'CONFIG_DAMON_RECLAIM=y',
    'CONFIG_LRU_GEN=y',
    'CONFIG_LRU_GEN_ENABLED=y',
    'CONFIG_F2FS_IOSTAT=y',
    'CONFIG_ONYX_EROFS_IOSTAT=y',
    'CONFIG_ONYX_KSM_KABI_COMPAT=y',
    'CONFIG_TRANSPARENT_HUGEPAGE=y',
    'CONFIG_TRANSPARENT_HUGEPAGE_MADVISE=y',
    'CONFIG_ZRAM=y',
    'CONFIG_ZRAM_DEF_COMP="lz4kd"',
    'CONFIG_ZRAM_WRITEBACK=y',
    'CONFIG_ZRAM_MULTI_COMP=y',
    '# CONFIG_KSM is not set',
    '# CONFIG_TRANSPARENT_HUGEPAGE_ALWAYS is not set',
    '# CONFIG_ZSWAP is not set',
})
IMAGE_MARKERS = {
    'DAMON reclaim': b'damon_reclaim.enabled\0',
    'frame feedback': b'render_hint\0',
    'background swap compression': b'onyx_kcompressd\0',
    'idle swap recompression': b'onyx_repack\0',
    'F2FS node cache': b'onyx-f2fs-nodes\0',
    'EROFS I/O statistics': (b'submitted_bios %llu\nsubmitted_bytes %llu\n'
                             b'completed_bios %llu\nfailed_bios %llu\n\0'),
}


def verify_config(config):
    options = {}
    for line in config.splitlines():
        if line.startswith('CONFIG_') and '=' in line:
            name = line.split('=', 1)[0]
        elif line.startswith('# CONFIG_') and line.endswith(' is not set'):
            name = line[2:-11]
        else:
            continue
        if name in options:
            raise ValueError(f'Duplicate kernel config entry {name}')
        options[name] = line

    missing = REQUIRED.difference(options.values())
    if missing:
        raise ValueError('Onyx public configuration requires:\n' + '\n'.join(sorted(missing)))


def verify_public_image(image):
    for feature, marker in IMAGE_MARKERS.items():
        if marker not in image:
            raise ValueError(f'Linked Image is missing {feature}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('config', type=Path)
    parser.add_argument('--image', type=Path, help='check the ARM64 Image for feature markers')
    args = parser.parse_args()
    try:
        verify_config(args.config.read_text(encoding='ascii'))
        if args.image is not None:
            verify_public_image(args.image.read_bytes())
    except (ValueError, OSError) as error:
        parser.exit(1, f'{error}\n')
    print('onyx_public_config=PASS')
    if args.image is not None:
        print('onyx_public_image_markers=PASS')


if __name__ == '__main__':
    main()
