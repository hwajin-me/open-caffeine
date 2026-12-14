cask "open-caffeine" do
  version "1.3.0"
  sha256 "60fc85fe56221c7e0e04e7c07adaf1bbef732d2ad48bd7bf8418661eac669ece"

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

  zap trash: "~/Library/Preferences/com.opencaffeine.OpenCaffeine.plist"
end
