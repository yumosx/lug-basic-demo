#!/bin/sh
# Offline test loop: tests/server.lua (an http.serve test double) and
# tests/client.lua (the httpx suite) run as two processes under the lug
# runner, talking to each other over localhost. Set LUGRUN to override the
# runner path.
set -e
cd "$(dirname "$0")/.."

lugrun="${LUGRUN:-../lug-lua-runner/lugrun}"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"; kill "$server" 2>/dev/null || true' EXIT

TEST_DIR="$dir" "$lugrun" tests/server.lua &
server=$!
TEST_DIR="$dir" "$lugrun" tests/client.lua
wait "$server"
