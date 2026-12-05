#!/usr/bin/env bash
# Expedition Horizon: Export direct standalone executables for Linux, Windows & macOS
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
    echo "Place ./godot in the repo root, install godot4/godot on PATH, or set GODOT_BIN." >&2
    exit 1
fi

PACKAGE_ARCHIVES=false
TARGETS=()

for arg in "$@"; do
    case "$arg" in
        --package)
            PACKAGE_ARCHIVES=true
            ;;
        linux|windows|macos|all)
            if [ "$arg" = "all" ]; then
                TARGETS=("linux" "windows" "macos")
            else
                TARGETS+=("$arg")
            fi
            ;;
        -h|--help)
            cat <<'EOF'
Usage: ./build_executables.sh [--package] [linux] [windows] [macos] [all]

Exports direct standalone game executables into builds/:
  builds/linux/ExpeditionHorizon.x86_64
  builds/windows/ExpeditionHorizon.exe
  builds/macos/ExpeditionHorizon.app

Options:
  --package   Also create compressed release archives in builds/packages/
EOF
            exit 0
            ;;
        *)
            echo "Unknown argument: $arg" >&2
            exit 1
            ;;
    esac
done

if [ "${#TARGETS[@]}" -eq 0 ]; then
    TARGETS=("linux" "windows" "macos")
fi

VERSION_STR="$("$GODOT" --version 2>/dev/null || echo "4.7.stable")"
TEMPLATE_VER="$(printf '%s' "$VERSION_STR" | awk -F. '{print $1 "." $2 "." $3}')"
if [ -z "$TEMPLATE_VER" ] || [ "$TEMPLATE_VER" = ".." ]; then
    TEMPLATE_VER="4.7.stable"
fi

if [ "$(uname -s)" = "Darwin" ]; then
    TEMPLATE_DIR="$HOME/Library/Application Support/Godot/export_templates/$TEMPLATE_VER"
else
    TEMPLATE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates/$TEMPLATE_VER"
fi

if [ ! -d "$TEMPLATE_DIR" ] || [ -z "$(ls -A "$TEMPLATE_DIR" 2>/dev/null)" ]; then
    echo "Error: Godot export templates not found at: $TEMPLATE_DIR" >&2
    echo "Install Godot $TEMPLATE_VER export templates (Editor -> Manage Export Templates," >&2
    echo "or download Godot_v4.7-stable_export_templates.tpz from GitHub Releases)." >&2
    exit 1
fi

if [ ! -d "$DIR/.godot/imported" ]; then
    echo "Importing project assets into .godot/..."
    "$GODOT" --headless --path "$DIR" --import
fi

mkdir -p "$DIR/builds/linux" "$DIR/builds/windows" "$DIR/builds/macos"
: > "$DIR/builds/.gdignore"

export_target() {
    local target="$1"
    case "$target" in
        linux)
            echo "==> Exporting Linux (x86_64) executable..."
            "$GODOT" --headless --path "$DIR" --export-release "Linux" "$DIR/builds/linux/ExpeditionHorizon.x86_64"
            chmod +x "$DIR/builds/linux/ExpeditionHorizon.x86_64"
            ;;
        windows)
            echo "==> Exporting Windows (x86_64) executable..."
            "$GODOT" --headless --path "$DIR" --export-release "Windows Desktop" "$DIR/builds/windows/ExpeditionHorizon.exe"
            ;;
        macos)
            echo "==> Exporting macOS (universal) app bundle..."
            rm -rf "$DIR/builds/macos/ExpeditionHorizon.app"
            "$GODOT" --headless --path "$DIR" --export-release "macOS" "$DIR/builds/macos/ExpeditionHorizon.app"
            ;;
    esac
}

for target in "${TARGETS[@]}"; do
    export_target "$target"
done

if [ "$PACKAGE_ARCHIVES" = true ]; then
    PKG_DIR="$DIR/builds/packages"
    mkdir -p "$PKG_DIR"
    echo "==> Packaging release archives into builds/packages/..."
    for target in "${TARGETS[@]}"; do
        case "$target" in
            linux)
                cp -f "$DIR/LICENSE" "$DIR/builds/linux/LICENSE"
                tar -C "$DIR/builds/linux" -czf "$PKG_DIR/ExpeditionHorizon-Linux-x86_64.tar.gz" \
                    ExpeditionHorizon.x86_64 LICENSE
                ;;
            windows)
                cp -f "$DIR/LICENSE" "$DIR/builds/windows/LICENSE"
                (cd "$DIR/builds/windows" && zip -q -9 "$PKG_DIR/ExpeditionHorizon-Windows-x86_64.zip" \
                    ExpeditionHorizon.exe LICENSE)
                ;;
            macos)
                "$GODOT" --headless --path "$DIR" --export-release "macOS" "$PKG_DIR/ExpeditionHorizon-macOS-universal.zip"
                ;;
        esac
    done
    (cd "$PKG_DIR" && sha256sum ExpeditionHorizon-* > SHA256SUMS.txt)
fi

echo ""
echo "Export complete! Direct executables:"
for target in "${TARGETS[@]}"; do
    case "$target" in
        linux)   ls -lh "$DIR/builds/linux/ExpeditionHorizon.x86_64" ;;
        windows) ls -lh "$DIR/builds/windows/ExpeditionHorizon.exe" ;;
        macos)   du -sh "$DIR/builds/macos/ExpeditionHorizon.app" ;;
    esac
done
