#!/bin/zsh
# Runs the test suite with Xcode's toolchain, even if xcode-select points elsewhere.
set -e
cd "${0:A:h}/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift test "$@"
