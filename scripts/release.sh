#!/usr/bin/env bash

#------------------------------------------------
# Name:    release.sh
# Purpose: Make a TrueBlocks release in two commands.
#
#   release.sh prepare X.Y.Z [--dry-run]
#       Before: CHANGES.md has a "## vX.Y.Z" section (with what the
#       release notes should say), every repo is clean, on its work
#       branch and in step with GitHub.
#       Does:   sets VERSION, runs make generate and make, writes the
#       release notes to docs/releases/vX.Y.Z.md, then (after asking)
#       commits and pushes every changed repo.
#       After:  review docs/releases/vX.Y.Z.md, run make test-all,
#       review gold, commit, then run publish.
#
#   release.sh publish X.Y.Z "Release Name - Short Name" [--dry-run]
#       Not written yet (#4136).
#
#   --dry-run checks everything and prints what it would change,
#   but changes nothing.

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

say()  { echo -e "${YELLOW}[release]${NC} $*"; }
ok()   { echo -e "${GREEN}[release]${NC} $*"; }
die()  { echo -e "${RED}[release] Error:${NC} $*" >&2; exit 1; }

DRY_RUN=false
# run: does the command, or prints it in a dry run
run() {
    if $DRY_RUN; then
        echo "    would run: $*"
    else
        "$@"
    fi
}

show_help() {
    sed -n '4,22p' "$0" | sed 's/^# \{0,1\}//'
}

#------------------------------------------------
# Arguments
ARGS=()
for a in "$@"; do
    case "$a" in
        --dry-run) DRY_RUN=true ;;
        -h|--help) show_help; exit 0 ;;
        *) ARGS+=("$a") ;;
    esac
done

