#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MAC_SRC="$ROOT_DIR/src/AntigravityQuotaWidget.Mac/Sources"
TEST_SRC="$ROOT_DIR/tests/QuotaParserMacTests/main.swift"

ARCH="$(uname -m)"
if [[ "$ARCH" == "arm64" ]]; then
  TARGET="arm64-apple-macosx13.0"
else
  TARGET="x86_64-apple-macosx13.0"
fi

BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

swiftc -swift-version 6 -target "$TARGET" \
  -whole-module-optimization -parse-as-library -enable-testing \
  -emit-module -emit-object -module-name AntigravityQuotaCore \
  "$MAC_SRC/AntigravityQuotaCore"/*.swift \
  -o "$BUILD_DIR/AntigravityQuotaCore.o" \
  -emit-module-path "$BUILD_DIR/AntigravityQuotaCore.swiftmodule"

swiftc -swift-version 6 -target "$TARGET" \
  -I "$BUILD_DIR" -framework Foundation \
  "$BUILD_DIR/AntigravityQuotaCore.o" \
  "$MAC_SRC/AntigravityQuotaWidgetMac/QuotaFeed.swift" \
  "$TEST_SRC" \
  -o "$BUILD_DIR/QuotaParserMacTests"

"$BUILD_DIR/QuotaParserMacTests"
