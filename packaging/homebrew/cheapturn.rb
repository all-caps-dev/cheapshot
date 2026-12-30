class Cheapturn < Formula
  desc "On-device screenshot, video, and PDF OCR with redaction, for AI agents"
  homepage "https://cheapturn.app"
  url "https://github.com/all-caps-dev/cheapturn/releases/download/v0.6.6/cheapturn-v0.6.6-macos.zip"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"
  license "MIT"

  depends_on "jq"
  depends_on macos: :ventura

  def install
    bin.install "cheapturn"
    bin.install_symlink "cheapturn" => "cheapshot"
  end

  def caveats
    <<~EOS
      Homebrew alone protects nothing: until cheapturn is connected to Claude Code,
      a pasted screenshot still goes to Claude as a picture. To connect it, or to
      check that it is connected, run:
        cheapturn setup
      Another app, such as Cursor or Codex: https://docs.cheapturn.app/mcp/
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/cheapturn --version")
    assert_match version.to_s, shell_output("#{bin}/cheapshot --version")
  end
end
