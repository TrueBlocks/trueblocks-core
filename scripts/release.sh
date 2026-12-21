#!/usr/bin/env bash

#------------------------------------------------
# Name:    release.sh
# Purpose: Make a TrueBlocks release in two commands.
#
#   A full release (X.Y.0, where X or Y went up) builds a GitHub
#   release. A tag-only version (only Z went up) tags every repo and
#   moves main forward, but makes no GitHub release, no CHANGES.md
#   section and no notes; the next full release covers it.
#
#   release.sh prepare X.Y.Z [--dry-run]
#       Before: every repo is on develop, clean and in step with GitHub.
#       Does:   for a full release, if CHANGES.md has no "## vX.Y.Z"
#       section, has claude write it (scripts/release-changes-prompt.md)
#       and opens it for review. Sets VERSION, runs make generate and
#       make, and for a full release writes the release notes to
#       docs/releases/vX.Y.Z.md. Then (after asking) commits and pushes
#       every changed repo.
#       After:  run make test-all, review gold, commit, then run publish.
#
#   release.sh publish X.Y.Z "Release Name - Short Name" [--dry-run]
#   release.sh publish X.Y.Z [--dry-run]       (tag only; no name needed)
#       Before: prepare has run, the tests pass, everything is committed
#       and pushed.
#       Does:   in order chifra, sdk, khedra, examples, testRunner,
#       goMaker, then the root: points go.mod at the tags just made,
#       builds without go.work, commits on develop, moves main forward
#       to develop, tags it and pushes. For a full release, the root's
#       tag carries the release name and starts the GitHub release.
#       Never forces. If it stops, fix the problem and run it again:
#       repos already tagged are skipped.
#
#   --dry-run checks everything and prints what it would change,
#   but changes nothing.
#
#   The full guide is RELEASING.md at the repo root.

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
        echo "    would run:$(printf ' %q' "$@")"
    else
        "$@"
    fi
}

