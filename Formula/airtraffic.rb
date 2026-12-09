class Airtraffic < Formula
  desc "Track per-app network data usage on macOS"
  homepage "https://github.com/kattaavaneeshrao/airtraffic"
  url "https://github.com/kattaavaneeshrao/airtraffic/releases/download/rolling/airtraffic-macos-universal.tar.gz"
  version "1.0.0"
  sha256 "55718e14563f46050db19c5ee93c1892820d0e0c60922c798bb21a73c951f083"
  license "MIT"
  version_scheme 1

  depends_on macos: :ventura

  def install
    bin.install "airtraffic"
  end

  test do
    assert_match "AirTraffic", shell_output("#{bin}/airtraffic help")
  end
end
