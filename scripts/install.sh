#!/bin/bash
# Build, verify, replace and launch the copy in /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

source ./scripts/make_app.sh
swift scripts/Install.swift "$APP_DIR" /Applications
