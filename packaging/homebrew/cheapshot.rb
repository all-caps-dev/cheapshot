class Cheapshot < Formula
  desc "On-device screenshot, video, and PDF OCR with redaction, for AI agents"
  homepage "https://github.com/all-caps-dev/cheapshot"
  url "https://github.com/all-caps-dev/cheapshot/releases/download/v0.6.6/cheapshot-v0.6.6-macos.zip"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"
  license "MIT"

  depends_on "jq"
  depends_on macos: :ventura

  def install
    bin.install "cheapshot"
  end

  def caveats
    <<~EOS
      Homebrew alone protects nothing: until cheapshot is connected to Claude Code,
      a pasted screenshot still goes to Claude as a picture. To connect it, or to
      check that it is connected, run:
        cheapshot setup
      Another app, such as Cursor or Codex: https://all-caps-dev.github.io/cheapshot/mcp/
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/cheapshot --version")
  end
end
