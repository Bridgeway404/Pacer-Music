#!/bin/bash
# Prepares the Xcode project and opens it. Run on a Mac:  ./ios/setup.sh
# Safe to run again after every update: your signing team is kept.
#   --no-open   generate only (used by CI)
set -euo pipefail
cd "$(dirname "$0")"
XCODEGEN_VERSION=2.44.1

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "Xcode is missing or not set up. Install it from the App Store, open it once, then run:"
  echo "  sudo xcode-select -s /Applications/Xcode.app && sudo xcodebuild -license accept"
  exit 1
fi
# Read everything first: xcodebuild crashes if its output is cut off early.
VERSION=$(xcodebuild -version)
MAJOR=$(sed -nE '1s/[^0-9]*([0-9]+).*/\1/p' <<< "$VERSION")
if [ "$MAJOR" -lt 16 ]; then echo "Pacer needs Xcode 16 or later; this Mac has Xcode $MAJOR."; exit 1; fi

# XcodeGen: use an installed copy, else a private one that needs no Homebrew.
if command -v xcodegen >/dev/null; then
  XCODEGEN=xcodegen
else
  XCODEGEN=.tools/xcodegen/bin/xcodegen
  if [ ! -x "$XCODEGEN" ]; then
    echo "Downloading XcodeGen ${XCODEGEN_VERSION}..."
    mkdir -p .tools
    curl -fsSL -o .tools/xcodegen.zip \
      "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip"
    unzip -qo .tools/xcodegen.zip -d .tools
  fi
fi

# Remember the team and bundle ID chosen in Xcode; regenerating would drop them.
PROJECT=Pacer.xcodeproj/project.pbxproj
if [ -f "$PROJECT" ]; then
  TEAM=$(sed -nE 's/.*DEVELOPMENT_TEAM = "?([A-Z0-9]{10})"?;.*/\1/p' "$PROJECT" | awk 'NR==1')
  BUNDLE=$(sed -nE 's/.*PRODUCT_BUNDLE_IDENTIFIER = "?([^";]+)"?;.*/\1/p' "$PROJECT" | grep -vE '\.(tests|uitests)$|\$' | awk 'NR==1' || true)
  if [ -n "$TEAM" ]; then
    { echo "DEVELOPMENT_TEAM = $TEAM"; [ -n "$BUNDLE" ] && echo "PACER_BUNDLE_ID = $BUNDLE"; } > Local.xcconfig
  fi
fi

"$XCODEGEN" generate --spec project.yml --project .
if [ "${1:-}" != "--no-open" ]; then
  open Pacer.xcodeproj
  echo "Opened in Xcode. Next: docs/INSTALL.md, step 3."
fi
