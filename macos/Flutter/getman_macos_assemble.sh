#!/bin/sh
# Both the scheme's prepare action and Flutter Assemble verify the framework.
# Xcode 27's lipo accepts only one architecture per -verify_arch invocation.
set -eu

assemble="$FLUTTER_ROOT/packages/flutter_tools/bin/macos_assemble.sh"
case "$XCODE_VERSION_MAJOR:$ARCHS" in
  2700:*" "*)
    exec python3 "$PROJECT_DIR/../tool/scripting/macos_lipo_compat.py" run "$assemble" "$@"
    ;;
  *)
    exec "$assemble" "$@"
    ;;
esac