show_help() {
    sed -n '4,37p' "$0" | sed 's/^# \{0,1\}//'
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
TITLE=""

[[ "$VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version must look like X.Y.Z (got '${ARGS[1]}')"

# FULL: X.Y.0 is a full release with a GitHub release; anything else is
# tag only. check_newer_than_last_tag makes sure X.Y.0 means X or Y went up.
# .github/workflows/release.yml runs only on vX.Y.0 tags, to match.
if [ "${VER##*.}" = 0 ]; then FULL=true; else FULL=false; fi

case "$COMMAND" in
    prepare)
        [ ${#ARGS[@]} -eq 2 ] || die "prepare takes only a version" ;;
    publish)
        if $FULL; then
            [ ${#ARGS[@]} -eq 3 ] || die "publish takes a version and a title, e.g. publish $VER \"Luzerne - Short Name\""
            TITLE="${ARGS[2]}"
            [ -n "${TITLE// /}" ] || die "the title is empty"
        else
            [ ${#ARGS[@]} -le 3 ] || die "publish takes a version, and a title only for a full release"
            TITLE="${ARGS[2]:-$TAG (tag only)}"
        fi ;;
    *)
        die "unknown command '$COMMAND' (use prepare or publish)" ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
NOTES="docs/releases/$TAG.md"
# For testing only: read another file in place of CHANGES.md.
CHANGES="${RELEASE_CHANGES_FILE:-CHANGES.md}"

$DRY_RUN && say "Dry run: nothing will be changed."

#------------------------------------------------
# The repos. Every repo works on develop; main is the stable branch
# that a release moves forward. PUBLISH_ORDER is the order publish
# tags them in: a repo comes after every repo whose Go module it uses.
WORK_BRANCH=develop
SUBMODULES=()
for p in $(git submodule status | awk '{print $2}'); do
    SUBMODULES+=("$p")
done
REPO_PATHS=("." "${SUBMODULES[@]}")
PUBLISH_ORDER=(chifra sdk khedra examples dev-tools/testRunner dev-tools/goMaker)

name_of() {
    if [ "$1" = "." ]; then echo "the root repo"; else echo "$1"; fi
}

slug_of() {
    git -C "$1" remote get-url origin | sed -e 's#.*github.com[:/]##' -e 's#\.git$##'
}

# The commit a tag points at, on this machine or on GitHub (empty if none)
local_tag_commit() {
    git -C "$1" rev-parse -q --verify "refs/tags/$TAG^{commit}" 2> /dev/null || true
}
remote_tag_commit() {
    local out
    out="$(git -C "$1" ls-remote --tags origin "refs/tags/$TAG" "refs/tags/$TAG^{}")" \
        || die "could not ask GitHub for the tags of $(name_of "$1")"
    # an annotated tag's commit is on the ^{} line; a plain tag has only one line
    if echo "$out" | grep -q '\^{}$'; then
        echo "$out" | grep '\^{}$' | awk '{print $1}'
    else
        echo "$out" | awk '{print $1}'
    fi
}

newest_other_tag() {
    git tag -l 'v[0-9]*.[0-9]*.[0-9]*' | grep -vx "$TAG" | sort -V | tail -1 || true
}

# The newest full release (vX.Y.0) other than this one
newest_full_tag() {
    git tag -l 'v[0-9]*.[0-9]*.0' | grep -vx "$TAG" | sort -V | tail -1 || true
}

# Sets LAST_TAG, and LAST_FULL_TAG: the full release a new full release's
# CHANGES section and thanks start from, so they cover tag-only versions too.
# VERSION_TEXT is how chifra prints its version (chifra names --version);
# OLD_VERSION_TEXT is the same for the last tag.
VERSION_TEXT="GHC-TrueBlocks//$VER"
OLD_VERSION_TEXT=""

check_newer_than_last_tag() {
    say "Checking the version..."
    LAST_TAG="$(newest_other_tag)"
    [ -n "$LAST_TAG" ] || die "no earlier vX.Y.Z tag found in the root repo"
    [ "$(printf '%s\n%s\n' "$LAST_TAG" "$TAG" | sort -V | tail -1)" = "$TAG" ] \
        || die "$TAG is not newer than the last tag, $LAST_TAG"
    local last="${LAST_TAG#v}"
    if [ "${VER%.*}" != "${last%.*}" ]; then
        # X or Y went up: a full release, which must start at .0
        $FULL || die "$TAG raises the first or second number, so it is a full release and must end in .0 (${VER%.*}.0)"
    fi
    LAST_FULL_TAG="$(newest_full_tag)"
    [ -n "$LAST_FULL_TAG" ] || LAST_FULL_TAG="$LAST_TAG"
    OLD_VERSION_TEXT="GHC-TrueBlocks//$last"
    if $FULL; then
        say "  last tag $LAST_TAG, new version $VER: a full release (changes since $LAST_FULL_TAG)"
    else
        say "  last tag $LAST_TAG, new version $VER: tag only, no GitHub release"
    fi
}

# check_repo path [ahead-ok]: on develop, clean, in step with GitHub,
# with develop and main on GitHub. Fetches first. With ahead-ok (publish),
# local commits not yet pushed are allowed (a publish that stopped before
# pushing), but being behind GitHub is not; and the root's submodules may
# have moved forward, since each submodule is checked on its own.
check_repo() {
    local p="$1" mode="${2:-}" n have ignore=""
    n="$(name_of "$p")"
    [ -d "$p" ] || die "$n is missing (run: git submodule update --init)"
    have="$(git -C "$p" branch --show-current)"
    [ "$have" = "$WORK_BRANCH" ] || die "$n is on '$have', not '$WORK_BRANCH'"
    [ "$p" = "." ] && [ "$mode" = ahead-ok ] && ignore="--ignore-submodules=all"
    local dirty
    dirty="$(git -C "$p" status --porcelain $ignore)"
    # A prepare that stopped after writing VERSION leaves it changed to the
    # new version, the version changed in gold (only that line), and cmake
    # may have copied VERSION into goMaker's. With nothing else changed, a
    # rerun carries on from there.
    if [ "$mode" = version-ok ] && [ -f "$p/VERSION" ] && [ "$(tr -d '[:space:]' < "$p/VERSION")" = "$VER" ] \
        && { { [ "$p" = "." ] && [ -z "$(printf '%s\n' "$dirty" | grep -v -x -e ' M VERSION' -e ' M dev-tools/goMaker' -e ' M tests/gold/.*')" ] \
                 && git diff --quiet --ignore-submodules=dirty -- dev-tools/goMaker \
                 && [ -z "$(git diff -U0 -- tests/gold | grep -E '^[-+]' | grep -v -E '^(---|\+\+\+) ' | grep -v -F "$VERSION_TEXT")" ]; } \
          || { [ "$p" = dev-tools/goMaker ] && [ "$dirty" = " M VERSION" ]; }; }; then
        say "  note: VERSION already says $VER (from a run that stopped); carrying on"
        dirty=""
    fi
    [ -z "$dirty" ] || die "$n has uncommitted or untracked files"
    git -C "$p" fetch -q origin || die "could not fetch $n from GitHub"
    git -C "$p" show-ref --verify -q "refs/remotes/origin/$WORK_BRANCH" \
        || die "$n has no $WORK_BRANCH branch on GitHub"
    git -C "$p" show-ref --verify -q "refs/remotes/origin/main" \
        || die "$n has no main branch on GitHub"
    if [ "$(git -C "$p" rev-parse HEAD)" != "$(git -C "$p" rev-parse "origin/$WORK_BRANCH")" ]; then
        if [ "$mode" = ahead-ok ] && git -C "$p" merge-base --is-ancestor "origin/$WORK_BRANCH" HEAD; then
            say "  note: $n has commits not yet on GitHub; publish will push them"
        else
            die "$n is not in step with origin/$WORK_BRANCH (pull or push first)"
        fi
    fi
}

check_version_files() {
    say "Checking that every version file says $VER..."
    [ "$(tr -d '[:space:]' < VERSION)" = "$VER" ] \
        || die "VERSION does not say $VER"
    grep -q "\"GHC-TrueBlocks//$VER\"" chifra/pkg/version/string.go \
        || die "chifra/pkg/version/string.go does not say $VER"
    [ "$(tr -d '[:space:]' < dev-tools/goMaker/VERSION)" = "$VER" ] \
        || die "dev-tools/goMaker/VERSION does not say $VER"
}

#------------------------------------------------
# The CHANGES.md section
HEADING_RE="^## v${VER//./\\.}( |\$)"
CHANGES_PROMPT="scripts/release-changes-prompt.md"
QUESTIONS="ai/changes-$TAG-questions.md"

# open_for_review file...: opens each file and waits until the person
# releasing says they are done
open_for_review() {
    local f opener=""
    if command -v open > /dev/null; then
        opener=open
    elif command -v xdg-open > /dev/null; then
        opener=xdg-open
    fi
    for f in "$@"; do
        if [ -n "$opener" ]; then
            "$opener" "$f" || say "  could not open $f; open it yourself"
        else
            say "  open $f yourself"
        fi
    done
    echo
    read -r -p "Review and edit $*, save, then press Enter to go on (Ctrl-C stops here): "
}

# write_changes_section: if CHANGES.md has no section for this version,
# claude writes it (and a MIGRATIONS.md entry if anything must be done by
# hand), following scripts/release-changes-prompt.md. Its open questions go
# to ai/changes-vX.Y.Z-questions.md, which is not committed. Then the
# section and the questions are opened for review side by side. A section
# already there is kept as it is, and opened the same way.
write_changes_section() {
    if grep -Eq "$HEADING_RE" "$CHANGES"; then
        say "$CHANGES already has a '## $TAG' section; keeping it as it is."
        if ! $DRY_RUN; then
            if [ -f "$QUESTIONS" ]; then
                open_for_review "$CHANGES" "$QUESTIONS"
            else
                open_for_review "$CHANGES"
            fi
        fi
        return
    fi
    if $DRY_RUN; then
        echo "    would ask claude to write the '## $TAG' section of $CHANGES (questions to $QUESTIONS)"
        echo "    would open $CHANGES for review and wait"
        return
    fi
    [ -f "$CHANGES_PROMPT" ] || die "$CHANGES_PROMPT is missing"

    local since today prompt mig_before edit_rule reply
    since="$(git log -1 --format=%cs "$LAST_FULL_TAG")"
    today="$(date +%Y-%m-%d)"
    prompt="$(cat "$CHANGES_PROMPT")"
    prompt="${prompt//\{\{TAG\}\}/$TAG}"
    prompt="${prompt//\{\{LAST_TAG\}\}/$LAST_FULL_TAG}"
    prompt="${prompt//\{\{SINCE\}\}/$since}"
    prompt="${prompt//\{\{TODAY\}\}/$today}"
    prompt="${prompt//\{\{TODAY_SLASHED\}\}/${today//-//}}"
    prompt="${prompt//\{\{CHANGES\}\}/$CHANGES}"
    prompt="${prompt//\{\{QUESTIONS\}\}/$QUESTIONS}"

    # claude may edit only these files and run only these read-only commands
    case "$CHANGES" in
        /*) edit_rule="Edit(/$CHANGES)" ;;
        *)  edit_rule="Edit(./$CHANGES)" ;;
    esac
    mkdir -p "$(dirname "$QUESTIONS")"
    mig_before="$(git hash-object MIGRATIONS.md)"

    # The git rules name each submodule folder exactly. A "*" before the git
    # subcommand (git -C * log *) would also approve options slipped in there,
    # such as -c or --exec-path, which can run any command.
    local rules=("Read" "Grep" "Glob" "$edit_rule" "Edit(./MIGRATIONS.md)" "Edit(./$QUESTIONS)"
        "Bash(git log *)" "Bash(git diff *)" "Bash(git show *)"
        "Bash(git tag -l)" "Bash(git tag -l *)" "Bash(git rev-parse *)" "Bash(git submodule status)"
        "Bash(gh issue list *)" "Bash(gh issue view *)"
        "Bash(grep *)" "Bash(head *)" "Bash(tail *)" "Bash(wc *)" "Bash(sort *)")
    local p
    for p in "${SUBMODULES[@]}"; do
        rules+=("Bash(git -C $p log *)" "Bash(git -C $p diff *)" "Bash(git -C $p show *)"
            "Bash(git -C $p tag -l)" "Bash(git -C $p tag -l *)" "Bash(git -C $p rev-parse *)")
    done

    say "Asking claude to write the '## $TAG' section of $CHANGES (this takes several minutes)..."
    reply="$(claude -p "$prompt" --no-session-persistence --allowedTools "${rules[@]}" \
            < /dev/null)" || die "the claude call failed"
    echo "$reply" | sed 's/^/    /'

    if ! grep -Eq "$HEADING_RE" "$CHANGES"; then
        [ -f "$QUESTIONS" ] && open_for_review "$QUESTIONS"
        die "claude did not write a '## $TAG' section in $CHANGES (see $QUESTIONS for why)"
    fi
    ok "Wrote the '## $TAG' section of $CHANGES"

    # Review the section and claude's questions side by side, and the
    # MIGRATIONS.md entry if there is one.
    local files=("$CHANGES")
    if [ -f "$QUESTIONS" ]; then
        say "Claude's open questions are in $QUESTIONS"
        files+=("$QUESTIONS")
    else
        say "Claude wrote no questions file."
    fi
    if [ "$(git hash-object MIGRATIONS.md)" != "$mig_before" ]; then
        say "Claude also added a MIGRATIONS.md entry."
        files+=(MIGRATIONS.md)
    fi
    open_for_review "${files[@]}"
}

#================================================
# prepare
#================================================
do_prepare() {
    say "Checking tools..."
    for t in git gh claude make go; do
        command -v "$t" > /dev/null || die "'$t' is not installed"
    done
    gh auth status > /dev/null 2>&1 || die "gh is not logged in (run: gh auth login)"
    [ -d "$ROOT/build" ] || die "there is no build folder (run cmake ../src in build/ first)"
    check_newer_than_last_tag

    say "Checking every repo (this fetches from GitHub)..."
    local p
    for p in "${REPO_PATHS[@]}"; do
        check_repo "$p" version-ok
        local lt rt
        lt="$(local_tag_commit "$p")"
        rt="$(remote_tag_commit "$p")"
        [ -z "$lt" ] && [ -z "$rt" ] || die "$(name_of "$p") already has a $TAG tag"
        say "  $(name_of "$p"): on $WORK_BRANCH, clean, in step"
    done

    # No known vulnerability in a Go module may block a release, checked in
    # the working copy.
    say "Checking for known vulnerabilities (scripts/clearvulns.sh)..."
    scripts/clearvulns.sh > /dev/null 2>&1 \
        || die "known vulnerabilities block the release. Run scripts/clearvulns.sh to see them, scripts/clearvulns.sh --fix to clear them, then make test-all and commit."

    # A build folder made by a cmake that has since been removed or upgraded
    # fails here, before anything is changed, rather than after VERSION is set.
    # It runs after the repo checks because it may re-run cmake, which copies
    # VERSION into goMaker.
    say "Checking the build folder..."
    make -C "$ROOT/build" cmake_check_build_system > /dev/null 2>&1 \
        || die "build/ does not work with this machine's cmake (in build/, run: cmake ../src)"

    ok "All checks passed."

    # The CHANGES.md section: claude writes it if it is missing, then the
    # person releasing reviews and edits it before anything else happens.
    # A tag-only version has none; the next full release covers it.
    local section=""
    if $FULL; then
        write_changes_section
    else
        say "Tag only: no CHANGES.md section and no release notes."
    fi

    if ! $FULL; then
        :
    elif grep -Eq "$HEADING_RE" "$CHANGES"; then
        section="$(awk -v re="$HEADING_RE" '
            $0 ~ re { on = 1; print; next }
            on && /^## v[0-9]/ { exit }
            on { print }
        ' "$CHANGES")"
        [ "$(echo "$section" | grep -c .)" -gt 1 ] || die "the '## $TAG' section in $CHANGES is empty"
    else
        $DRY_RUN || die "$CHANGES has no '## $TAG' section."
        section="## $TAG"
    fi

    # Set the version, regenerate and rebuild.
    say "Setting VERSION to $VER..."
    if $DRY_RUN; then
        echo "    would write $VER to VERSION"
    else
        printf '%s\n' "$VER" > VERSION
    fi
    update_gold_version

    # This exact order builds everything properly; do not shorten it.
    say "Running make and make generate in build/ (this takes a while)..."
    run make -C build -j 12
    run make -C build generate
    run make -C build generate
    run make -C build -j 12
    run make -C build generate

    $DRY_RUN || check_version_files

    $FULL && write_notes "$section"

    commit_prepared "$section"
}

# update_gold_version: the one thing a new version changes in the test
# output is the version chifra prints (tools/ethNames/ethNames_show_version).
# Every tracked gold file holding the last tag's version text gets the new
# one in its place, and nothing else in it changes, so make test-all passes
# without copying working to gold. prepare shows the file before committing.
update_gold_version() {
    local f files
    files="$(git ls-files -z -- tests/gold | xargs -0 grep -l -F -- "$OLD_VERSION_TEXT" 2> /dev/null || true)"
    if [ -z "$files" ]; then
        say "  no gold file holds $OLD_VERSION_TEXT"
        return
    fi
    for f in $files; do
        if $DRY_RUN; then
            echo "    would change $OLD_VERSION_TEXT to $VERSION_TEXT in $f"
        else
            local tmp
            tmp="$(mktemp)"
            awk -v old="$OLD_VERSION_TEXT" -v new="$VERSION_TEXT" '
                { out = ""; s = $0
                  while ((i = index(s, old)) > 0) { out = out substr(s, 1, i - 1) new; s = substr(s, i + length(old)) }
                  print out s }' "$f" > "$tmp" && cat "$tmp" > "$f"
            rm -f "$tmp"
            say "  $f now says $VERSION_TEXT"
        fi
    done
}

# write_notes section: the release notes, a short summary of the CHANGES
# section, a link to the full section, and thanks to everyone whose pull
# request was merged since the last full release (not bots, and not whoever
# makes the release). Then they are opened for review.
write_notes() {
    local section="$1" p
    say "Collecting pull-request authors merged since $LAST_FULL_TAG..."
    local since me authors="" slug found
    since="$(git log -1 --format=%cs "$LAST_FULL_TAG")"
    me="$(gh api user --jq .login)" || die "could not ask GitHub who is logged in"
    for p in "${REPO_PATHS[@]}"; do
        slug="$(slug_of "$p")"
        found="$(gh pr list -R "$slug" --state merged --search "merged:>=$since" --limit 500 \
            --json author --jq '.[] | select(.author.is_bot | not) | .author.login' 2> /dev/null)" \
            || die "could not list the pull requests of $slug"
        authors="$(printf '%s\n%s\n' "$authors" "$found")"
    done
    authors="$(echo "$authors" | grep -v '^$' | grep -v '^app/' | grep -vix "$me" | sort -fu || true)"
    if [ -n "$authors" ]; then
        say "  $(echo "$authors" | tr '\n' ' ')"
    else
        say "  none"
    fi

    local anchor link system_prompt summary tmp
    anchor="$(echo "$section" | head -1 | sed -e 's/^## //' | tr '[:upper:]' '[:lower:]' \
        | sed -e 's/[^a-z0-9 -]//g' -e 's/ /-/g')"
    link="https://github.com/TrueBlocks/trueblocks-core/blob/$TAG/CHANGES.md#$anchor"
    system_prompt="You write the GitHub release notes for TrueBlocks $TAG. The input is this release's section of CHANGES.md. Write a short summary in Markdown for people deciding whether to upgrade: one opening sentence, then at most eight bullets with the changes that matter most to users. Call out breaking changes first, marked **Breaking**. Use only facts stated in the input; never add, guess or embellish. Some entries end in a version marker such as (v6.9.1).; leave those markers out. No heading, no link, no thanks, no closing remarks. Output only the notes."

    if [ -e "$NOTES" ]; then
        say "$NOTES already exists; keeping it as it is."
    elif $DRY_RUN; then
        echo "    would ask claude for a summary of the CHANGES section and write $NOTES"
    else
        say "Asking claude for a summary of the CHANGES section..."
        tmp="$(mktemp -d)"
        summary="$(cd "$tmp" && printf '%s\n' "$section" | claude -p --tools "" --no-session-persistence \
            --system-prompt "$system_prompt" "Write the release notes from this CHANGES section.")" \
            || die "the claude call failed"
        rmdir "$tmp"
        [ -n "$summary" ] || die "claude returned nothing"
        mkdir -p "$(dirname "$NOTES")"
        {
            printf '%s\n\n' "$summary"
            printf 'The full list of changes is in [CHANGES.md](%s).\n' "$link"
            if [ -n "$authors" ]; then
                printf '\nThank you to everyone whose pull requests are in this release: %s.\n' \
                    "$(echo "$authors" | sed 's/^/@/' | paste -sd, - | sed 's/,/, /g')"
            fi
        } > "$NOTES"
        ok "Wrote $NOTES"
    fi

    # The person releasing reviews the notes before anything is committed:
    # GitHub publishes them word for word.
    if ! $DRY_RUN; then
        say "Its CHANGES.md link points at the $TAG tag, so it works only once publish makes the tag."
        open_for_review "$NOTES"
    fi
}

# commit_prepared section: shows what changed, asks once, then commits and
# pushes each changed submodule first, then the root, which records the new
# submodule commits.
commit_prepared() {
    local section="$1" p
    if $DRY_RUN; then
        for p in "${SUBMODULES[@]}"; do
            echo "    would commit and push $p if it changed"
        done
        echo "    would commit and push the root repo"
        ok "Dry run finished. Nothing was changed."
        return
    fi

    local changed=0
    for p in "${REPO_PATHS[@]}"; do
        if [ -n "$(git -C "$p" status --porcelain)" ]; then
            [ "$changed" = 1 ] || say "These files changed:"
            changed=1
            echo "  == $(name_of "$p")"
            git -C "$p" status --short | sed 's/^/     /'
        fi
    done
    if [ "$changed" = 0 ]; then
        # A rerun after a finished prepare: the version, the build, CHANGES.md
        # and the notes are all committed already.
        echo
        ok "$TAG is already prepared; nothing to commit."
        prepare_next_steps "$section"
        return
    fi

    read -p "Commit and push these on $WORK_BRANCH? (y/N): " -n 1 -r
    echo
    [[ $REPLY =~ ^[Yy]$ ]] || die "stopped before committing. The changes are still in your working copies."

    for p in "${SUBMODULES[@]}"; do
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
    ok "Prepared $TAG."
    prepare_next_steps "$section"
}

# prepare_next_steps section: prints what to do next, with the publish
# command ready to copy. The release name comes from the CHANGES.md heading
# (## vX.Y.Z - Release Name - Short Name (date)), and the script path is the
# one it was started with, so the command works from the same folder.
prepare_next_steps() {
    local name
    say "Next:"
    echo "  1. Run make test-all in build/ and review the gold files; commit and push them."
    echo "  2. Publish (try --dry-run first):"
    echo
    if $FULL; then
        name="$(printf '%s\n' "$1" | head -1 | sed -E -e 's/^## v[0-9.]+ - //' -e 's/ \([^)]*\)$//')"
        echo "     $0 publish $VER \"$name\""
    else
        echo "     $0 publish $VER"
    fi
    echo
}

#================================================
# publish
#================================================

# Go settings for publish: build each module on its own (no go.work).
# Downloads go through the normal Go proxy, which fetches a new tag from
# GitHub the first time it is asked and serves old tags exactly as they
# were first recorded. (Fetching straight from GitHub fails on tags that
# were moved after the proxy saw them, such as the sdk's v6.7.0.) Only the
# checksum database is skipped for TrueBlocks modules, because it may not
# know a tag made seconds ago; go.sum still records every checksum.
go_env() {
    GOWORK=off GONOSUMDB="github.com/TrueBlocks/*" GOFLAGS=-mod=mod "$@"
}

# The go.mod files of a repo
# go_mods_of repo: the go.mod files that belong to a repo. For the root,
# only its own (such as dev-tools/freshenKnown), not those of its submodules.
go_mods_of() {
    if [ "$1" = "." ]; then
        git ls-files -- '*go.mod' | grep -v -e '/node_modules/' -e '/vendor/' | sort
    else
        find "$1" -name go.mod -not -path '*/node_modules/*' -not -path '*/vendor/*' | sort
    fi
}

# repo_state path: done (tag on GitHub at HEAD), pushtag (tag only on this
# machine, at HEAD), todo (no tag anywhere). Anything else stops.
repo_state() {
    local p="$1" n head lt rt
    n="$(name_of "$p")"
    head="$(git -C "$p" rev-parse HEAD)"
    lt="$(local_tag_commit "$p")"
    rt="$(remote_tag_commit "$p")"
    if [ -n "$rt" ]; then
        [ "$rt" = "$head" ] || die "$n has a $TAG tag on GitHub that is not at its $WORK_BRANCH"
        [ -z "$lt" ] || [ "$lt" = "$head" ] || die "$n has a local $TAG tag that is not at its $WORK_BRANCH"
        echo done
    elif [ -n "$lt" ]; then
        [ "$lt" = "$head" ] || die "$n has a local $TAG tag that is not at its $WORK_BRANCH"
        echo pushtag
    else
        echo todo
    fi
}

# Points every go.mod in a repo at the TrueBlocks modules tagged so far.
point_go_mods() {
    local p="$1" mod dir m
    shift
    for mod in $(go_mods_of "$p"); do
        dir="$(dirname "$mod")"
        local changed=0
        for m in "$@"; do
            if grep -Eq "^[[:space:]]*(require[[:space:]]+)?$m[[:space:]]" "$mod"; then
                if $DRY_RUN; then
                    echo "    would run in $dir: go get $m@$TAG"
                else
                    (cd "$dir" && go_env go get "$m@$TAG") \
                        || die "go get $m@$TAG failed in $dir"
                fi
                changed=1
            fi
        done
        if [ "$changed" = 1 ]; then
            if $DRY_RUN; then
                echo "    would run in $dir: go mod tidy"
            else
                (cd "$dir" && go_env go mod tidy) || die "go mod tidy failed in $dir"
            fi
        fi
    done
}

# Builds every Go module in a repo on its own, without go.work.
build_alone() {
    local p="$1" mod dir
    for mod in $(go_mods_of "$p"); do
        dir="$(dirname "$mod")"
        if $DRY_RUN; then
            echo "    would build $dir without go.work"
        else
            (cd "$dir" && go_env go build -o /dev/null ./... > /dev/null) \
                || die "$dir does not build on its own. Nothing in $(name_of "$p") was committed or tagged; any go.mod changes are left uncommitted for you to look at."
        fi
    done
}

# Moves main forward to HEAD, tags it and pushes. git refuses to move
# main unless it only moves forward; nothing is ever forced.
release_repo() {
    local p="$1" n="$2" state="$3"
    if [ "$state" != pushtag ]; then
        run git -C "$p" push -q origin "HEAD:refs/heads/$WORK_BRANCH" \
            || die "could not push the $WORK_BRANCH branch of $n"
        run git -C "$p" push -q origin HEAD:refs/heads/main \
            || die "could not move main forward to $WORK_BRANCH in $n (does main have commits that $WORK_BRANCH lacks?)"
        run git -C "$p" tag -a "$TAG" -m "$TITLE" HEAD \
            || die "could not tag $n"
    fi
    run git -C "$p" push -q origin "refs/tags/$TAG" \
        || die "could not push the tag of $n. It exists on this machine; run publish again."
    # keep a local main branch in step, but only if that moves it forward
    if ! $DRY_RUN && git -C "$p" show-ref --verify -q refs/heads/main; then
        if git -C "$p" merge-base --is-ancestor main HEAD; then
            git -C "$p" update-ref refs/heads/main HEAD
        else
            say "  note: $n's local main has commits that are not released; left as it is"
        fi
    fi
}

do_publish() {
    say "Checking tools..."
    for t in git go; do
        command -v "$t" > /dev/null || die "'$t' is not installed"
    done

    # every submodule must have a place in the order
    local p q found
    for p in "${SUBMODULES[@]}"; do
        found=0
        for q in "${PUBLISH_ORDER[@]}"; do [ "$p" = "$q" ] && found=1; done
        [ "$found" = 1 ] || die "the submodule $p is not in PUBLISH_ORDER in this script"
    done
    for q in "${PUBLISH_ORDER[@]}"; do
        [ -d "$q" ] || die "$q is in PUBLISH_ORDER but is not a submodule"
    done

    # the Go modules other repos ask for, and their major version
    local chifra_mod sdk_mod major
    chifra_mod="$(awk '/^module /{print $2}' chifra/go.mod)"
    sdk_mod="$(awk '/^module /{print $2}' sdk/go.mod)"
    major="${VER%%.*}"
    [[ "$chifra_mod" == */v"$major" ]] && [[ "$sdk_mod" == */v"$major" ]] \
        || die "the module paths ($chifra_mod, $sdk_mod) do not end in /v$major. A new major version needs work by hand."

    check_newer_than_last_tag
    check_version_files

    if $FULL; then
        say "Checking the release notes..."
        [ -s "$NOTES" ] || die "$NOTES is missing or empty (prepare writes it)"
        git ls-files --error-unmatch "$NOTES" > /dev/null 2>&1 || die "$NOTES is not committed"
    fi

    say "Checking every repo (this fetches from GitHub)..."
    local states=() s seen_todo=0 all_done=1
    for p in "${PUBLISH_ORDER[@]}" "."; do
        check_repo "$p" ahead-ok
        s="$(repo_state "$p")"
        if [ "$s" = done ]; then
            [ "$seen_todo" = 0 ] || die "$(name_of "$p") is tagged but a repo before it is not. Look before going on."
        else
            seen_todo=1
            all_done=0
            git -C "$p" merge-base --is-ancestor origin/main HEAD \
                || die "$(name_of "$p")'s main has commits that $WORK_BRANCH lacks. Merge them into $WORK_BRANCH first."
        fi
        states+=("$s")
        say "  $(name_of "$p"): on $WORK_BRANCH, clean, in step, $s"
    done
    if [ "$all_done" = 1 ]; then
        ok "Every repo already has $TAG. Nothing to do."
        return
    fi

    ok "All checks passed."
    echo
    say "The plan, in this order:"
    local i=0
    for p in "${PUBLISH_ORDER[@]}" "."; do
        case "${states[$i]}" in
            done)    echo "  $(name_of "$p"): already released, skipped" ;;
            pushtag) echo "  $(name_of "$p"): push the $TAG tag made earlier" ;;
            todo)
                if [ "$p" = "." ]; then
                    echo "  $(name_of "$p"): record the new submodule commits, move main forward, tag $TAG, push"
                else
                    echo "  $(name_of "$p"): point go.mod at new tags, build alone, commit, move main forward, tag $TAG, push"
                fi ;;
        esac
        i=$((i + 1))
    done
    echo "  The root's tag message is: $TITLE"
    if $FULL; then
        echo "  Pushing it starts the GitHub release, with notes from $NOTES."
    else
        echo "  Tag only: GitHub makes no release."
    fi
    echo

    if ! $DRY_RUN; then
        read -p "Did make test-all pass on this code? (y/N): " -n 1 -r
        echo
        [[ $REPLY =~ ^[Yy]$ ]] || die "stopped. Run the tests first."
        read -p "Publish $TAG as above? (y/N): " -n 1 -r
        echo
        [[ $REPLY =~ ^[Yy]$ ]] || die "stopped. Nothing was changed."
    fi

    # The submodules, in order. TAGGED is the Go modules tagged so far,
    # which the repos after them are pointed at.
    local tagged=() n
    i=0
    for p in "${PUBLISH_ORDER[@]}"; do
        n="$(name_of "$p")"
        s="${states[$i]}"
        i=$((i + 1))
        if [ "$s" = done ]; then
            say "$n: already released"
        else
            say "$n:"
            if [ "$s" = todo ]; then
                [ ${#tagged[@]} -eq 0 ] || point_go_mods "$p" "${tagged[@]}"
                build_alone "$p"
                if ! $DRY_RUN && [ -n "$(git -C "$p" status --porcelain)" ]; then
                    git -C "$p" add -A
                    git -C "$p" commit -q -m "Points go.mod at $TAG"
                fi
            fi
            release_repo "$p" "$n" "$s"
            ok "  $n: released $TAG"
        fi
        [ "$p" = chifra ] && tagged+=("$chifra_mod")
        [ "$p" = sdk ] && tagged+=("$sdk_mod")
    done

    # The root last: point its own go.mods at the new tags, record the
    # submodule commits, then the same steps.
    n="$(name_of ".")"
    s="${states[$i]}"
    say "$n:"
    if [ "$s" = todo ]; then
        point_go_mods "." "${tagged[@]}"
        build_alone "."
        if ! $DRY_RUN && [ -n "$(git status --porcelain)" ]; then
            git add -A
            git commit -q -m "Points go.mod and the submodules at $TAG"
        fi
    fi
    release_repo "." "$n" "$s"
    ok "  $n: released $TAG"

    echo
    if $DRY_RUN; then
        ok "Dry run finished. Nothing was changed."
    else
        ok "Published $TAG."
        if $FULL; then
            watch_release
        else
            say "Tag only: main has moved forward in every repo; there is no GitHub release to wait for."
        fi
    fi
}

# open_url url: opens a web page, or says to open it
open_url() {
    if command -v open > /dev/null; then
        open "$1" || say "  open $1"
    elif command -v xdg-open > /dev/null; then
        xdg-open "$1" || say "  open $1"
    else
        say "  open $1"
    fi
}

# watch_release: opens the GitHub run that builds the release, waits for it,
# then opens the release page. Everything is pushed by now, so Ctrl-C here
# only stops the watching.
watch_release() {
    local gh_repo="TrueBlocks/trueblocks-core" url="https://github.com/TrueBlocks/trueblocks-core"
    local run_id="" tries=0
    say "Waiting for GitHub to start the release workflow..."
    while [ -z "$run_id" ] && [ "$tries" -lt 36 ]; do
        run_id="$(gh run list -R "$gh_repo" --workflow release.yml --branch "$TAG" --limit 1 \
            --json databaseId --jq '.[0].databaseId // empty' 2> /dev/null || true)"
        if [ -z "$run_id" ]; then
            sleep 5
            tries=$((tries + 1))
        fi
    done
    if [ -z "$run_id" ]; then
        say "Could not find the release workflow run; look for it here:"
        open_url "$url/actions/workflows/release.yml"
        say "  The release will be at $url/releases/tag/$TAG"
        return
    fi
    open_url "$url/actions/runs/$run_id"
    say "Waiting for the release to build (several minutes; Ctrl-C only stops the waiting)..."
    if gh run watch "$run_id" -R "$gh_repo" --exit-status --interval 15 > /dev/null 2>&1; then
        ok "The release is built."
        open_url "$url/releases/tag/$TAG"
        say "Check the title, the notes, the CHANGES.md link and the six downloads."
    else
        die "the release workflow failed: $url/actions/runs/$run_id"
    fi
}

case "$COMMAND" in
    prepare) do_prepare ;;
    publish) do_publish ;;
esac
