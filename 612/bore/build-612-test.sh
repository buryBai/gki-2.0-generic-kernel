#!/usr/bin/env bash
# Standalone Android 16 ACK ARM64 compile test. Run on Linux.
set -euo pipefail
export LC_ALL=C

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ack=105b5745f1d771060aa9fb7f75821f69bb2298fd
variant=${1:?Usage: build-612-test.sh baseline|schedulers|onyx-pinctrl|onyx-ufs-phy|onyx-storage-integrated|qcom-pgtable-alloc|qcom-qsmmu-diag BUILD_DIR}
work_dir=${2:?BUILD_DIR must be a new directory}
case "$variant" in baseline|schedulers|onyx-pinctrl|onyx-ufs-phy|onyx-storage-integrated|qcom-pgtable-alloc|qcom-qsmmu-diag) ;; *) exit 2 ;; esac
mkdir -- "$work_dir"
work_dir=$(cd -- "$work_dir" && pwd)
src=$work_dir/common
out=$work_dir/out
evidence=$work_dir/evidence
mkdir -- "$src" "$out" "$evidence"

# The mirror contains this exact ACK commit. Refuse a different checkout.
git -C "$src" init -q
git -C "$src" remote add origin https://github.com/aosp-mirror/kernel_common.git
git -C "$src" -c protocol.version=2 fetch --depth=1 --no-tags origin "$ack"
git -C "$src" -c core.autocrlf=false checkout --detach FETCH_HEAD
test "$(git -C "$src" rev-parse HEAD)" = "$ack"
{
    printf 'ACK_COMMIT=%s\nVARIANT=%s\n' "$ack" "$variant"
    clang-19 --version
    ld.lld-19 --version
} > "$evidence/source.txt"
cp "$src/build.config.constants" "$evidence/ack-build.config.constants"

patches=()
if [[ $variant == schedulers ]]; then
    patches=("$script_dir/bore-7.0.0-6.12-ack.patch" "$script_dir/adios-3.3.0-6.12-ack.patch")
elif [[ $variant == onyx-* ]]; then
    patches=("$script_dir/../onyx/pinctrl-tuna-6.12.patch")
    if [[ $variant == onyx-ufs-phy || $variant == onyx-storage-integrated ]]; then
        patches+=("$script_dir/../onyx/ufs-phy-niobe-6.12.patch"
                  "$script_dir/../onyx/tcsr-tuna-6.12.patch"
                  "$script_dir/../onyx/rpmh-rsc-apss-6.12.patch"
                  "$script_dir/../onyx/clk-rpmh-tuna-6.12.patch"
                  "$script_dir/../onyx/rpmh-arc-6.12.patch"
                  "$script_dir/../onyx/clk-branch-hw-ctl-6.12.patch"
                  "$script_dir/../onyx/gcc-tuna-6.12.patch"
                  "$script_dir/../onyx/noc-tuna-ufs-6.12.patch"
                  "$script_dir/../onyx/ufs-host-supplies-6.12.patch")
    fi
    if [[ $variant == onyx-storage-integrated ]]; then
        patches+=("$script_dir/../onyx/scm-ice-wrapped-6.12.patch"
                  "$script_dir/../onyx/ice-ufs-host-clock-6.12.patch"
                  "$script_dir/../onyx/ufs-hce-pre-error-6.12.patch"
                  "$script_dir/../onyx/ufs-ice-pre-enable-6.12.patch"
                  "$script_dir/../onyx/ice-hwkm-lifecycle-6.12.patch"
                  "$script_dir/../onyx/ice-hwkm-wrapped-ops-6.12.patch"
                  "$script_dir/../onyx/ufs-wrapped-profile-6.12.patch"
                  "$script_dir/../onyx/ufs-shared-ice-alg3-6.12.patch"
                  "$script_dir/../onyx/remoteproc-tuna-pas-6.12.patch"
                  "$script_dir/../onyx/scm-pas-dma-6.12.patch"
                  "$script_dir/../onyx/mdt-pas-dma-6.12.patch"
                  "$script_dir/../onyx/remoteproc-tuna-modem-6.12.patch")
    fi
