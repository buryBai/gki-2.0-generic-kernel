### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers
##
## GKI 2.0 kernel-only installer
## Kernel: GKI 6.6.158 (android15-6.6 / KMI 8 / 4K) + SukiSU-Nova built-in
##
## 结构参照 Wild Kernels 的 AK3 安装器（已在 Redmi Turbo 4 Pro / GKI 6.6 实机验证可刷）：
##   - 只换 boot 里的 kernel，保留原厂 ramdisk / dtb / vendor_boot
##   - A/B 设备自动跟随当前 slot
##   - init_boot 机型走 flash_boot；boot 自带 ramdisk 的机型走 unpack_ramdisk + write_boot

### AnyKernel setup
# global properties
properties() { '
kernel.string=GKI 6.6.158 android15-6.6 (KMI 8, 4K) + SukiSU-Nova
do.devicecheck=0
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
do.check_boot_version=0
device.name1=
device.name2=
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
keycheck.timeout=10
'; } # end properties


### AnyKernel install
## boot shell variables
block=boot
is_slot_device=auto
ramdisk_compression=auto
patch_vbmeta_flag=auto
no_magisk_check=1

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh

# --- GKI 检查 ---------------------------------------------------------------
kernel_version=$(cat /proc/version | awk -F '-' '{print $1}' | awk '{print $3}')
case $kernel_version in
    5.10*) gki_supported=true ;;
    5.15*) gki_supported=true ;;
    6.1*)  gki_supported=true ;;
    6.6*)  gki_supported=true ;;
    6.12*) gki_supported=true ;;
    *)     gki_supported=false ;;
esac

ui_print " " "  -> GKI supported: $gki_supported (target: 6.6 / android15-6.6 / KMI 8 / 4K)"
$gki_supported || abort "  -> Non-GKI device, abort."

# --- 刷入 -------------------------------------------------------------------
# split_boot：解包 boot 但不解 ramdisk；flash_boot：只替换 kernel 后回写
split_boot

if [ -f "$SPLITIMG/ramdisk.cpio" ]; then
    unpack_ramdisk
    write_boot
else
    flash_boot
fi
## end boot install
