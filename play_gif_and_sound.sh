#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
PLAYER_PATH="${POKE_CHARGE_PLAYER:-$SCRIPT_DIR/build/poke-charge-play}"
if [[ ! -x "$PLAYER_PATH" ]]; then
    printf 'poke-charge: run make in %s first\n' "$SCRIPT_DIR" >&2
    exit 1
fi

export POKE_CHARGE_GIF="${POKE_CHARGE_GIF:-$SCRIPT_DIR/qwe.gif}"
export POKE_CHARGE_SOUND="${POKE_CHARGE_SOUND:-$SCRIPT_DIR/the-microsoft-sound.mp3}"
exec "$PLAYER_PATH"
