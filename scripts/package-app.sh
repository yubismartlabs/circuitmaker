#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# The committed AVR bundle is sufficient for building. Rebuild it separately
# with npm ci and npm run build when changing engine/bridge.ts.
swift build -c release --arch arm64 --arch x86_64 -Xlinker -rpath -Xlinker @executable_path/../Frameworks
build_dir="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
app_dir="$PWD/dist/CircuitMaker.app"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources" "$app_dir/Contents/Frameworks"
cp "$build_dir/CircuitMaker" "$app_dir/Contents/MacOS/CircuitMaker"
ditto "$build_dir/CircuitMaker_CircuitMaker.bundle" "$app_dir/Contents/Resources/CircuitMaker_CircuitMaker.bundle"
if [ -d "$build_dir/PackageFrameworks" ]; then
    ditto "$build_dir/PackageFrameworks" "$app_dir/Contents/Frameworks"
fi
cp THIRD_PARTY_NOTICES.md "$app_dir/Contents/Resources/"
cat > "$app_dir/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>CircuitMaker</string>
<key>CFBundleIdentifier</key><string>app.circuitmaker.mac</string>
<key>CFBundleName</key><string>CircuitMaker</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>UTExportedTypeDeclarations</key>
<array><dict>
<key>UTTypeIdentifier</key><string>app.circuitmaker.component</string>
<key>UTTypeDescription</key><string>CircuitMaker Component</string>
<key>UTTypeConformsTo</key><array><string>public.data</string></array>
</dict></array>
</dict></plist>
EOF
codesign --force --deep --options runtime --sign "${SIGNING_IDENTITY:--}" "$app_dir"
echo "Created $app_dir"
