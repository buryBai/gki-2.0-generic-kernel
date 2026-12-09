#!/usr/bin/env bash
# Run against two linked ARM64 vmlinux files with BTF or DWARF type information.
set -euo pipefail

if [[ $# != 3 || ! -r "$1" || ! -r "$2" ]]; then
    echo 'Usage: bash compare_sched_layout.sh BASELINE_VMLINUX CANDIDATE_VMLINUX OUTPUT_DIR' >&2
    exit 2
fi
command -v pahole >/dev/null || { echo 'Install pahole (dwarves).' >&2; exit 2; }
export LC_ALL=C
mkdir -p -- "$3"
for mode in baseline candidate; do
    image=$1
    if [[ "$mode" == candidate ]]; then
        image=$2
    fi
    for type in task_struct rq sched_entity sched_class; do
        report="$3/$mode-$type.txt"
        pahole -C "$type" -- "$image" > "$report"
        if [[ ! -s "$report" ]]; then
            echo "No $type layout found in $image" >&2
            exit 2
        fi
    done
done

status=0
: > "$3/sched-layout.diff"
for type in task_struct rq sched_entity sched_class; do
    if diff -u --label "baseline/$type" --label "candidate/$type" \
        -- "$3/baseline-$type.txt" "$3/candidate-$type.txt" >> "$3/sched-layout.diff"; then
        continue
    else
        result=$?
        if (( result > 1 )); then
            exit "$result"
        fi
        status=1
    fi
done
printf 'Layout report: %s/sched-layout.diff\n' "$3"
exit "$status"