fi
for patch in "${patches[@]}"; do
    git -C "$src" apply --check --whitespace=error-all "$patch"
    git -C "$src" apply --whitespace=error-all "$patch"
    sha256sum "$patch" >> "$evidence/source.txt"
done

gki_make=(make -C "$src" O="$out" ARCH=arm64 LLVM=-19 LOCALVERSION=)
config=("$src/scripts/config" --file "$out/.config")
"${gki_make[@]}" gki_defconfig
# Use C Binder and skip BTF generation for this compile test.
# Keep DWARF and module versioning settings from gki_defconfig.
"${config[@]}" --disable DEBUG_INFO_BTF --disable DEBUG_INFO_BTF_MODULES \
    --disable RUST --disable ANDROID_BINDER_IPC_RUST \
    --enable ANDROID_BINDER_IPC --enable ANDROID_BINDERFS \
    --disable AUTOFDO_CLANG --disable PROPELLER_CLANG \
    --disable LOCALVERSION_AUTO --set-str LOCALVERSION "-android16-6-ci-$variant" \
    --enable IKCONFIG --enable IKCONFIG_PROC
if [[ $variant == schedulers ]]; then
    "${config[@]}" --enable SCHED_BORE --enable MQ_IOSCHED_ADIOS \
        --disable MQ_IOSCHED_DEFAULT_ADIOS
elif [[ $variant == onyx-* ]]; then
    "${config[@]}" --enable ARCH_QCOM --enable PINCTRL_MSM --module PINCTRL_TUNA
fi
if [[ $variant == onyx-ufs-phy || $variant == onyx-storage-integrated ]]; then
    # Use the native ARM64 Qualcomm dependencies and preserve module CRCs.
    "${config[@]}" --enable OF --enable COMMON_CLK --disable COMPILE_TEST \
        --module PHY_QCOM_QMP --module PHY_QCOM_QMP_UFS \
        --module COMMON_CLK_QCOM --module QCOM_CLK_RPMH --module SM_TCSRCC_TUNA --module SM_GCC_TUNA \
        --enable INTERCONNECT --module INTERCONNECT_QCOM --module INTERCONNECT_QCOM_TUNA_UFS \
        --enable REGULATOR --enable QCOM_COMMAND_DB --enable QCOM_RPMH \
        --enable SCSI_UFSHCD --enable SCSI_UFSHCD_PLATFORM --module SCSI_UFS_QCOM \
        --module REGULATOR_QCOM_RPMH_ONYX_ARC --module REGULATOR_QCOM_ONYX_UFS_GDSC
fi
if [[ $variant == qcom-pgtable-alloc || $variant == qcom-qsmmu-diag ]]; then
    # PINCTRL_MSM selects the hidden QCOM_SCM symbol as built-in.
    "${config[@]}" --enable ARCH_QCOM --enable PINCTRL_MSM
fi
if [[ $variant == qcom-qsmmu-diag || $variant == onyx-storage-integrated ]]; then
    "${config[@]}" --enable ARCH_QCOM --enable IOMMU_SUPPORT --module ARM_SMMU \
        --enable ARM_SMMU_DISABLE_BYPASS_BY_DEFAULT
fi
if [[ $variant == onyx-storage-integrated ]]; then
    "${config[@]}" --disable QCOM_TZMEM_MODE_GENERIC --enable QCOM_TZMEM_MODE_SHMBRIDGE \
        --enable BLK_INLINE_ENCRYPTION --enable SCSI_UFS_CRYPTO \
        --enable SPMI --enable HWSPINLOCK \
        --module SPMI_MSM_PMIC_ARB --module MFD_SPMI_PMIC --module QCOM_PDC \
        --module HWSPINLOCK_QCOM --module QCOM_SMEM \
        --enable MAILBOX --enable REMOTEPROC --enable CMA --enable DMA_CMA \
        --module RPMSG_QCOM_GLINK_SMEM --module RPMSG_QCOM_SMD \
        --module QCOM_Q6V5_PAS --module QCOM_SYSMON --module QCOM_PMIC_GLINK \
        --module QRTR --module QRTR_SMD --module QRTR_TUN --module MHI_BUS --module QRTR_MHI
