#!/bin/bash
# Fabrique « Unharnessed Blood.app » dans dist/, signée localement. Rien n'est installé ni envoyé. La première
# fois, le moteur est téléchargé : voir scripts/moteur.txt.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$PATH"
blood test
version=$(sed -n 's/^ *version: "\([0-9.]*\)"$/\1/p' package.blood)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
mkdir -p dist
work=$(mktemp -d dist/.pack.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
app="$work/Unharnessed Blood.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
blood build -o "$app/Contents/MacOS/Unharnessed Blood"
cp assets/{Medium.ttf,Icones.otf,Marques.png,Origine.png,Fjord.webp,Glacier.png,OFL.txt,LICENSE-Lunicons,LICENSE-Icons,LICENSE-Unharnessed} LICENSE "$app/Contents/Resources/"
scripts/moteur.sh "$app/Contents/Resources/engine"
iconset="$work/AppIcon.iconset"
mkdir "$iconset"
for n in 16 32 128 256 512; do
  sips -z "$n" "$n" assets/AppIcon.png --out "$iconset/icon_${n}x${n}.png" >/dev/null
  sips -z "$((2 * n))" "$((2 * n))" assets/AppIcon.png --out "$iconset/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleName</key><string>Unharnessed Blood</string>
<key>CFBundleExecutable</key><string>Unharnessed Blood</string>
<key>CFBundleIdentifier</key><string>local.unharnessed.desktop.blood</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleDevelopmentRegion</key><string>fr</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Pour dicter un message au lieu de l’écrire.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Pour transformer ta voix en texte dans la zone de rédaction.</string>
</dict></plist>
EOF
plutil -lint "$app/Contents/Info.plist" >/dev/null
codesign -fs - "$app" 2>/dev/null
codesign --verify --deep --strict "$app"
dest="dist/Unharnessed Blood.app"
if [[ -e $dest ]]; then
  if /usr/sbin/lsof -t "$dest/Contents/MacOS/Unharnessed Blood" >/dev/null 2>&1; then
    echo "Ferme d'abord l'application en cours : $dest" >&2
    exit 1
  fi
  mv "$dest" "$work/precedente.app"
fi
mv "$app" "$dest"
echo "$dest · version $version · $(du -sh "$dest" | cut -f1)"
