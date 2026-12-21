#!/bin/zsh
# Generates TimelapseStudio.xcodeproj from project.yml (needs `brew install xcodegen`) and opens it with --open.
set -e
cd "${0:A:h}/.."
scripts/make-asset-catalog.sh
xcodegen generate --spec project.yml
[[ "$1" == "--open" ]] && open TimelapseStudio.xcodeproj
true
