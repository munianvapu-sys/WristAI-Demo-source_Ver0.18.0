#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
if [[ "$(uname -s)" != Darwin ]]; then
    echo "This script requires macOS and the full Xcode app." >&2
    exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1 || ! xcodebuild -version >/dev/null 2>&1; then
    echo "Install Xcode, open it once, and select it in Xcode > Settings > Locations > Command Line Tools." >&2
    exit 1
fi

watch_sdk="$(xcrun --sdk watchos --show-sdk-version 2>/dev/null || true)"
if [[ -z "$watch_sdk" || "${watch_sdk%%.*}" -lt 26 ]]; then
    # Hosted macOS can default to an older Xcode even when a newer one is installed.
    for developer_dir in /Applications/Xcode*.app/Contents/Developer; do
        [[ -d "$developer_dir" ]] || continue
        candidate_sdk="$(DEVELOPER_DIR="$developer_dir" xcrun --sdk watchos --show-sdk-version 2>/dev/null || true)"
        if [[ -n "$candidate_sdk" && "${candidate_sdk%%.*}" -ge 26 ]]; then
            export DEVELOPER_DIR="$developer_dir"
            watch_sdk="$candidate_sdk"
            break
        fi
    done
fi
if [[ "${GITHUB_ACTIONS:-}" == true && ( -z "$watch_sdk" || "${watch_sdk%%.*}" -lt 26 ) ]]; then
    echo "A watchOS 26 or newer SDK is required for the Liquid Glass build." >&2
    exit 1
fi
xcodebuild -version
echo "watchOS SDK: ${watch_sdk:-unavailable}"

mkdir -p "$project_root/build"
run_dir="$(mktemp -d "$project_root/build/run.XXXXXX")"
echo "Build output: $run_dir"

# Compile actual shared source and run persistence/isolation checks before packaging.
xcrun swiftc Shared/ChatModels.swift Shared/ReplyFormatting.swift Shared/MediaModels.swift Shared/MediaClient.swift Shared/LibraryModels.swift Shared/DocumentModels.swift Shared/ProblemSearch.swift PhoneApp/OfficePackage.swift PhoneApp/DocumentImporter.swift Tests/ModelChecks.swift -o "$run_dir/model-checks"
"$run_dir/model-checks"

build_args=(
    -project WristAI.xcodeproj
    -scheme WristAIPhone
    -configuration Release
    -destination 'generic/platform=iOS'
    -derivedDataPath "$run_dir/DerivedData"
    CODE_SIGNING_ALLOWED=NO
    CODE_SIGNING_REQUIRED=NO
    CODE_SIGN_IDENTITY=
    ONLY_ACTIVE_ARCH=NO
)
xcodebuild "${build_args[@]}" build 2>&1 | tee "$run_dir/xcodebuild.log"

phone_app="$run_dir/DerivedData/Build/Products/Release-iphoneos/WristAIPhone.app"
if [[ ! -d "$phone_app" ]]; then
    echo "Missing iPhone app bundle: $phone_app" >&2
    exit 1
fi
mkdir -p "$run_dir/package/Payload"
staged_phone="$run_dir/package/Payload/WristAIPhone.app"
/usr/bin/ditto "$phone_app" "$staged_phone"
staged_watch="$staged_phone/Watch/WristAIWatch.app"

plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist"
}

validate_device_binary() {
    local app=$1 platform=$2
    shift 2
    if [[ ! -d "$app" ]]; then
        echo "Missing app bundle: $app. The IPA will not be packaged." >&2
        return 1
    fi
    /usr/bin/plutil -lint "$app/Info.plist"
    local executable binary archs arch build_info
    executable="$(plist_value "$app" CFBundleExecutable)"
    binary="$app/$executable"
    if [[ ! -x "$binary" ]]; then
        echo "Missing or non-executable app binary: $binary" >&2
        return 1
    fi
    archs="$(xcrun lipo -archs "$binary")"
    echo "$executable architectures: $archs"
    if ! xcrun lipo "$binary" -verify_arch "$@"; then
        echo "$executable must include these device architectures: $*" >&2
        return 1
    fi
    for arch in $archs; do
        build_info="$(xcrun vtool -arch "$arch" -show-build "$binary")"
        echo "$build_info"
        if ! awk -v expected="$platform" '$1 == "platform" && toupper($2) == expected { found = 1 } END { exit !found }' <<< "$build_info"; then
            echo "$executable ($arch) is not built for device platform $platform." >&2
            return 1
        fi
    done
}

validate_device_binary "$staged_phone" IOS arm64
validate_device_binary "$staged_watch" WATCHOS arm64 arm64_32

phone_id="$(plist_value "$staged_phone" CFBundleIdentifier)"
watch_id="$(plist_value "$staged_watch" CFBundleIdentifier)"
companion_id="$(plist_value "$staged_watch" WKCompanionAppBundleIdentifier)"
if [[ "$phone_id" != "$companion_id" || "$watch_id" != "$phone_id".* ]]; then
    echo "Watch bundle identifiers do not match the iPhone app." >&2
    exit 1
fi
if [[ "$(plist_value "$staged_watch" WKApplication)" != true ]]; then
    echo "Watch bundle is missing the single-target watchOS marker WKApplication." >&2
    exit 1
fi
for key in CFBundleVersion CFBundleShortVersionString; do
    if [[ "$(plist_value "$staged_phone" "$key")" != "$(plist_value "$staged_watch" "$key")" ]]; then
        echo "iPhone and Watch bundles have different $key values." >&2
        exit 1
    fi
done
echo "Verified paired device bundles: $phone_id and $watch_id, build $(plist_value "$staged_watch" CFBundleVersion)"

(
    cd "$run_dir/package"
    /usr/bin/zip -qry "$run_dir/WristAI-Demo-unsigned.ipa" Payload
)
/usr/bin/unzip -t "$run_dir/WristAI-Demo-unsigned.ipa"
echo
echo "IPA: $run_dir/WristAI-Demo-unsigned.ipa"
echo "Unsigned device build, containing Payload/WristAIPhone.app/Watch/WristAIWatch.app."
echo "Send the IPA to the Windows user for WatchBridge signing and installation."
