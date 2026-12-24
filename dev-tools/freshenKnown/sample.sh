#!/usr/bin/env bash
#
# sample.sh: collect the raw logs and traces freshenKnown reads (see README.md).
#
# Run it on a machine with a mainnet archive node and chifra, inside tmux (it takes hours):
#
#     tmux new -s sample
#     ./sample.sh <head-block> [out-folder]
#
# It samples two sets of blocks, merged and with duplicates removed:
#   - all of history: every 2,000th block from 2,000 to <head-block>   (about 13,000 blocks),
#     skipping the fall 2016 attack blocks 2,283,416 to 2,718,436
#   - the last two years: every 400th block over the last 5,200,000     (about 13,000 blocks)
#
# For each batch of blocks it asks chifra for the logs and the traces, keeps only the columns
# the tool needs, and appends them to <out-folder>/logs.tsv and <out-folder>/traces.tsv. After
# every batch it prints a progress line: blocks done, percent, rate, and time left.
#
# It can be stopped and restarted: blocks already done (listed in <out-folder>/done.txt) are
# skipped. Batches where chifra failed are listed in <out-folder>/failed.txt.
#
# Output columns (the order main.go reads):
#   logs.tsv:   block, address, topic0, indexed-topic count, data length
#   traces.tsv: block, txIndex, error, callType, to, input[:10], input length, output[:138], output length

set -u

HEAD_BLOCK=${1:-}
OUT=${2:-./sample-out}
BATCH=${BATCH:-25}
RECENT_SPAN=5200000

if [ -z "$HEAD_BLOCK" ]; then
    echo "usage: $0 <head-block> [out-folder]"
    echo "  <head-block> is the latest block to sample, for example the current chain head"
    exit 1
fi

mkdir -p "$OUT"
touch "$OUT/done.txt" "$OUT/failed.txt" "$OUT/logs.tsv" "$OUT/traces.tsv"

# The block list: both sets, merged, duplicates removed, minus blocks already done
RECENT_START=$(( HEAD_BLOCK - RECENT_SPAN ))
RECENT_START=$(( RECENT_START - RECENT_START % 400 + 400 ))
# Blocks of the fall 2016 denial-of-service attack are skipped: tracing them takes minutes per
# block, and the attack's junk calls say nothing about which ABIs matter. These are chifra's
# numbers (ddosFirstBlock and ddosLastBlock in chifra/pkg/types/trace_ddos.go); keep them equal.
DDOS_FIRST=2283416
DDOS_LAST=2718436
{ seq -f %.0f 2000 2000 "$HEAD_BLOCK"; seq -f %.0f "$RECENT_START" 400 "$HEAD_BLOCK"; } |
    awk -v a=$DDOS_FIRST -v b=$DDOS_LAST '$1 < a || $1 > b' | sort -n -u > "$OUT/all.txt"
sort -n -u "$OUT/done.txt" > "$OUT/done.sorted"
comm -23 <(sort "$OUT/all.txt") <(sort "$OUT/done.sorted") | sort -n > "$OUT/todo.txt"
rm -f "$OUT/done.sorted"

TOTAL=$(wc -l < "$OUT/all.txt" | tr -d ' ')
DONE=$(sort -u "$OUT/done.txt" | wc -l | tr -d ' ')
TODO=$(wc -l < "$OUT/todo.txt" | tr -d ' ')

echo "Sampling $TOTAL blocks up to $HEAD_BLOCK (history every 2,000; since $RECENT_START every 400)"
echo "Already done: $DONE. To do: $TODO. Batch size: $BATCH. Output: $OUT"
echo

START=$(date +%s)
DONE_THIS_RUN=0

fmt_secs() {
    local s=$1
    printf "%dh%02dm%02ds" $(( s / 3600 )) $(( s % 3600 / 60 )) $(( s % 60 ))
}

while read -r -a BLOCKS; do
    [ ${#BLOCKS[@]} -eq 0 ] && continue
    IDS="${BLOCKS[*]}"
    OK=1

    if chifra blocks $IDS --logs --fmt txt --no_header > "$OUT/batch_logs.txt" 2> "$OUT/batch_err.txt"; then
        awk -F'\t' 'BEGIN { OFS = "\t" } {
            n = 0
            for (i = 10; i <= 12; i++) if ($i != "") n++
            print $1, $8, $9, n, length($13)
        }' "$OUT/batch_logs.txt" >> "$OUT/logs.tsv"
    else
        OK=0
    fi

    if [ $OK -eq 1 ] && chifra blocks $IDS --traces --fmt txt --no_header > "$OUT/batch_traces.txt" 2>> "$OUT/batch_err.txt"; then
        awk -F'\t' 'BEGIN { OFS = "\t" } {
            print $1, $2, $5, $6, $8, substr($13, 1, 10), length($13), substr($14, 1, 138), length($14)
        }' "$OUT/batch_traces.txt" >> "$OUT/traces.tsv"
    else
        OK=0
    fi

    if [ $OK -eq 1 ]; then
        printf "%s\n" "${BLOCKS[@]}" >> "$OUT/done.txt"
    else
        echo "$IDS" >> "$OUT/failed.txt"
        ERR=$(grep -v '^PROG' "$OUT/batch_err.txt" | tr '\n' ' ' | head -c 300)
        echo "    error: $ERR" >> "$OUT/failed.txt"
        echo "  batch failed (listed in failed.txt): $ERR"
    fi

    DONE=$(( DONE + ${#BLOCKS[@]} ))
    DONE_THIS_RUN=$(( DONE_THIS_RUN + ${#BLOCKS[@]} ))
    NOW=$(date +%s)
    ELAPSED=$(( NOW - START ))
    [ $ELAPSED -lt 1 ] && ELAPSED=1
    LEFT=$(( (TOTAL - DONE) * ELAPSED / DONE_THIS_RUN ))
    printf "%s  %6d / %d blocks (%5.1f%%)  %5.2f blocks/s  elapsed %s  left about %s  at block %s\n" \
        "$(date +%H:%M:%S)" "$DONE" "$TOTAL" "$(echo "100 * $DONE / $TOTAL" | bc -l)" \
        "$(echo "$DONE_THIS_RUN / $ELAPSED" | bc -l)" "$(fmt_secs $ELAPSED)" "$(fmt_secs $LEFT)" "${BLOCKS[-1]}"
done < <(xargs -n "$BATCH" < "$OUT/todo.txt")

rm -f "$OUT/batch_logs.txt" "$OUT/batch_traces.txt" "$OUT/batch_err.txt"
echo
echo "Finished. $(wc -l < "$OUT/logs.tsv" | tr -d ' ') log rows, $(wc -l < "$OUT/traces.tsv" | tr -d ' ') trace rows."
echo "Failed batches: $(wc -l < "$OUT/failed.txt" | tr -d ' ') (see $OUT/failed.txt)"