fi
"${gki_make[@]}" olddefconfig
cp "$out/.config" "$evidence/kernel.config"
if grep -Eq '^CONFIG_DEBUG_INFO_BTF(_MODULES)?=y$' "$out/.config"; then
    printf '%s\n' 'BTF must be disabled for this compile test' >&2
    exit 1
fi
require_config() {
    local match_mode=$1 expected=$2 actual symbol
    if grep "$match_mode" -- "$expected" "$out/.config"; then
        return 0
    fi
    [[ $expected =~ (CONFIG_[A-Z0-9_]+) ]]
    symbol=${BASH_REMATCH[1]}
    actual=$(grep -E "^($symbol=|# $symbol is not set$)" "$out/.config" || true)
    printf '[config][%s] expected %s, got %s\n' \
        "$variant" "$expected" "${actual:-<absent>}" >&2
    return 1
}
for option in ARM64_4K_PAGES ANDROID_BINDER_IPC IKCONFIG_PROC; do
    require_config -Fx "CONFIG_$option=y"
done
if [[ $variant == schedulers ]]; then
    require_config -Fx 'CONFIG_SCHED_BORE=y'
    require_config -Fx 'CONFIG_MQ_IOSCHED_ADIOS=y'
    require_config -Fx '# CONFIG_MQ_IOSCHED_DEFAULT_ADIOS is not set'
elif [[ $variant == onyx-* ]]; then
    require_config -Fx 'CONFIG_PINCTRL_MSM=y'
    require_config -Fx 'CONFIG_PINCTRL_TUNA=m'
    require_config -Fx 'CONFIG_MODVERSIONS=y'
fi
if [[ $variant == onyx-ufs-phy || $variant == onyx-storage-integrated ]]; then
    require_config -Fx '# CONFIG_COMPILE_TEST is not set'
    for option in ARCH_QCOM OF COMMON_CLK GENERIC_PHY; do
        require_config -Fx "CONFIG_$option=y"
    done
    require_config -Fx 'CONFIG_PHY_QCOM_QMP=m'
    require_config -Fx 'CONFIG_PHY_QCOM_QMP_UFS=m'
    require_config -Ex 'CONFIG_COMMON_CLK_QCOM=(y|m)'
    require_config -Fx 'CONFIG_SM_TCSRCC_TUNA=m'
    require_config -Fx 'CONFIG_SM_GCC_TUNA=m'
    require_config -Fx 'CONFIG_INTERCONNECT_QCOM_TUNA_UFS=m'
    require_config -Fx 'CONFIG_REGULATOR_QCOM_RPMH_ONYX_ARC=m'
    require_config -Fx 'CONFIG_REGULATOR_QCOM_ONYX_UFS_GDSC=m'
    require_config -Fx 'CONFIG_REGULATOR_PROXY_CONSUMER=m'
    require_config -Fx 'CONFIG_QCOM_RPMH=y'
    require_config -Fx 'CONFIG_QCOM_CLK_RPMH=m'
    require_config -Fx 'CONFIG_SCSI_UFS_QCOM=m'
fi

build_targets=(Image)
if [[ $variant == onyx-* || $variant == qcom-pgtable-alloc || $variant == qcom-qsmmu-diag ]]; then
    build_targets+=(modules)
fi
if [[ $variant == qcom-pgtable-alloc || $variant == qcom-qsmmu-diag ]]; then
    require_config -Fx 'CONFIG_QCOM_SCM=y'
    require_config -Fx 'CONFIG_MODVERSIONS=y'
fi
if [[ $variant == qcom-qsmmu-diag || $variant == onyx-storage-integrated ]]; then
    require_config -Fx 'CONFIG_ARM_SMMU=m'
    require_config -Fx 'CONFIG_QCOM_SCM=y'
