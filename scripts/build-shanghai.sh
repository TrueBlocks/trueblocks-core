#!/usr/bin/env bash

#------------------------------------------------
# Name:    build-shanghai.sh
# Purpose: Builds src/other/install/per-chain/mainnet/shanghai.csv, the list of
#          transactions of the fall 2016 attack on mainnet: every appearance of an
#          address tagged 80-Malicious:Shanghai in names.tab inside the attack window.
#          chifra skips the traces of these transactions instead of asking the node.
#
#          The window is read from chifra (ddosFirstBlock and ddosLastBlock in
#          chifra/pkg/types/trace_ddos.go). The file's first line states the window,
#          the number of tagged addresses, and a fingerprint: the CRC-32 of the sorted
#          tagged addresses and the two window ends, one per line. A Go test
#          (chifra/pkg/types/shanghai_test.go) fails if the fingerprint no longer
#          matches names.tab.
#
#          Run it by hand, on mainnet, only when the Shanghai tags or the window change.
#          It needs chifra and a mainnet index.

set -e

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NAMES="${REPO_ROOT}/src/other/install/names/names.tab"
DDOS_GO="${REPO_ROOT}/chifra/pkg/types/trace_ddos.go"
OUT="${REPO_ROOT}/src/other/install/per-chain/mainnet/shanghai.csv"
TAG="80-Malicious:Shanghai"

#------------------------------------------------
FIRST=$(sed -n 's/.*ddosFirstBlock *= *base.Blknum(\([0-9]*\)).*/\1/p' "$DDOS_GO")
LAST=$(sed -n 's/.*ddosLastBlock *= *base.Blknum(\([0-9]*\)).*/\1/p' "$DDOS_GO")
if [ -z "$FIRST" ] || [ -z "$LAST" ]; then
    echo "Could not read the attack window from $DDOS_GO"
    exit 1
fi
echo "Attack window: $FIRST to $LAST (from chifra)"

#------------------------------------------------
ADDRS=$(awk -F'\t' -v tag="$TAG" 'index($1, tag) == 1 { print tolower($2) }' "$NAMES" | sort -u)
COUNT=$(printf '%s\n' "$ADDRS" | grep -c '^0x')
if [ "$COUNT" -eq 0 ]; then
    echo "No addresses tagged $TAG in $NAMES"
    exit 1
fi
echo "Addresses tagged $TAG: $COUNT"

# CRC-32 (the same as Go's crc32.ChecksumIEEE), read from the trailer gzip writes
FINGERPRINT=$( { printf '%s\n' "$ADDRS"; printf '%s\n%s\n' "$FIRST" "$LAST"; } |
    gzip -c | tail -c 8 | head -c 4 | od -An -tx4 | tr -d ' \n')
echo "Fingerprint: $FINGERPRINT"

#------------------------------------------------
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
echo "Listing appearances with chifra list (this can take a minute)..."
# shellcheck disable=SC2086
chifra list $ADDRS --first_block "$FIRST" --last_block "$LAST" --fmt csv > "$TMP"
echo "Appearances listed: $(($(wc -l < "$TMP") - 1))"

{
    echo "# window=${FIRST}-${LAST} addresses=${COUNT} fingerprint=${FINGERPRINT}"
    echo "blockNumber,transactionIndex"
    tail -n +2 "$TMP" | awk -F',' '{ print $2 "," $3 }' | sort -t',' -k1,1n -k2,2n -u
} > "$OUT"

echo "Wrote $OUT: $(($(wc -l < "$OUT") - 2)) transactions, $(wc -c < "$OUT" | tr -d ' ') bytes"
