cask "open-caffeine" do
  version "1.2.0"
  sha256 "354b7616a05ab94602a9e80a7ca54f0a967f8a9545db859033605681bd760431"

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
