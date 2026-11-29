#!/usr/bin/env bash
# Packs mod/ into dist/cannonball.zip for local testing in BeamNG.drive.
# This only builds a local file. It never uploads or publishes anything.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
rm -f dist/cannonball.zip
(cd mod && zip -qr ../dist/cannonball.zip . -x '*.DS_Store')
echo "Built dist/cannonball.zip"
