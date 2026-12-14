#!/usr/bin/env bash
#
# Write Casks/open-caffeine.rb for a release zip. This repo doubles as its own
# Homebrew tap. Scripts/release.sh runs this after building the zip.
#
# Usage:  Scripts/update-cask.sh <version> <zip> [output file]
set -euo pipefail
cd "$(dirname "$0")/.."

[ $# -ge 2 ] || { echo "Usage: $0 <version> <zip> [output file]" >&2; exit 64; }
VERSION="$1"
SHA=$(shasum -a 256 "$2" | cut -d' ' -f1)
OUT="${3:-Casks/open-caffeine.rb}"

mkdir -p "$(dirname "$OUT")"
cat >"$OUT" <<CASK
cask "open-caffeine" do
  version "$VERSION"
  sha256 "$SHA"

  url "https://github.com/hwajin-me/open-caffeine/releases/download/v#{version}/Open-Caffeine-#{version}.zip"
  name "Open Caffeine"
  desc "Menu bar app that prevents sleep"
  homepage "https://github.com/hwajin-me/open-caffeine"

  livecheck do
    url "https://raw.githubusercontent.com/hwajin-me/open-caffeine/main/appcast.xml"
    strategy :sparkle, &:short_version
  end

  auto_updates true
  depends_on macos: :tahoe

  app "Open Caffeine.app"

  uninstall quit: "com.opencaffeine.OpenCaffeine"

  zap trash: [
    "~/Library/Application Support/com.opencaffeine.OpenCaffeine",
    "~/Library/Preferences/com.opencaffeine.OpenCaffeine.plist",
  ]
end
CASK
echo "✓ $OUT: $VERSION ($SHA)"