fi
if [[ $variant == onyx-storage-integrated ]]; then
    require_config -Fx 'CONFIG_QCOM_TZMEM_MODE_SHMBRIDGE=y'
    require_config -Fx 'CONFIG_BLK_INLINE_ENCRYPTION=y'
    require_config -Fx 'CONFIG_SCSI_UFS_CRYPTO=y'
    for option in SPMI HWSPINLOCK CMA DMA_CMA; do
        require_config -Fx "CONFIG_$option=y"
    done
    for option in SPMI_MSM_PMIC_ARB MFD_SPMI_PMIC QCOM_PDC HWSPINLOCK_QCOM QCOM_SMEM; do
        require_config -Fx "CONFIG_$option=m"
    done
    for option in RPMSG_QCOM_GLINK RPMSG_QCOM_GLINK_SMEM RPMSG_QCOM_SMD \
        QCOM_RPROC_COMMON QCOM_Q6V5_COMMON QCOM_Q6V5_PAS QCOM_SYSMON \
        QCOM_PDR_HELPERS QCOM_QMI_HELPERS QRTR_SMD QRTR_TUN QRTR_MHI; do
        require_config -Fx "CONFIG_$option=m"
    done
fi
"${gki_make[@]}" -j"${JOBS:-4}" "${build_targets[@]}"
if [[ $variant == onyx-storage-integrated ]]; then
    for symbol in qcom_scm_ice_wrapped_available qcom_scm_ice_set_wrapped_key \
        qcom_scm_ice_clear_wrapped_key qcom_scm_ice_derive_sw_secret; do
        awk -v symbol="$symbol" '$2 == symbol && $3 == "vmlinux" && $4 == "EXPORT_SYMBOL_GPL" {
            print; found = 1
        } END { exit !found }' "$out/Module.symvers" || {
            printf 'Missing built-in GPL export: %s\n' "$symbol" >&2
            exit 1
        }
    done > "$evidence/scm-ice-wrapped-exports.txt"
fi
if [[ $variant == qcom-pgtable-alloc ]]; then
    bash "$script_dir/../onyx/check-qcom-pgtable-build.sh" "$src" "$out" "$evidence"
elif [[ $variant == qcom-qsmmu-diag || $variant == onyx-storage-integrated ]]; then
    bash "$script_dir/../onyx/check-qsmmuv500-build.sh" "$src" "$out" "$evidence"
fi
release=$(<"$out/include/config/kernel.release")
test "$release" = "6.12.52-android16-6-ci-$variant"
image=$out/arch/arm64/boot/Image
python3 - "$image" <<'PY'
from pathlib import Path
import sys

with Path(sys.argv[1]).open('rb') as image:
    header = image.read(64)
if len(header) != 64 or header[56:60] != b'ARM\x64':
    raise SystemExit('Invalid ARM64 Image magic')
PY
if [[ $variant == schedulers ]]; then
    awk '$3 == "sched_bore" { found = 1 } END { exit !found }' "$out/System.map"
    awk '$3 == "adios_init" || $3 ~ /^adios_init\./ { found = 1 } END { exit !found }' "$out/System.map"
fi
"$src/scripts/extract-ikconfig" "$image" > "$evidence/image.config"
cmp "$evidence/kernel.config" "$evidence/image.config"
printf '%s\n' "$release" > "$evidence/kernel.release"
cp "$image" "$evidence/Image"
hash_files=(Image kernel.config)
collect_module_evidence() {
    local module=$1 label=$2 alias=$3 vermagic
    test -s "$module"
    llvm-readelf-19 -h "$module" > "$evidence/$label-elf.txt"
    grep -Eq 'Machine:[[:space:]]+AArch64$' "$evidence/$label-elf.txt"
    modinfo -F alias "$module" > "$evidence/$label-aliases.txt"
    grep -Fx "$alias" "$evidence/$label-aliases.txt"
    vermagic=$(modinfo -F vermagic "$module")
    test "${vermagic%% *}" = "$release"
    modinfo "$module" > "$evidence/$label-modinfo.txt"
    cp "$module" "$evidence/"
    hash_files+=("${module##*/}")
}
if [[ $variant == onyx-* ]]; then
    collect_module_evidence "$out/drivers/pinctrl/qcom/pinctrl-tuna.ko" tuna \
        'of:N*T*Cqcom,tuna-tlmmC*'
