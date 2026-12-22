#!/usr/bin/env bash
set -euxo pipefail

case "${VARIANT:-}:${FEATURE_HMBIRD:-0}:${FEATURE_ONYX_PUBLIC:-0}" in
    bore411-adios4:0:0|bore411-adios4-hmbird:1:0|bore411-adios4-hmbird-public:1:1|bore411-adios4-hmbird-memcomp:1:1) ;;
    *) echo 'Inconsistent BORE/ADIOS4 build variant' >&2; exit 1 ;;
esac
: "${ACK_COMMIT:?Set ACK_COMMIT}"
: "${GKI_ROOT:?Set GKI_ROOT}"
out=${OUT_DIR:-$GKI_ROOT/out}
src=${KERNEL_SRC:-$GKI_ROOT/common}
dist=${DIST_DIR:-dist}
image=$out/arch/arm64/boot/Image
mkdir -p evidence

shopt -s nullglob
packages=("$dist"/AK3_*.zip)
[[ ${#packages[@]} == 1 ]] || { echo 'Expected exactly one AK3 zip' >&2; exit 1; }
version=6.6.163
if [[ -n ${ACK_UPDATE:-} ]]; then version=6.6.165; fi
package="evidence/AK3_GKI_$version-${KERNEL_TAG:-$VARIANT}.zip"
cp -- "${packages[0]}" "$package"
cp -- "$image" evidence/Image
cp -- "$out/.config" evidence/kernel.config
cp -- "$out/include/config/kernel.release" evidence/kernel.release
readelf -h "$out/vmlinux" > evidence/vmlinux-header.txt
grep -Eq 'Machine:[[:space:]]+AArch64' evidence/vmlinux-header.txt
xz -T2 -3 -c "$out/vmlinux" > evidence/vmlinux.xz
symvers_files=()
for symvers in Module.symvers vmlinux.symvers; do
    if [[ -s "$out/$symvers" ]]; then
        cp -- "$out/$symvers" "evidence/$symvers"
        symvers_files+=("$symvers")
    fi
done

[[ $(<"$src/.gki-base-commit") == "$ACK_COMMIT" ]]
grep -Fxq 'CONFIG_SCHED_BORE=y' evidence/kernel.config
grep -Fxq '# CONFIG_MQ_IOSCHED_DEFAULT_ADIOS is not set' evidence/kernel.config
grep -Eq '^bool __read_mostly sched_bore[[:blank:]]+= 1;$' "$src/kernel/sched/fair.c"
grep -Fxq '#define ADIOS_VERSION "4.0.0-rc1"' "$src/block/adios.c"
for config in ARM64 ARM64_4K_PAGES NET_SCH_CAKE EROFS_FS_ZIP_ZSTD ZRAM_WRITEBACK ANDROID_KABI_RESERVE KSU KSU_SUSFS MQ_IOSCHED_ADIOS CRYPTO_LZ4KD TCP_CONG_BBR3; do
    grep -Fx "CONFIG_$config=y" evidence/kernel.config
done
if [[ ${FEATURE_ONYX_PUBLIC:-0} == 1 ]]; then
    [[ $USE_AFDO == 1 ]]
    profile="$src/android/gki/aarch64/afdo/kernel.afdo"
    {
        sha256sum "$profile"
        for unit in init/.main.o.cmd mm/.onyx_policy.o.cmd; do
            grep -Fq -- "-fprofile-sample-use=$profile" "$out/$unit" || {
                echo "Missing AutoFDO compile flag: $unit" >&2
                exit 1
            }
            printf '%s: -fprofile-sample-use=%s\n' "$unit" "$profile"
        done
        grep -Fq -- "--lto-sample-profile=$profile" "$out/.vmlinux.o.cmd" || {
            echo 'Missing ThinLTO sample profile' >&2
            exit 1
        }
        printf 'vmlinux.o: --lto-sample-profile=%s\n' "$profile"
        echo 'onyx_autofdo=PASS'
    } > evidence/onyx-autofdo.txt
    cat evidence/onyx-autofdo.txt
    python3 bore/verify-onyx-public-config.py evidence/kernel.config --image evidence/Image
else
    grep -Fxq 'CONFIG_KSM=y' evidence/kernel.config
fi
python3 - "$package" "${FEATURE_HMBIRD:-0}" "${FEATURE_ONYX_PUBLIC:-0}" "$version" "${MEMCOMP_LAB:-0}" "${KERNEL_TAG:-}" <<'PY'
import gzip
import re
import sys
from pathlib import Path
from zipfile import ZipFile

image = Path('evidence/Image').read_bytes()
release = Path('evidence/kernel.release').read_bytes().strip()
assert image[56:60] == b'ARM\x64', 'Invalid arm64 Image header'
lab = sys.argv[5] == '1'
tag = sys.argv[6]
suffix = ('-' + tag + '-4k').encode() if tag else (b'-android15-8-bore411-adios4-memcomp-4k' if lab else b'-android15-8-bore411-adios4-4k')
assert release == sys.argv[4].encode() + suffix, release
if lab:
    assert b'memcomp: using %s' in image, 'Missing memcomp init'
assert b'Linux version ' + release + b' ' in image, 'Kernel release mismatch'
for marker in (b'sched_bore', b'sched_burst_penalty_scale', b'sched_burst_cache_lifetime', b'4.0.0-rc1'):
    assert marker + b'\0' in image, f'Missing Image marker: {marker!r}'
if sys.argv[2] == '1':
    build_number = b'10' if lab else b'9' if sys.argv[4] == '6.6.165' else b'6' if sys.argv[3] == '1' else b'3'
    assert re.search(rb'Linux version ' + re.escape(release) +
                     rb' \(gki@gki-bore411-adios4-hmbird\) [ -~]+ #' + build_number +
                     rb' SMP [ -~]+\n\0', image), 'Wrong HMBIRD build banner'
    for marker in (b'hmbird_sched', b'scx_enable', b'onyx_hmbird=', b'onyx_hmbird: heartbeat rollback complete\n',
                   b'onyx_hmbird: disable rq switch end\n',
                   b'onyx_hmbird: disable diag queue begin caller_pid=%d helper_pid=%d\n',
                   b'onyx_hmbird: disable diag flush end caller_pid=%d\n',
                   b'onyx_hmbird: disable diag workfn enter origin=%s helper_pid=%d\n',
                   b'onyx_hmbird: disable diag state exchange end old=%d new=%d\n',
                   b'onyx_hmbird: disable diag timer delete sync begin\n',
                   b'onyx_hmbird: disable diag resched cpu=%d end\n',
                   b'onyx_hmbird: disable diag fork write lock end\n',
                   b'onyx_hmbird: disable diag cpuhp reenable end\n'):
        assert marker + b'\0' in image, f'Missing HMBIRD marker: {marker!r}'
if sys.argv[3] == '1':
    if sys.argv[4] == '6.6.165':
        assert b'onyx_hmbird: queue mismatch cpu=' in image, 'Missing HMBIRD queue fix'
    for marker in (b'onyx_hmbird: suspend rollback requested\n',
                   b'onyx_hmbird: suspend deferred; rollback incomplete\n'):
        assert marker + b'\0' in image, f'Missing HMBIRD recovery marker: {marker!r}'
start = image.index(b'IKCFG_ST') + len(b'IKCFG_ST')
end = image.index(b'IKCFG_ED', start)
embedded = gzip.decompress(image[start:end])
config = Path('evidence/kernel.config').read_bytes()
option = re.compile(rb'^(?:CONFIG_[A-Z0-9_]+=.*|# CONFIG_[A-Z0-9_]+ is not set)$', re.M)
assert set(option.findall(embedded)) == set(option.findall(config)), 'Embedded config differs from build config'
with ZipFile(sys.argv[1]) as package:
    assert package.testzip() is None, 'Corrupted AK3 package'
    assert package.read('Image') == image, 'AK3 Image differs from build output'
    for name in ('anykernel.sh', 'tools/magiskboot', 'META-INF/com/google/android/update-binary'):
        assert package.getinfo(name).external_attr >> 16 & 0o111, f'{name} lacks executable permissions'
PY
extra_evidence=()
if [[ ${MEMCOMP_LAB:-0} == 1 ]]; then
    [[ $VARIANT == bore411-adios4-hmbird-memcomp ]]
    grep -Fxq 'CONFIG_MEMCOMP=y' evidence/kernel.config
    grep -Fq -- "-fprofile-sample-use=$profile" "$out/mm/.memcomp.o.cmd"
    extra_evidence+=(memcomp-6.6.165-module.md)
fi
if [[ ${FEATURE_ONYX_PUBLIC:-0} == 1 ]]; then
    extra_evidence+=(onyx-autofdo.txt)
fi
if [[ ${FEATURE_HMBIRD:-0} == 1 ]]; then
    grep -Fxq 'CONFIG_HMBIRD_SCHED=y' evidence/kernel.config
    grep -Fxq 'CONFIG_MODVERSIONS=y' evidence/kernel.config
    if ! python3 onyx-fengchi-check/verify_bore_hmbird_kmi.py evidence/vmlinux.symvers > evidence/onyx-kmi.txt; then
        echo 'Onyx KMI comparison failed. See evidence/onyx-kmi.txt.' >&2
        exit 1
    fi
    extra_evidence+=(onyx-kmi.txt)
fi
{
    if [[ -n ${ACK_UPDATE:-} ]]; then printf 'ACK_UPDATE=%s\n' "$ACK_UPDATE"; fi
    printf 'ACK_COMMIT=%s\n' "$ACK_COMMIT"
    printf 'KSU_REF=%s\nSUSFS_REF=%s\nLZ4K_RAW=%s\nBBR3_PATCH_URL=%s\nADIOS_PATCH_URL=%s\n' \
        "$KSU_REF" "$SUSFS_REF" "$LZ4K_RAW" "$BBR3_PATCH_URL" "$ADIOS_PATCH_URL"
    git -C "$src" log --format='Applied ACK commit or patch: %s'
    printf 'FEATURES=%s\nFEATURE_ADIOS4=%s\nUSE_AFDO=%s\nLOCALVERSION=%s\n' "$FEATURES" "${FEATURE_ADIOS4:-0}" "$USE_AFDO" "$LOCALVERSION"
    if ! compiler="$(grep -E '^#define[[:blank:]]+LINUX_COMPILER[[:blank:]]+' "$out/include/generated/compile.h")"; then
        echo 'compile.h does not contain LINUX_COMPILER' >&2
        exit 1
    fi
    printf '%s\n' "$compiler"
    sha256sum gki-sukisu-ak3-overlay.zip bore/bore-4.1.1-ack-6.6.patch patches/{0001,0002,0083,0084}*.patch
    printf 'REPO_COMMIT=%s\n' "$(git rev-parse HEAD)"
    sha256sum bore/features-adios4-ack.sh bore/build-bore411-adios4.sh bore/integrate-sukisu.sh bore/collect-bore411-adios4.sh bore/source-manifest.py
    if [[ $FEATURES -ge 1 && ${FEATURE_LZ4KD:-1} == 1 ]]; then
        sha256sum bore/lz4kd-module-blacklist-error.patch
    fi
    if [[ $FEATURES == 3 ]]; then
        sha256sum bore/erofs-zstd-6.6.patch
    fi
    if [[ ${FEATURE_ADIOS4:-0} == 1 ]]; then
        sha256sum bore/adios4-ack-6.6.patch
    fi
    if [[ ${FEATURE_HMBIRD:-0} == 1 ]]; then
        printf 'FEATURE_HMBIRD=1\n'
        sha256sum bore/onyx-hmbird-heartbeat-bore411.patch bore/onyx-hmbird-stability.patch \
            bore/onyx-hmbird-disable-diag.patch bore/onyx-hmbird-walt-drain.patch \
             onyx-fengchi-check/{verify_bore_hmbird_kmi.py,compare_vendor_kmi.py,onyx-miport-vendor-kmi.json,bore411-adios4-baseline.symvers.gz}
        if [[ -n ${ACK_UPDATE:-} ]]; then
            sha256sum bore/onyx-6.6.165-kmi.patch
        fi
    fi
    if [[ ${FEATURE_ONYX_PUBLIC:-0} == 1 ]]; then
        printf 'FEATURE_ONYX_PUBLIC=1\n'
        sha256sum bore/onyx-hmbird-recovery.patch
        if [[ -n ${ACK_UPDATE:-} ]]; then
            sha256sum bore/onyx-hmbird-watchdog.patch
        fi
        sha256sum bore/onyx-no-ksm-kabi.patch bore/onyx-erofs-iostat.patch bore/onyx-public-policy.patch bore/verify-onyx-public-config.py
    fi
    if [[ ${MEMCOMP_LAB:-0} == 1 ]]; then
        sha256sum bore/memcomp-6.6-hooks.patch bore/memcomp-6.6-fixes.patch bore/install-memcomp-lab.sh
    fi
    /usr/lib/llvm-18/bin/clang --version
    /usr/lib/llvm-18/bin/ld.lld --version
    pahole --version
} > evidence/provenance.txt
(
    cd evidence
    sha256sum "${package##*/}" Image vmlinux.xz vmlinux-header.txt kernel.config kernel.release build.log provenance.txt common-source.txt "${symvers_files[@]}" "${extra_evidence[@]}" > SHA256SUMS
    sha256sum -c SHA256SUMS
)
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    printf '### %s\n\n' "$VARIANT" >> "$GITHUB_STEP_SUMMARY"
    printf '```\n' >> "$GITHUB_STEP_SUMMARY"
    cat evidence/SHA256SUMS >> "$GITHUB_STEP_SUMMARY"
    printf '```\n' >> "$GITHUB_STEP_SUMMARY"
fi
