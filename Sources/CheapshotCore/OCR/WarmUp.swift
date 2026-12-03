// Swift. The read behind `cheapshot warm` (#109 follow-up): one OCR pass over a built-in image,
// so macOS Vision has its models loaded before the agent reads a real image. A cold Vision takes
// 25 to 41 s to answer, longer than a user read's 25 s budget (OCR.readBudget); a warm one 0.2 to
// 0.6 s. The plugin's warm-up hook runs this in the background (plugin/hooks/cheapshot-warm.sh).
//
// It takes no path and no input of any kind: the image is the bytes below, the same file as
// plugin/hooks/warm-up.png (made by scripts/make-warm-up-png.swift, one line of text, 240 x 40).
// That is what makes its longer budget (OCR.warmBudget, 60 s) safe: it can never be pointed at a
// user's image. WarmUpTests pins the bytes to the plugin's file.
import Foundation
import CoreGraphics

public enum WarmUp {
    /// plugin/hooks/warm-up.png, base64.
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAPAAAAAoCAAAAADlUygMAAAAOGVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAaAAAAAAACoAIABAAAAAEAAADwoAMABAAAAAEAAAAoAAAAAE+lPGkAAAVESURBVGgF7VgNTJVVGH4+rvcKXP65KQiImWITnRbtgsBlYv5Mfkot1FYMLfInN2jTrabzZ4QipHOOhbZCLLXmqhFrKzVcAZNQUzFEsz+tiVFGiD9JV7xv7/d9XL7v44KTi0TBfbd7zvO+73Pec97znu+c7QqEwSVugytdwJXwQK+4q8KuCg+wHXAd6QFWUId0XBV22JIBZnBVeIAV1CEdV4XlLbmUV+ewN3c1FO6/q/u/4+ymwhdXH+vZGjeVdMEv2tCFsZ9N3SR8f1ZVWnx/4tzPKI4J3+0fAcWnIGU1XdkUrwNS09XYgWg33BPJTu6u75Qw7Ygy+j/xLbNbFgQMWy+OOptk8plxjkGJJcB98mae9ai5aKrn+HdF5+HFIzwm7BQRCiKMKVe4/zVtuFdsJXDdbD72m9ls/kXyio01Ok/ClLBGCQbMXFlqcR/3xWnzQq/Y4qDgLyWO3HwT+ymDuFxgk3n3w8bE8yqfs5A0shwx+WvH7qIqeEZkB+NzotMenosyjT6XiRIT1m1MQDbRQQhJ+RNRRvS9IXzttmee5hBBnt7LY7CE6O/RuqzcYN3X1PpazmifnJycJmWCyCgJ1yNfCUbk/5DHvFVxWyoRmQGP7IBZCp+X8TZrwnNEmTCsXGs0XVM5nYPQDKsVotqIbjXwTJE2TuxVohk4QVSJl4mamWoLNYkJj7PRFfc4on14k413+BeEOrrjN5qoBLlEtXhKjDs9VGwVWTbkLyo/R8WoVoJxwihiyo1KvN82NJUWjVT4moRXE+3CdpXTOThEczKO0Bwd4D6CjTMFxOJ32Kp8doBgOAr4flbd2KZvsPFXECfAZKkGpgiFnvGj2ACEToDblAqgFvOBSRG1mrjtimXniZHTHy+v8XhMHQy6Bew3AoE670D4t2DzAZkf/o46iAWY+/wptcUprE34Iqbao0QCXoIVja3Dm9mUGgqaW+Yd7U9kdeeE2DTsZovvg4Wvp2NKQTyr4/nnfQe4DBMj00luHMSCmrNeVTdqovXqYDAHyEwDDAbob2OIQdZ5IpXwnH6GBpXBOahNOAi14uJVYtJN/FBWq8vmfOSGyZLyA7ctem9gxbLj+994QbxLBJmFQNQlgM6KWTtIWHiNbcnej+vXQB2Mh2hl1Sq7LsAKNMi384/BuGXtTLUT772XjmMH/RF8IuK2DgMMkdUtstaIZDf8fFpS+IBbvxojjtXFbEv5rlHhYxz4qNdfjRBNxsbrKg/D+OrDqUkbbfFQB9NSNJoJx4Fy2VQDVEAKq6H0VNFWOHH6oRVpN/fMWqyEyUt+NH3aT+8lZ8/23ebntUGQtvvYumlFTRuAtw6mhZ86FBKk0JGxfksYv2dZomlSWcZc4yz+Ou1i2ecb37RbFwt1MLuzi35UYGlk23bZUTDSM0v/YhekHpq0d11zBl9aQRV0RHoPdPwe0AfBHHHsAaLiMRBmP4tWvqXTjRBeuk1UyifXmHKUWSGzuZnvwU1lGDB0KwOiqwsfAM5LUG7qMZ+uGcTHqSMY39JPSs4qVFDIUnrFqOLTHj3ct4rLyMRSAd6lap9zWPsscYzWM+c5E41cOsmvsCj14sskPkt7rWeuStB24VSrBNTNhXNWtdoNbg/Wjddubqm7JcFMWP8803lhdlJPeu2R5loO5eu5k4SEtBvEm1gWfTtLGNVuUHdd2dR+GSvBHH2KxWdCB/b374C9ANpLqxeB/i9D5UuoZ6v9o8LM3+m/KycvzLM/fL2b2JmEezdjP48edEfalXA/n7g+n95V4T7f4n6ewFXhfi5An08/6Cr8D+XG1VcNAxmfAAAAAElFTkSuQmCC")!

    /// The warm-up's budget: `OCR.warmBudget` for the read and for each request in it, since a
    /// cold first pass is one request and would otherwise still be cut at `OCR.requestDeadline`.
    static func budget() -> ReadBudget {
        ReadBudget(total: OCR.warmBudget, requestDeadline: OCR.warmBudget)
    }

    /// Reads the built-in image the way a user read does (the checked, banded read with its fast
    /// probe), so every model a real read uses gets loaded. Throws when the read fails or finds no
    /// text, which means Vision is not answering properly.
    public static func run() throws {
        try run(read: { image, budget in
            try OCR.recognizeLayoutChecked(image: image, minConfidence: 0.3, banded: true, budget: budget).lines.count
        })
    }

    /// The decision with Vision taken out: `read` gets the built-in image and the warm budget and
    /// returns how many lines it found. Tests pass a stub.
    static func run(read: (CGImage, ReadBudget) throws -> Int) throws {
        guard let image = ImageLoader.load(data: png) else {
            throw OCR.Failure(message: "warm-up: the built-in image did not decode")
        }
        guard try read(image, budget()) > 0 else {
            throw OCR.Failure(message: "warm-up: Vision read no text from the built-in image")
        }
    }
}
