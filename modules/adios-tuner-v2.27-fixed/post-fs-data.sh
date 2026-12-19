#!/system/bin/sh
MODDIR=${0%/*}

# Preserve the previous kernel's pstore records before Android services start.
sh "$MODDIR/capture-previous-boot.sh" >/dev/null 2>&1 || :
exit 0

