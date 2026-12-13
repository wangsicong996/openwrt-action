#!/bin/bash
# Local one-shot: prepare SDK, compile both package sets, assemble an image.
set -euo pipefail

DIR="$(dirname "$0")"
bash "$DIR/prepare-sdk.sh"
bash "$DIR/build-passwall.sh"
bash "$DIR/build-fchomo.sh"
bash "$DIR/assemble.sh"
