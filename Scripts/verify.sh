#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

echo "=== BiliMac Verification Gates ==="
echo "Root: $ROOT_DIR"
echo ""

# ------------------------------------------------------------------------------
# Gate 1: Unit Tests (Packages/BiliWire, Packages/BiliAPI, Packages/BiliMedia)
# ------------------------------------------------------------------------------
echo "--- [Gate 1] Running unit tests ---"
TEST_PACKAGES=(
    "Packages/BiliWire"
    "Packages/BiliAPI"
    "Packages/BiliMedia"
)

for pkg in "${TEST_PACKAGES[@]}"; do
    echo "-> swift test ($pkg)"
    if ! (cd "$ROOT_DIR/$pkg" && swift test); then
        echo "[Gate 1] FAIL: swift test failed for $pkg"
        exit 1
    fi
done
echo "[Gate 1] PASS: All package unit tests passed."
echo ""

# ------------------------------------------------------------------------------
# Gate 2: Full Build (Root Package & BiliMacApp)
# ------------------------------------------------------------------------------
echo "--- [Gate 2] Running full build ---"
if ! (cd "$ROOT_DIR" && swift build); then
    echo "[Gate 2] FAIL: swift build failed."
    exit 1
fi
echo "[Gate 2] PASS: Full build succeeded."
echo ""

# ------------------------------------------------------------------------------
# Gate 3: Architecture Docs & Module Sync Check
# ------------------------------------------------------------------------------
echo "--- [Gate 3] Checking architecture docs and module sync ---"
gate3_failed=0

for doc in "AGENTS.md" "ARCHITECTURE.md"; do
    if [[ ! -f "$ROOT_DIR/$doc" ]]; then
        echo "Missing required file: $doc"
        gate3_failed=1
    fi
done

REQUIRED_MODULES=("BiliWire" "BiliAPI" "BiliMedia" "BiliDesign")
if [[ -f "$ROOT_DIR/ARCHITECTURE.md" ]]; then
    for module in "${REQUIRED_MODULES[@]}"; do
        if ! grep -qF "$module" "$ROOT_DIR/ARCHITECTURE.md"; then
            echo "ARCHITECTURE.md is missing module reference: $module"
            gate3_failed=1
        fi
    done
fi

if [[ "$gate3_failed" -ne 0 ]]; then
    echo "[Gate 3] FAIL: Architecture document check failed."
    exit 1
fi
echo "[Gate 3] PASS: AGENTS.md and ARCHITECTURE.md exist and reference all 4 modules."
echo ""

# ------------------------------------------------------------------------------
# Gate 4: Code Hygiene & Layer Boundary Check
# ------------------------------------------------------------------------------
echo "--- [Gate 4] Checking code hygiene ---"
gate4_failed=0

SCAN_PATHS=("App")
for src_dir in Packages/*/Sources; do
    if [[ -d "$src_dir" ]]; then
        SCAN_PATHS+=("$src_dir")
    fi
done

check_forbidden_pattern() {
    local label="$1"
    local pattern="$2"
    shift 2
    local paths=("$@")

    local rc=0
    local matches=""
    matches="$(grep -rnE -- "$pattern" "${paths[@]}" 2>&1)" || rc=$?

    if [[ "$rc" -eq 0 ]]; then
        echo "Forbidden pattern detected [$label]:"
        echo "$matches"
        gate4_failed=1
    elif [[ "$rc" -gt 1 ]]; then
        echo "Error scanning for [$label]:"
        echo "$matches"
        gate4_failed=1
    fi
}

check_forbidden_pattern "import UIKit" '(^|[[:space:]])import[[:space:]]+UIKit([^[:alnum:]_]|$)' "${SCAN_PATHS[@]}"
check_forbidden_pattern "import OpenGLES" '(^|[[:space:]])import[[:space:]]+OpenGLES([^[:alnum:]_]|$)' "${SCAN_PATHS[@]}"
check_forbidden_pattern "print(" '(^|[^[:alnum:]_])print\(' "${SCAN_PATHS[@]}"
check_forbidden_pattern "TODO(blocking)" 'TODO\(blocking\)' "${SCAN_PATHS[@]}"

NON_UI_PATHS=()
for non_ui_dir in "Packages/BiliWire/Sources" "Packages/BiliAPI/Sources"; do
    if [[ -d "$non_ui_dir" ]]; then
        NON_UI_PATHS+=("$non_ui_dir")
    fi
done

if [[ "${#NON_UI_PATHS[@]}" -gt 0 ]]; then
    check_forbidden_pattern "UI framework import in non-UI package (SwiftUI/AppKit)" '(^|[[:space:]])import[[:space:]]+(SwiftUI|AppKit)([^[:alnum:]_]|$)' "${NON_UI_PATHS[@]}"
fi

if [[ "$gate4_failed" -ne 0 ]]; then
    echo "[Gate 4] FAIL: Code hygiene check failed."
    exit 1
fi
echo "[Gate 4] PASS: No forbidden imports, print(, or TODO(blocking) found."
echo ""

echo "=== ALL 4 GATES PASSED ==="
