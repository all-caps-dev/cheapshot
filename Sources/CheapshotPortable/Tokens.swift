import Foundation

public enum Tokens {
    // Swift. Anthropic's documented image rule (platform.claude.com/docs/en/build-with-claude/vision,
    // "Resolution and token cost", and vision-coordinates, "How Claude resizes and pads images"):
    // an image costs ceil(w / 28) * ceil(h / 28) visual tokens, after Claude shrinks it to the
    // largest aspect-preserving size that fits both a long-edge limit and a visual-token limit.
    // Two tiers: high resolution (Claude 4.7 and later: 2576 px, 4784 tokens) and standard
    // (older models: 1568 px, 1568 tokens). cheapshot cannot see which model reads the image,
    // so it defaults to the tier of current Claude models; CHEAPSHOT_IMAGE_TIER=standard picks
    // the other.
    //
    // A PDF page is billed differently (platform.claude.com/docs/en/build-with-claude/pdf-support,
    // "Estimate your costs"): its image fits the standard tier on every model, and the text extracted
    // from the page is sent and billed beside it. See `pdfPage(width:height:text:)`.

    /// Pixel edge of one visual token (patch).
    static let patch = 28

    /// Anthropic's image resolution tiers.
    public enum Tier: String, Sendable {
        /// Claude 4.7 and later.
        case high
        /// Claude 4.6 and earlier.
        case standard

        public var maxEdge: Int { self == .high ? 2576 : 1568 }
        public var maxTokens: Int { self == .high ? 4784 : 1568 }

        /// `CHEAPSHOT_IMAGE_TIER` (`high` or `standard`, any case); anything else is `high`.
        public static func from(environment env: [String: String]) -> Tier {
            Tier(rawValue: (env["CHEAPSHOT_IMAGE_TIER"] ?? "").lowercased()) ?? .high
        }

        /// A non-empty `CHEAPSHOT_IMAGE_TIER` that names no tier, so the CLI can warn that it
        /// fell back to `high`; nil when the variable is unset, empty or valid.
        public static func unrecognised(in env: [String: String]) -> String? {
            guard let v = env["CHEAPSHOT_IMAGE_TIER"], !v.isEmpty, Tier(rawValue: v.lowercased()) == nil else { return nil }
            return v
        }
    }

    /// The tier `image(width:height:)` uses, read once from the environment.
    public static let tier = Tier.from(environment: ProcessInfo.processInfo.environment)

    /// Visual tokens an image costs after Claude's downscale, on the configured tier.
    public static func image(width: Int, height: Int) -> Int {
        image(width: width, height: height, tier: tier)
    }

    /// Visual tokens an image costs after Claude's downscale, on the given tier.
    public static func image(width: Int, height: Int, tier: Tier) -> Int {
        guard width > 0, height > 0 else { return 0 }
        let size = resizedSize(width: width, height: height, maxEdge: tier.maxEdge, maxTokens: tier.maxTokens)
        return patches(size.width, size.height)
    }

    /// What sending one PDF page to Claude costs: its image, always at the standard tier (the API
    /// fits page images there on every model, so `CHEAPSHOT_IMAGE_TIER` does not apply), plus the
    /// page's extracted text. `text` is the PDF's own text layer; a page with none, or a blank one,
    /// adds nothing. The API does not publish the size it renders a page at ("dimensions you don't
    /// control", vision-coordinates docs); callers pass cheapshot's own 2x size, an assumption that
    /// puts a Letter page near the cap. A smaller API render would cost less than this says.
    public static func pdfPage(width: Int, height: Int, text layer: String?) -> Int {
        let page = image(width: width, height: height, tier: .standard)
        guard let layer, layer.contains(where: { !$0.isWhitespace }) else { return page }
        return page + text(layer)
    }

    /// ceil(w / 28) * ceil(h / 28): one token per 28x28 patch, partial patches included.
    static func patches(_ w: Int, _ h: Int) -> Int {
        ((w + patch - 1) / patch) * ((h + patch - 1) / patch)
    }

    /// The size Claude resizes an image to before padding: a port of Anthropic's reference
    /// `resized_size`. Sizes that already fit come back unchanged. Width and height must be > 0.
    ///
    /// Docs-table mismatch: Anthropic's "Resolution and token cost" table lists 2000x1500 as
    /// resizing to 1269x952, but its own reference `resized_size` code gives 1270x952 (both are
    /// the same 1,564 tokens). cheapshot follows the reference code, so this returns 1270x952;
    /// see testDocsTableMismatchFollowsReferenceCode in TokensTests.
    static func resizedSize(width: Int, height: Int, maxEdge: Int, maxTokens: Int)
        -> (width: Int, height: Int)
    {
        // Both padded edges within the edge limit, and the patch count within the token limit.
        func fits(_ w: Int, _ h: Int) -> Bool {
            // Ceil division written so it cannot overflow, even for sizes near Int.max.
            let pw = (w - 1) / patch + 1, ph = (h - 1) / patch + 1
            return pw <= maxEdge / patch && ph <= maxEdge / patch && pw * ph <= maxTokens
        }
        if fits(width, height) { return (width, height) }
        if height > width {
            let flipped = resizedSize(width: height, height: width, maxEdge: maxEdge, maxTokens: maxTokens)
            return (flipped.height, flipped.width)
        }
        // Binary search along the long edge for the largest aspect-preserving size that fits.
        // Exact halves round to even, as Python's round() and the live API do.
        let aspect = Double(width) / Double(height)
        func short(_ long: Int) -> Int { max(Int((Double(long) / aspect).rounded(.toNearestOrEven)), 1) }
        var lo = 1, hi = min(width, maxEdge + 1)  // lo always fits; hi never fits
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if fits(mid, short(mid)) { lo = mid } else { hi = mid }
        }
        return (lo, short(lo))
    }

    /// About four characters per token, never zero.
    public static func text(_ s: String) -> Int { max(1, Int((Double(s.count) / 4.0).rounded())) }
}
