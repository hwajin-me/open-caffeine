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

  # Homebrew runs this on upgrade and reinstall too, where the app keeps the lid
  # helper's approval; it finds out by itself (see CommandLineMode.swift). The shell is
  # there because a missing script, if the app was deleted by hand, is an error.
  uninstall quit:   "com.opencaffeine.OpenCaffeine",
            script: {
              executable: "/bin/sh",
              args:       ["-c", '[ ! -x "\$0" ] || exec "\$0" --remove-system-items --if-uninstalling',
                           "#{appdir}/Open Caffeine.app/Contents/MacOS/Open Caffeine"],
            }

  zap script: {
        executable: "/bin/sh",
        args:       ["-c", '[ ! -x "\$0" ] || exec "\$0" --remove-everything',
                     "#{appdir}/Open Caffeine.app/Contents/MacOS/Open Caffeine"],
      },
      trash:  [
        "~/Library/Application Support/com.opencaffeine.OpenCaffeine",
        "~/Library/Caches/com.opencaffeine.OpenCaffeine",
        "~/Library/HTTPStorages/com.opencaffeine.OpenCaffeine",
        "~/Library/HTTPStorages/com.opencaffeine.OpenCaffeine.binarycookies",
        "~/Library/Preferences/com.opencaffeine.OpenCaffeine.plist",
        "~/Library/Saved Application State/com.opencaffeine.OpenCaffeine.savedState",
      ]
end
CASK
echo "✓ $OUT: $VERSION ($SHA)"
