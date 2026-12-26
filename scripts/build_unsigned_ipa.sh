#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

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

echo "==> Cleaning previous package..."
rm -rf "${BUILD_DIR}/Payload"
rm -f "${OUTPUT_IPA}"
mkdir -p "${BUILD_DIR}/Payload"
trap 'rm -rf "${BUILD_DIR}/Payload"' EXIT

echo "==> Building unsigned iOS Release app..."
xcodebuild build \
  -quiet \
  -jobs 3 \
  -project "${PROJECT}" \
  -scheme "${SCHEME}" \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath "${DERIVED_DATA}" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  AD_HOC_CODE_SIGNING_ALLOWED=YES

APP_PATH="${DERIVED_DATA}/Build/Products/Release-iphoneos/${SCHEME}.app"

if [ ! -x "${APP_PATH}/${SCHEME}" ]; then
  echo "ERROR: ${APP_PATH} not found. Build failed."
  exit 1
fi

echo "==> Packaging Payload into ${OUTPUT_IPA}..."
cp -R "${APP_PATH}" "${BUILD_DIR}/Payload/"
(cd "${BUILD_DIR}" && zip -qr "$(basename "${OUTPUT_IPA}")" Payload)
unzip -tq "${OUTPUT_IPA}"

echo "==> Done! Unsigned IPA created at: ${OUTPUT_IPA}"
ls -lh "${OUTPUT_IPA}"
