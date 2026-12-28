#!/usr/bin/env bash

#------------------------------------------------
# Name:    test-all.sh
# Purpose: This script sets up the build environment,
#          builds the project, and runs the tests.

set -e

#------------------------------------------------
# Assumes we start in the ./build folder
cd ..
REPO_ROOT=$(pwd)
BUILD_FOLDER="${REPO_ROOT}/build"
DEST_FOLDER="${HOME}/Library/Application Support/TrueBlocks/config/mainnet"
if [[ ! -d "${DEST_FOLDER}" ]]; then
    DEST_FOLDER="${HOME}/.local/share/trueblocks/config/mainnet"
fi

#------------------------------------------------
# The tests need the repo's names_custom.tab, not the user's own. Set the
# user's file aside, put the test file in place, and put the user's file
# back on any exit (success, failure, Control+C, kill). If the backup is
# already there, an earlier run never restored it: the backup is the user's
# file, so it is never overwritten.
CUSTOM_NAMES="${DEST_FOLDER}/names_custom.tab"
CUSTOM_BACKUP="${DEST_FOLDER}/names_custom.tab.test-all-backup"

restore_custom_names() {
    if [[ -f "${CUSTOM_BACKUP}" ]]; then
        mv -f "${CUSTOM_BACKUP}" "${CUSTOM_NAMES}"
        echo "Restored your names_custom.tab."
    fi
}

mkdir -p "${DEST_FOLDER}"
if [[ -f "${CUSTOM_BACKUP}" ]]; then
    echo "Found ${CUSTOM_BACKUP} from an earlier run that did not finish."
    echo "Keeping it as your names_custom.tab; it will be restored at the end."
elif [[ -f "${CUSTOM_NAMES}" ]]; then
    mv "${CUSTOM_NAMES}" "${CUSTOM_BACKUP}"
fi
trap restore_custom_names EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
cp -f "${REPO_ROOT}/src/other/install/names/names_custom.tab" "${CUSTOM_NAMES}"

#------------------------------------------------
echo "Installing config files..."
INSTALL="${REPO_ROOT}/build/other/install"
make -C "${INSTALL}"

#------------------------------------------------
# If these variables are not set, we do go test...
if [ -z "${TB_TEST_ENABLED}" ] && [ -z "${TB_TEST_FILTER}" ]; then
    "${REPO_ROOT}/scripts/test-go.sh"
fi

#------------------------------------------------
echo "Reporting on the status of the tests submodule. No update..."
git -C "${REPO_ROOT}" submodule status tests

#------------------------------------------------
echo "Running CMake build process..."
cmake -S "${REPO_ROOT}/src" -B "${BUILD_FOLDER}"
make -C "${BUILD_FOLDER}" -j 8

#------------------------------------------------
echo "Copying necessary files for testing..."
cp -f "${REPO_ROOT}/src/other/install/names/names.tab" "${DEST_FOLDER}"
touch "${DEST_FOLDER}/names.tab"

#------------------------------------------------
echo "Running the tests with testRunner..."
(cd "${BUILD_FOLDER}" && TEST_MODE=true testRunner)

echo "Done..."
