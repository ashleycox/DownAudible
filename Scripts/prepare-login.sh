#!/bin/bash
set -euo pipefail

name="DownAudible Login"
item="$TARGET_BUILD_DIR/$WRAPPER_NAME/Contents/Library/LoginItems/$name.app"
mkdir -p "$item/Contents/MacOS"
parts=()
for arch in $ARCHS; do
    part="$TARGET_TEMP_DIR/login-$arch"
    xcrun swiftc -swift-version 6 -parse-as-library -O -target "$arch-apple-macosx$MACOSX_DEPLOYMENT_TARGET" \
        "$SRCROOT/Scripts/LoginItem.swift" -o "$part"
    parts+=("$part")
done
xcrun lipo -create "${parts[@]}" -output "$item/Contents/MacOS/$name"
cat > "$item/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$PRODUCT_BUNDLE_IDENTIFIER.login</string>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundleExecutable</key><string>$name</string>
    <key>CFBundleVersion</key><string>$CURRENT_PROJECT_VERSION</string>
    <key>CFBundleShortVersionString</key><string>$MARKETING_VERSION</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
if [[ "$CODE_SIGNING_ALLOWED" == YES ]]; then
    # File Provider can mark freshly built app bundles inside Documents.
    xattr -d com.apple.FinderInfo "$item" 2>/dev/null || true
    codesign --force --options runtime --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$item"
fi
