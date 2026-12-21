#!/usr/bin/env bash

#------------------------------------------------
# Name:    test-go.sh
# Purpose: Runs the Go tests: chifra's (with the integration tag), then
#          khedra's unless TB_NO_KHEDRA_TEST=true. Stops at the first
#          failure. Run by make test-go, and by test-all.sh before the
#          testRunner tests.

set -e

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

#------------------------------------------------
echo "Running chifra's Go tests..."
if ! (cd "${REPO_ROOT}/chifra" && TB_NO_PROVIDER_CHECK=true go test --tags integration ./...); then
    echo "Chifra tests failed."
    exit 1
fi

#------------------------------------------------
if [ "${TB_NO_KHEDRA_TEST}" != "true" ]; then
    echo "Running khedra's Go tests..."
    if ! (cd "${REPO_ROOT}/khedra" && TB_NO_PROVIDER_CHECK=true go test ./...); then
        echo "Khedra tests failed."
        exit 1
    fi
else
    echo "Skipping khedra's tests because TB_NO_KHEDRA_TEST is true."
fi