[ ${#ARGS[@]} -ge 2 ] || { show_help; exit 1; }
COMMAND="${ARGS[0]}"
VER="${ARGS[1]}"
VER="${VER#v}"
TAG="v$VER"

[[ "$VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version must look like X.Y.Z (got '${ARGS[1]}')"

case "$COMMAND" in
    prepare) [ ${#ARGS[@]} -eq 2 ] || die "prepare takes only a version" ;;
    publish) die "publish is not written yet (#4136)" ;;
    *) die "unknown command '$COMMAND' (use prepare or publish)" ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
NOTES="docs/releases/$TAG.md"
# For testing only: read another file in place of CHANGES.md.
CHANGES="${RELEASE_CHANGES_FILE:-CHANGES.md}"

$DRY_RUN && say "Dry run: nothing will be changed."

#------------------------------------------------
# The repos: the root first, then each submodule. Every repo works on
# develop; main is the stable branch that a release moves forward.
REPO_PATHS=(".")
for p in $(git submodule status | awk '{print $2}'); do
    REPO_PATHS+=("$p")
done
WORK_BRANCH=develop

name_of() {
    if [ "$1" = "." ]; then echo "the root repo"; else echo "$1"; fi
}

slug_of() {
    git -C "$1" remote get-url origin | sed -e 's#.*github.com[:/]##' -e 's#\.git$##'
}

#------------------------------------------------
# Checks. Nothing below changes a file until every check has passed.
say "Checking tools..."
for t in git gh claude make go; do
    command -v "$t" > /dev/null || die "'$t' is not installed"
done
gh auth status > /dev/null 2>&1 || die "gh is not logged in (run: gh auth login)"
[ -d "$ROOT/build" ] || die "there is no build folder (run cmake ../src in build/ first)"

say "Checking the version..."
LAST_TAG="$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' | sort -V | tail -1)"
[ -n "$LAST_TAG" ] || die "no earlier vX.Y.Z tag found in the root repo"
if [ "$LAST_TAG" = "$TAG" ] || [ "$(printf '%s\n%s\n' "$LAST_TAG" "$TAG" | sort -V | tail -1)" != "$TAG" ]; then
    die "$TAG is not newer than the last tag, $LAST_TAG"
fi
say "  last tag $LAST_TAG, new version $VER"

say "Checking CHANGES.md..."
HEADING_RE="^## v${VER//./\\.}( |\$)"
grep -Eq "$HEADING_RE" "$CHANGES" || die "CHANGES.md has no '## $TAG' section. Write it first."
SECTION="$(awk -v re="$HEADING_RE" '
    $0 ~ re { on = 1; print; next }
    on && /^## v[0-9]/ { exit }
    on { print }
' "$CHANGES")"
[ "$(echo "$SECTION" | grep -c .)" -gt 1 ] || die "the '## $TAG' section in CHANGES.md is empty"

say "Checking every repo (this fetches from GitHub)..."
for p in "${REPO_PATHS[@]}"; do
    n="$(name_of "$p")"
    [ -d "$p" ] || die "$n is missing (run: git submodule update --init)"
    want="$WORK_BRANCH"
    have="$(git -C "$p" branch --show-current)"
    [ "$have" = "$want" ] || die "$n is on '$have', not '$want'"
    [ -z "$(git -C "$p" status --porcelain)" ] || die "$n has uncommitted or untracked files"
    git -C "$p" fetch -q origin || die "could not fetch $n from GitHub"
    git -C "$p" show-ref --verify -q "refs/remotes/origin/$want" \
        || die "$n has no $want branch on GitHub"
    git -C "$p" show-ref --verify -q "refs/remotes/origin/main" \
        || die "$n has no main branch on GitHub"
    [ "$(git -C "$p" rev-parse HEAD)" = "$(git -C "$p" rev-parse "origin/$want")" ] \
        || die "$n is not in step with origin/$want (pull or push first)"
    if git -C "$p" rev-parse -q --verify "refs/tags/$TAG" > /dev/null \
        || [ -n "$(git -C "$p" ls-remote --tags origin "refs/tags/$TAG")" ]; then
        die "$n already has a $TAG tag"
    fi
    say "  $n: on $want, clean, in step"
done

ok "All checks passed."

#------------------------------------------------
# Set the version, regenerate and rebuild.
say "Setting VERSION to $VER..."
if $DRY_RUN; then
    echo "    would write $VER to VERSION"
else
    printf '%s\n' "$VER" > VERSION
fi

say "Running make generate and make in build/ (this takes a while)..."
run make -C build generate
run make -C build

if ! $DRY_RUN; then
    say "Checking that every version file now says $VER..."
    grep -q "\"GHC-TrueBlocks//$VER\"" chifra/pkg/version/string.go \
        || die "chifra/pkg/version/string.go does not say $VER"
    grep -q "\"version\": \"$VER\"" sdk/typescript/package.json \
        || die "sdk/typescript/package.json does not say $VER"
    [ "$(tr -d '[:space:]' < dev-tools/goMaker/VERSION)" = "$VER" ] \
        || die "dev-tools/goMaker/VERSION does not say $VER"
fi

#------------------------------------------------
# The release notes: a short summary of the CHANGES section, a link to
# the full section, and thanks to everyone whose pull request was
# merged since the last tag (not bots, and not whoever makes the release).
say "Collecting pull-request authors merged since $LAST_TAG..."
SINCE="$(git log -1 --format=%cs "$LAST_TAG")"
ME="$(gh api user --jq .login)" || die "could not ask GitHub who is logged in"
AUTHORS=""
for p in "${REPO_PATHS[@]}"; do
    slug="$(slug_of "$p")"
    found="$(gh pr list -R "$slug" --state merged --search "merged:>=$SINCE" --limit 500 \
        --json author --jq '.[] | select(.author.is_bot | not) | .author.login' 2> /dev/null)" \
        || die "could not list the pull requests of $slug"
    AUTHORS="$(printf '%s\n%s\n' "$AUTHORS" "$found")"
done
AUTHORS="$(echo "$AUTHORS" | grep -v '^$' | grep -v '^app/' | grep -vix "$ME" | sort -fu || true)"
if [ -n "$AUTHORS" ]; then
    say "  $(echo "$AUTHORS" | tr '\n' ' ')"
else
    say "  none"
fi

ANCHOR="$(echo "$SECTION" | head -1 | sed -e 's/^## //' | tr '[:upper:]' '[:lower:]' \
    | sed -e 's/[^a-z0-9 -]//g' -e 's/ /-/g')"
LINK="https://github.com/TrueBlocks/trueblocks-core/blob/$TAG/CHANGES.md#$ANCHOR"

SYSTEM_PROMPT="You write the GitHub release notes for TrueBlocks $TAG. The input is this release's section of CHANGES.md. Write a short summary in Markdown for people deciding whether to upgrade: one opening sentence, then at most eight bullets with the changes that matter most to users. Call out breaking changes first, marked **Breaking**. Use only facts stated in the input; never add, guess or embellish. No heading, no link, no thanks, no closing remarks. Output only the notes."

if [ -e "$NOTES" ]; then
    say "$NOTES already exists; keeping it as it is."
elif $DRY_RUN; then
    echo "    would ask claude for a summary of the CHANGES section and write $NOTES"
else
    say "Asking claude for a summary of the CHANGES section..."
    TMP="$(mktemp -d)"
    SUMMARY="$(cd "$TMP" && printf '%s\n' "$SECTION" | claude -p --tools "" --no-session-persistence \
        --system-prompt "$SYSTEM_PROMPT" "Write the release notes from this CHANGES section.")" \
        || die "the claude call failed"
    rmdir "$TMP"
    [ -n "$SUMMARY" ] || die "claude returned nothing"
    mkdir -p "$(dirname "$NOTES")"
    {
        printf '%s\n\n' "$SUMMARY"
        printf 'The full list of changes is in [CHANGES.md](%s).\n' "$LINK"
        if [ -n "$AUTHORS" ]; then
            printf '\nThank you to everyone whose pull requests are in this release: %s.\n' \
                "$(echo "$AUTHORS" | sed 's/^/@/' | paste -sd, - | sed 's/,/, /g')"
        fi
    } > "$NOTES"
    ok "Wrote $NOTES"
fi

#------------------------------------------------
# Commit and push: each changed submodule first, then the root, which
# records the new submodule commits.
if $DRY_RUN; then
    for p in "${REPO_PATHS[@]}"; do
        [ "$p" = "." ] && continue
        echo "    would commit and push $(name_of "$p") if it changed"
    done
    echo "    would commit and push the root repo"
    ok "Dry run finished. Nothing was changed."
    exit 0
fi

say "These files changed:"
CHANGED=()
for p in "${REPO_PATHS[@]}"; do
    if [ -n "$(git -C "$p" status --porcelain)" ]; then
        CHANGED+=("$p")
        echo "  == $(name_of "$p")"
        git -C "$p" status --short | sed 's/^/     /'
    fi
done
[ ${#CHANGED[@]} -gt 0 ] || die "nothing changed, which should not happen after a version change"

read -p "Commit and push these on their work branches? (y/N): " -n 1 -r
echo
[[ $REPLY =~ ^[Yy]$ ]] || die "stopped before committing. The changes are still in your working copies."

for p in "${REPO_PATHS[@]}"; do
    [ "$p" = "." ] && continue
    [ -n "$(git -C "$p" status --porcelain)" ] || continue
    git -C "$p" add -A
    git -C "$p" commit -q -m "Bumps version to $VER"
    git -C "$p" push -q origin HEAD || die "could not push $p. Nothing after it was pushed."
    ok "  pushed $p"
done
git add -A
git commit -q -m "Prepares release $TAG"
git push -q origin HEAD || die "could not push the root repo. The submodules are pushed."
ok "  pushed the root repo"

echo
ok "Prepared $TAG. Next:"
echo "  1. Read and fix $NOTES (commit your edits)."
echo "  2. Run make test-all in build/ and review the gold files; commit them."
echo "  3. Run: scripts/release.sh publish $VER \"Release Name - Short Name\""
