#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="WatermarkStudio"
APP_BUNDLE="${PROJECT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
BUILD_DIR="${PROJECT_DIR}/build"
ICONSET_DIR="${BUILD_DIR}/AppIcon.iconset"

mkdir -p "${BUILD_DIR}"

echo "==> [1/4] Generating AppIcon.icns..."
clang -fobjc-arc -O2 \
  "${PROJECT_DIR}/Scripts/make_icon.m" \
  -o "${BUILD_DIR}/make_icon" \
  -framework Foundation \
  -framework CoreGraphics \
  -framework ImageIO \
  -framework UniformTypeIdentifiers

"${BUILD_DIR}/make_icon" "${PROJECT_DIR}/Resources/AppIcon.icns"
rm -rf "${ICONSET_DIR}" "${BUILD_DIR}/make_icon"

echo "==> [2/4] Assembling ${APP_NAME}.app bundle..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${PROJECT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"
cp "${PROJECT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
cp -R "${PROJECT_DIR}/UI" "${RESOURCES_DIR}/UI"

echo "==> [3/4] Compiling Universal macOS binary (arm64 + x86_64, macOS 13.0+)..."
clang -fobjc-arc -O2 -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 -Wall -Wextra -Wno-unused-parameter \
  "${PROJECT_DIR}/Sources/main.m" \
  "${PROJECT_DIR}/Sources/ImageEngine.m" \
  "${PROJECT_DIR}/Sources/WatermarkLibrary.m" \
  "${PROJECT_DIR}/Sources/PhotoSchemeHandler.m" \
  "${PROJECT_DIR}/Sources/AppDelegate.m" \
  -o "${MACOS_DIR}/${APP_NAME}" \
  -framework Cocoa \
  -framework WebKit \
  -framework CoreGraphics \
  -framework CoreImage \
  -framework ImageIO \
  -framework UniformTypeIdentifiers

echo "==> [4/4] Ad-hoc code signing ${APP_NAME}.app..."
codesign --force --deep --sign - "${APP_BUNDLE}"

echo "==> Success! Built: ${APP_BUNDLE}"
