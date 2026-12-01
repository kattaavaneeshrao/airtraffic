class Airtraffic < Formula
  desc "Track per-app network data usage on macOS"
  homepage "https://github.com/uvniche/airtraffic"
  url "https://github.com/uvniche/airtraffic/releases/download/rolling/airtraffic-macos-universal.tar.gz"
  version "1.0.0"
  sha256 "92fab00f9f0d485623f5d0026bbcd3c79e1f1e9622cec34f19a8aadf209116e0"
  license "MIT"
  revision 7

  depends_on macos: :ventura

  def install
    bin.install "airtraffic"
  end

  test do
    assert_match "AirTraffic", shell_output("#{bin}/airtraffic help")
  end
end