fi
if [[ $variant == onyx-ufs-phy || $variant == onyx-storage-integrated ]]; then
    awk '$3 ~ /^rpmh_onyx_unregister_drv_device(\.|$)/ { print; found = 1 } END { exit !found }' \
        "$out/System.map" > "$evidence/rpmh-apss-symbol.txt"
    collect_module_evidence "$out/drivers/ufs/host/ufs-qcom.ko" ufs-host \
        'of:N*T*Cqcom,ufshcC*'
    llvm-readelf-19 -sW "$evidence/ufs-qcom.ko" > "$evidence/ufs-host-symbols.txt"
    awk '$NF ~ /^ufs_qcom_disable_extra_supply(\.|$)/ { print; found = 1 } END { exit !found }' \
        "$evidence/ufs-host-symbols.txt" > "$evidence/ufs-host-supply-symbol.txt"
    collect_module_evidence "$out/drivers/phy/qualcomm/phy-qcom-qmp-ufs.ko" niobe \
        'of:N*T*Cqcom,ufs-phy-qmp-v4-niobeC*'
    awk '$2 == "clk_branch2_hw_ctl_ops" && $4 == "EXPORT_SYMBOL_GPL" { print; found = 1 } END { exit !found }' \
        "$out/Module.symvers" > "$evidence/ufs-hw-ctl-symbol.txt"
    collect_module_evidence "$out/drivers/clk/qcom/clk-rpmh.ko" rpmh-tuna-clock \
        'of:N*T*Cqcom,tuna-rpmh-clkC*'
    collect_module_evidence "$out/drivers/clk/qcom/tcsrcc-tuna.ko" tcsr-tuna \
        'of:N*T*Cqcom,tuna-tcsrccC*'
    collect_module_evidence "$out/drivers/clk/qcom/gcc-tuna.ko" gcc-tuna \
        'of:N*T*Cqcom,tuna-gccC*'
    collect_module_evidence "$out/drivers/interconnect/qcom/qnoc-tuna-ufs.ko" noc-tuna-ufs \
        'of:N*T*Cqcom,tuna-aggre1_nocC*'
    for fabric in system_noc gem_noc mc_virt cnoc_main cnoc_cfg; do
        grep -Fx "of:N*T*Cqcom,tuna-${fabric}C*" "$evidence/noc-tuna-ufs-aliases.txt"
    done
    collect_module_evidence "$out/drivers/regulator/onyx-rpmh-arc.ko" rpmh-arc \
        'of:N*T*Cqcom,rpmh-arc-regulatorC*'
    grep -Fx 'of:N*T*Cqcom,rpmh-vrm-regulatorC*' "$evidence/rpmh-arc-aliases.txt"
    if grep -Eq '^of:.*Cqcom,rpmh-(xob|pbs)-regulator' "$evidence/rpmh-arc-aliases.txt"; then
        echo 'Unexpected XOB/PBS support in Onyx ARC/VRM compile candidate' >&2
        exit 1
    fi
    collect_module_evidence "$out/drivers/regulator/onyx-ufs-gdsc.ko" ufs-gdsc \
        'of:N*T*Cqcom,gdscC*'
    proxy=$out/drivers/regulator/proxy-consumer.ko
    test -s "$proxy"
    proxy_vermagic=$(modinfo -F vermagic "$proxy")
    test "${proxy_vermagic%% *}" = "$release"
    cp "$proxy" "$evidence/"
    hash_files+=(proxy-consumer.ko)
