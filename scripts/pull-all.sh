#!/usr/bin/env bash

#------------------------------------------------
# Name:    pull-all.sh
# Purpose: Pull develop in the root repo and in every submodule.
#          A repo that is not on develop, or would need a merge, is
#          reported and left alone; nothing is switched or forced.

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/.." || exit 1

REPOS=(".")
for p in $(git submodule status | awk '{print $2}'); do
    REPOS+=("$p")
done

failed=()
for p in "${REPOS[@]}"; do
    name="$p"
    [ "$p" = "." ] && name="the root repo"
    branch="$(git -C "$p" branch --show-current)"
    if [ "$branch" != "develop" ]; then
        echo -e "${RED}[pull-all]${NC} $name is on '$branch', not develop; skipped"
        failed+=("$name")
        continue
    fi
    if git -C "$p" pull -q --ff-only origin develop; then
        echo -e "${GREEN}[pull-all]${NC} $name: up to date with origin/develop"
    else
        echo -e "${RED}[pull-all]${NC} $name could not be pulled without a merge; look at it"
        failed+=("$name")
    fi
done

if [ ${#failed[@]} -gt 0 ]; then
    echo -e "${YELLOW}[pull-all]${NC} Not pulled: ${failed[*]}"
    exit 1
fi
