cask "open-caffeine" do
  version "1.5.3"
  sha256 "2030cb0bd15822ec55723f9a8be893f22d1a530575e1a0dba99da4f4a03640da"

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
              args:       ["-c", '[ ! -x "$0" ] || exec "$0" --remove-system-items --if-uninstalling',
                           "#{appdir}/Open Caffeine.app/Contents/MacOS/Open Caffeine"],
            }

  zap script: {
        executable: "/bin/sh",
        args:       ["-c", '[ ! -x "$0" ] || exec "$0" --remove-everything',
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
