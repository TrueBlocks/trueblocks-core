#!/usr/bin/env bash

#------------------------------------------------
# Name:    clearvulns.sh
# Purpose: Lists known vulnerabilities in the Go modules and npm lock files of
#          the root repo and every submodule, checked against the working copy
#          (not GitHub's alerts, which only follow the default branch, main).
#
#          scripts/clearvulns.sh         list them; exits 1 if any block a release
#          scripts/clearvulns.sh --fix   upgrade every Go module (go get -u ./...,
#                                        go mod tidy), run npm audit fix, then list
#
#          What blocks: any Go vulnerability (the Go database does not rate
#          severity, and upgrading clears them), and npm ones rated high or
#          critical. Also every go.mod must have the same go line as chifra's.
#          scripts/release.sh prepare runs this and stops if anything blocks.

set -o pipefail

#------------------------------------------------
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'
say() { echo -e "${YELLOW}[clearvulns]${NC} $*"; }
ok() { echo -e "${GREEN}[clearvulns]${NC} $*"; }
bad() { echo -e "${RED}[clearvulns]${NC} $*"; }
die() { echo -e "${RED}[clearvulns] Error:${NC} $*" >&2; exit 2; }

FIX=false
case "${1:-}" in
    "") ;;
    --fix) FIX=true ;;
    -h | --help) sed -n '3,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option '$1' (use --fix or --help)" ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || die "cannot enter $ROOT"

# Retired, so never checked or fixed (#4142)
SKIP_RE='^sdk/typescript/'

#------------------------------------------------
command -v go > /dev/null || die "go is not installed"
command -v jq > /dev/null || die "jq is not installed"
command -v govulncheck > /dev/null \
    || die "govulncheck is not installed (run: go install golang.org/x/vuln/cmd/govulncheck@latest)"

# tracked_files pattern: files of that name tracked by the root or a submodule,
# as paths from the root, never under ai/ and never under SKIP_RE
tracked_files() {
    local name="$1" r
    {
        git ls-files -- "*$name"
        for r in $(git submodule status | awk '{print $2}'); do
            git -C "$r" ls-files -- "*$name" | sed "s|^|$r/|"
        done
    } | grep -E "(^|/)$name\$" | grep -v -e '^ai/' -e '/node_modules/' | grep -Ev "$SKIP_RE" | sort
}

GO_MODS=($(tracked_files go.mod))
LOCKS=($(tracked_files package-lock.json) $(tracked_files yarn.lock))

#------------------------------------------------
if $FIX; then
    say "Upgrading every Go module (go get -u ./... and go mod tidy)..."
    for m in "${GO_MODS[@]}"; do
        d="$(dirname "$m")"
        echo "    $d"
        (cd "$d" && GOWORK=off GONOSUMDB="github.com/TrueBlocks/*" GOFLAGS=-mod=mod go get -u ./... > /dev/null 2>&1 \
            && GOWORK=off GONOSUMDB="github.com/TrueBlocks/*" GOFLAGS=-mod=mod go mod tidy > /dev/null 2>&1) \
            || die "go get -u or go mod tidy failed in $d"
        (cd "$d" && GOWORK=off go build -o /dev/null ./... > /dev/null 2>&1) \
            || die "$d does not build after the upgrade; its go.mod changes are left for you to look at"
    done
    for l in "${LOCKS[@]}"; do
        d="$(dirname "$l")"
        case "$l" in
            *package-lock.json)
                say "npm audit fix in $d..."
                (cd "$d" && npm audit fix --package-lock-only > /dev/null 2>&1) || true
                ;;
            *yarn.lock)
                say "$d uses yarn, which cannot fix vulnerabilities by itself; fix it by hand"
                ;;
        esac
    done
    echo
fi

#------------------------------------------------
blocking=0

say "Checking ${#GO_MODS[@]} Go modules with govulncheck..."
want="$(awk '$1 == "go" {print $2; exit}' chifra/go.mod)"
for m in "${GO_MODS[@]}"; do
    d="$(dirname "$m")"
    have="$(awk '$1 == "go" {print $2; exit}' "$m")"
    if [ "$have" != "$want" ]; then
        bad "  $d: go line says $have, but chifra's says $want"
        blocking=$((blocking + 1))
    fi
    # govulncheck exits 3 when it finds vulnerabilities; anything else but 0 is a failure
    rc=0
    errs="$(mktemp)"
    json="$(cd "$d" && GOWORK=off govulncheck -scan module -format json 2> "$errs")" || rc=$?
    if [ "$rc" != 0 ] && [ "$rc" != 3 ]; then
        bad "  govulncheck failed in $d:"
        sed 's/^/      /' "$errs" | head -5
        rm -f "$errs"
        exit 2
    fi
    rm -f "$errs"
    found="$(printf '%s\n' "$json" \
        | jq -r 'select(.finding) | .finding | "\(.osv)  \(.trace[0].module)@\(.trace[0].version) -> fixed in \(.fixed_version)"' \
        | sort -u)" || die "could not read govulncheck's output for $d"
    if [ -n "$found" ]; then
        bad "  $d:"
        echo "$found" | sed 's/^/      /'
        blocking=$((blocking + $(echo "$found" | grep -c .)))
    fi
done

if [ ${#LOCKS[@]} -gt 0 ]; then
    say "Checking ${#LOCKS[@]} npm lock files..."
fi
for l in "${LOCKS[@]}"; do
    d="$(dirname "$l")"
    case "$l" in
        *package-lock.json)
            counts="$(cd "$d" && npm audit --package-lock-only --json 2> /dev/null \
                | jq -r '.metadata.vulnerabilities | "\(.critical) \(.high) \(.moderate) \(.low)"')" \
                || die "npm audit failed in $d"
            ;;
        *yarn.lock)
            counts="$(cd "$d" && yarn audit --json 2> /dev/null | jq -r 'select(.type == "auditSummary")
                | .data.vulnerabilities | "\(.critical) \(.high) \(.moderate) \(.low)"')"
            [ -n "$counts" ] || die "yarn audit failed in $d"
            ;;
    esac
    read -r crit high mod low <<< "$counts"
    if [ $((crit + high)) -gt 0 ]; then
        bad "  $l: $crit critical, $high high, $mod moderate, $low low"
        blocking=$((blocking + crit + high))
    elif [ $((mod + low)) -gt 0 ]; then
        say "  $l: $mod moderate, $low low (not blocking; clear them if you can)"
    fi
done

echo
if [ "$blocking" -gt 0 ]; then
    bad "$blocking problem(s) block a release. Run scripts/clearvulns.sh --fix, then make test-all, then commit."
    exit 1
fi
ok "No known vulnerabilities block a release."
exit 0
