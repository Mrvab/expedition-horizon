#!/usr/bin/env bash
# Expedition Horizon: Open-World Driving, Exploration & Survival Sandbox
# Cross-platform launcher for Linux & macOS (requires Godot 4.7 Standard)
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR"

find_godot() {
    if [ -n "${GODOT_BIN:-}" ] && [ -x "$GODOT_BIN" ]; then
        printf '%s\n' "$GODOT_BIN"
        return 0
    fi
    if [ -x "$DIR/godot" ]; then
        printf '%s\n' "$DIR/godot"
        return 0
    fi
    for candidate in godot4 godot; do
        if command -v "$candidate" >/dev/null 2>&1; then
            command -v "$candidate"
            return 0
        fi
    done
    # macOS standard install paths
    for mac_app in \
        "/Applications/Godot.app/Contents/MacOS/Godot" \
        "$HOME/Applications/Godot.app/Contents/MacOS/Godot"
    do
        if [ -x "$mac_app" ]; then
            printf '%s\n' "$mac_app"
            return 0
        fi
    done
    return 1
}

GODOT="$(find_godot || true)"
if [ -z "$GODOT" ]; then
    echo "Error: Godot 4.7 executable not found." >&2
    echo "" >&2
    echo "Please install Godot Engine 4.7 (Standard / GDScript edition):" >&2
    echo "  - Download: https://godotengine.org/download" >&2
    echo "  - macOS (Homebrew): brew install --cask godot" >&2
    echo "  - Or set GODOT_BIN=/path/to/godot and re-run ./run_game.sh" >&2
    exit 1
fi

echo "=========================================================="
echo " Expedition Horizon (Sandbox Stage)"
echo " Using Godot: $("$GODOT" --version 2>/dev/null || echo "$GODOT")"
echo "=========================================================="

# Fresh clones do not include .godot/ cache; import assets automatically on first run
if [ ! -d "$DIR/.godot/imported" ]; then
    echo "First-time setup: importing 3D models, audio, and shaders into .godot/..."
    "$GODOT" --headless --path "$DIR" --import
fi

exec "$GODOT" --path "$DIR" --rendering-method forward_plus "$@"
