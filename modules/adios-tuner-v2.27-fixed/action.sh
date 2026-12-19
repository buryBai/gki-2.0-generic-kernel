#!/system/bin/sh
# Magisk can run the module action directly from its module list.
MODDIR=${0%/*}
output=$(sh "$MODDIR/diagnostics.sh") || exit $?
printf '诊断报告已保存到 %s\n' "${output#report_path=}"

