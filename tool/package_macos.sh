#!/usr/bin/env bash
# Build both DMGs from a single signed universal Flutter release.
# Usage from the repository root: bash tool/package_macos.sh v1.2.3
set -euo pipefail

version=${1:?Pass the release tag or local build label}
if [[ ! "$version" =~ ^[a-zA-Z0-9._+-]+$ ]]; then
  echo "Invalid release label: $version" >&2
  exit 1
fi
source_app=build/macos/Build/Products/Release/getman.app
output=build/macos/installers
staging=$(mktemp -d "${TMPDIR:-/tmp}/getman-dmg.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT

# A hosted runner can report a busy device creating either architecture's
# image or reopening it for verification. Retry only the affected operation.
run_disk_image_command() {
  local attempt output status
  for attempt in 1 2 3; do
    if output=$(LC_ALL=C hdiutil "$@" 2>&1); then
      printf '%s\n' "$output"
      return 0
    else
      status=$?
    fi
    printf '%s\n' "$output" >&2
    if [[ $attempt == 3 ]]; then
      return "$status"
    fi
    case "$output" in
      *"Resource temporarily unavailable"*|*"hdiutil: $1 failed - Resource busy") ;;
      *) return "$status" ;;
    esac
    sleep "$attempt"
  done
}

codesign --verify --deep --strict "$source_app"
for arch in arm64 x86_64; do
  lipo "$source_app/Contents/MacOS/getman" -verify_arch "$arch"
done
mkdir -p "$output"
for arch in arm64 x86_64; do
  folder="$staging/$arch"
  app="$folder/getman.app"
  image="$output/getman-$version-macos-$arch.dmg"

  # ditto preserves resources, symlinks and each slice's original signature.
  mkdir "$folder"
  ditto --arch "$arch" "$source_app" "$app"
  ln -s /Applications "$folder/Applications"

  # Include native assets, media libraries and nested Sparkle helpers.
  find "$app" -type f -print0 | while IFS= read -r -d '' file; do
    kind=$(file -b "$file")
    if [[ "$kind" == Mach-O* && "$(lipo -archs "$file")" != "$arch" ]]; then
      echo "Expected only $arch in $file, found $kind" >&2
      exit 1
    fi
  done
  codesign --verify --deep --strict "$app"
  run_disk_image_command create -volname Getman -srcfolder "$folder" -ov -format ULMO "$image"
  run_disk_image_command verify "$image"
done
