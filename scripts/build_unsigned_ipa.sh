#!/usr/bin/env bash
set -euo pipefail

PROJECT="LuminaCam.xcodeproj"
SCHEME="LuminaCam"
BUILD_DIR="build"
DERIVED_DATA="${BUILD_DIR}/DerivedData"
OUTPUT_IPA="${BUILD_DIR}/LuminaCam-unsigned.ipa"

echo "==> Generating Xcode project via XcodeGen..."
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen not found, installing via Homebrew..."
  brew install xcodegen
fi
xcodegen generate

echo "==> Cleaning previous build artifacts..."
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}/Payload"

echo "==> Building unsigned iOS Release app..."
xcodebuild build \
  -project "${PROJECT}" \
  -scheme "${SCHEME}" \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath "${DERIVED_DATA}" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  AD_HOC_CODE_SIGNING_ALLOWED=YES \
  | xcpretty || true

APP_PATH="${DERIVED_DATA}/Build/Products/Release-iphoneos/${SCHEME}.app"

if [ ! -d "${APP_PATH}" ]; then
  echo "ERROR: ${APP_PATH} not found. Build failed."
  exit 1
fi

echo "==> Packaging Payload into ${OUTPUT_IPA}..."
cp -R "${APP_PATH}" "${BUILD_DIR}/Payload/"
(cd "${BUILD_DIR}" && zip -qr "$(basename "${OUTPUT_IPA}")" Payload)
rm -rf "${BUILD_DIR}/Payload"

echo "==> Done! Unsigned IPA created at: ${OUTPUT_IPA}"
ls -lh "${OUTPUT_IPA}"
