#!/usr/bin/env bash
# Builds "Delivery Hub.app" into ./build.
#
#   scripts/build-app.sh                       # ad-hoc signed, for your own Mac
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/build-app.sh
#                                              # signed for sharing (then notarize, see README)
#
# Any arguments are passed on to `swift build`. The Homebrew formula passes --disable-sandbox,
# since SwiftPM can't sandbox its manifest build inside Homebrew's own build sandbox.
set -euo pipefail

cd "$(dirname "$0")/.."
APP="build/Delivery Hub.app"
IDENTITY="${SIGN_IDENTITY:--}"

# With the macOS 27 SDK, SwiftUI's @State is a macro, expanded by a compiler plugin
# (SwiftUIMacros) that comes with Xcode but not with the Command Line Tools: with just those,
# every @State in the app fails to build. So when the selected developer tools (xcode-select, or
# DEVELOPER_DIR) lack the plugin, build with an installed Xcode instead, or say what to do.
# swift build takes the SDK of the selected tools whatever SDKROOT says, and Homebrew sets
# SDKROOT (and has its xcrun shim answer for Xcode when the formula needs Xcode), so ask
# /usr/bin/xcrun for that SDK. Xcode keeps the plugin in the SDK's platform folder, where the
# compiler looks for it, as it does in the toolchain.
SELECTED_SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
if grep -qs '"StateMacro"' "$SELECTED_SDK"/System/Library/Frameworks/SwiftUICore.framework/Modules/SwiftUICore.swiftmodule/*.swiftinterface \
  && [[ ! -e "$SELECTED_SDK/../../usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ]] \
  && [[ ! -e "$(dirname "$(dirname "$(/usr/bin/xcrun --find swiftc)")")/lib/swift/host/plugins/libSwiftUIMacros.dylib" ]]; then
  XCODE=""
  while IFS= read -r CANDIDATE; do
    if [[ -e "$CANDIDATE/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ]]; then
      XCODE="$CANDIDATE"
      break
    fi
  done < <(echo /Applications/Xcode.app; mdfind "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'" 2>/dev/null || true)
  if [[ -n "$XCODE" ]]; then
    echo "note: building with $XCODE: the selected Command Line Tools can't expand SwiftUI's @State" >&2
    export DEVELOPER_DIR="$XCODE/Contents/Developer"
  else
    # Before giving up, a one-view test build, in case the compiler finds the plugin elsewhere.
    PROBE="$(mktemp -d -t deliveryhub-probe)"
    printf 'import SwiftUI\nstruct Probe: View {\n  @State private var on = false\n  var body: some View { Toggle("", isOn: $on) }\n}\n' > "$PROBE/Probe.swift"
    PROBE_OUTPUT="$(/usr/bin/xcrun swiftc -typecheck -sdk "$SELECTED_SDK" -module-cache-path "$PROBE/cache" "$PROBE/Probe.swift" 2>&1 || true)"
    rm -rf "$PROBE"
    if [[ "$PROBE_OUTPUT" == *SwiftUIMacros* ]]; then
      cat >&2 <<'EOF'
error: building Delivery Hub with the macOS 27 SDK needs Xcode, not just the Command Line Tools.
SwiftUI's @State is a macro in that SDK, and the compiler plugin that expands it (SwiftUIMacros)
comes with Xcode only. Install Xcode from the App Store and build again: this script finds it
even if xcode-select still points at the Command Line Tools. Or download the app, which needs
neither: https://github.com/neteinstein/DeliveryTracking/releases/latest/download/Delivery-Hub.dmg
EOF
      exit 1
    fi
  fi
fi

# UNIVERSAL=1 builds for Apple silicon and Intel (needs full Xcode, not just the command line tools).
ARCH_FLAGS=()
if [[ "${UNIVERSAL:-0}" == "1" ]]; then ARCH_FLAGS=(--arch arm64 --arch x86_64); fi

swift build -c release --product DeliveryHub ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} "$@"
BIN="$(swift build -c release --product DeliveryHub ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} "$@" --show-bin-path)/DeliveryHub"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DeliveryHub"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Not sandboxed and with nothing that needs an entitlement: the network and the login
# keychain are open to any app outside the sandbox.
if [[ "$IDENTITY" == "-" ]]; then
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
fi

echo "Built $APP"