fi
if [[ $variant == onyx-storage-integrated ]]; then
    python3 "$script_dir/../onyx/collect-storage-modules.py" "$out" "$evidence"
    python3 "$script_dir/../onyx/collect-system-dlkm.py" "$out" "$evidence"
    hash_files+=(system-dlkm-module-dependencies.tsv system-dlkm-modules.load.candidate system-dlkm-modules/SHA256SUMS)
    python3 "$script_dir/../onyx/collect-system-dlkm.py" "$out" "$evidence" vendor-ipc
    hash_files+=(vendor-ipc-module-dependencies.tsv vendor-ipc-modules.load.candidate vendor-ipc-modules/SHA256SUMS)
    pas_module=$evidence/vendor-ipc-modules/kernel/drivers/remoteproc/qcom_q6v5_pas.ko
    if [[ ! -s $pas_module ]]; then
        printf 'Collected Tuna PAS module missing: %s\n' "$pas_module" >&2
        exit 1
    fi
    modinfo -F alias "$pas_module" > "$evidence/tuna-pas-aliases.txt"
    for subsystem in adsp cdsp modem wpss; do
        alias="of:N*T*Cqcom,tuna-$subsystem-pasC*"
        if ! grep -Fx -- "$alias" "$evidence/tuna-pas-aliases.txt"; then
            printf 'Missing Tuna PAS alias: %s\n' "$alias" >&2
            exit 1
        fi
    done
    hash_files+=(tuna-pas-aliases.txt)
    llvm-readelf-19 -sW "$pas_module" > "$evidence/tuna-pas-symbols.txt"
    mdt_provider=vmlinux
    if grep -Fxq 'CONFIG_QCOM_MDT_LOADER=m' "$out/.config"; then
        mdt_provider=drivers/soc/qcom/mdt_loader
    fi
    for symbol in qcom_mdt_pas_init_dma qcom_scm_pas_metadata_release_dma qcom_scm_pas_init_image_dma; do
        provider=vmlinux
        case $symbol in
            qcom_mdt_pas_init_dma) provider=$mdt_provider ;;
        esac
        # The SCM init API is imported by the MDT loader, not by the PAS driver.
        if [[ $symbol != qcom_scm_pas_init_image_dma ]]; then
            awk -v symbol="$symbol" '$7 == "UND" && $8 == symbol { print; found = 1 }
                END { exit !found }' "$evidence/tuna-pas-symbols.txt" || {
                printf 'Missing Tuna PAS module import: %s\n' "$symbol" >&2
                exit 1
            }
        fi
        awk -v symbol="$symbol" -v provider="$provider" '
            $2 == symbol && $3 == provider && $4 == "EXPORT_SYMBOL_GPL" { print; found = 1 }
            END { exit !found }' "$out/Module.symvers" || {
            printf 'Missing Tuna PAS GPL export: %s (%s)\n' "$symbol" "$provider" >&2
            exit 1
        }
    done > "$evidence/tuna-pas-dma-linkage.txt"
    hash_files+=(tuna-pas-symbols.txt tuna-pas-dma-linkage.txt)
    for symbol in qcom_ice_wrapped_supported qcom_ice_program_wrapped_key \
                  qcom_ice_evict_wrapped_key qcom_ice_derive_sw_secret; do
        awk -v symbol="$symbol" '
            $7 == "UND" && $8 == symbol { print; found = 1 }
            END { exit !found }
        ' "$evidence/ufs-host-symbols.txt" || {
            printf 'Missing UFS host import: %s\n' "$symbol" >&2
            exit 1
        }
        awk -v symbol="$symbol" '
            $2 == symbol && $3 ~ /(^|\/)qcom_ice$/ && $4 == "EXPORT_SYMBOL_GPL" {
                print; found = 1
            }
            END { exit !found }
        ' "$out/Module.symvers" || {
            printf 'Missing qcom_ice GPL export: %s\n' "$symbol" >&2
            exit 1
        }
    done > "$evidence/ufs-wrapped-ice-linkage.txt"
    hash_files+=(ufs-wrapped-ice-linkage.txt)
    bash "$script_dir/../onyx/check-qti-pmic-glink-build.sh" \
        "$src" "$out" "$work_dir/qti-pmic-glink" "$evidence" "$release"
    hash_files+=(qti-pmic-glink-kbuild.log qti-pmic-glink-elf.txt qti-pmic-glink-aliases.txt
                 qti-pmic-glink-exports.txt pmic-glink-compile-test/qti_pmic_glink.ko)
fi
(cd "$evidence" && sha256sum "${hash_files[@]}" > SHA256SUMS)
