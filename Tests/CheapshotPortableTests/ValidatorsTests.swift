import XCTest
@testable import CheapshotPortable

final class ValidatorsTests: XCTestCase {
    func testLuhn() {
        XCTAssertTrue(Validators.luhn("4111 1111 1111 1111"))
        XCTAssertFalse(Validators.luhn("4111-1111-1111-1112"))
        XCTAssertFalse(Validators.luhn("123456789012"))   // 12 digits, too short
    }

    func testABA() {
        XCTAssertTrue(Validators.aba("021000021"))
        XCTAssertFalse(Validators.aba("123456789"))
        XCTAssertFalse(Validators.aba("02100002"))
    }

    func testEntropy() {
        XCTAssertEqual(Validators.entropy(""), 0)
        XCTAssertEqual(Validators.entropy("aaaa"), 0)
        XCTAssertEqual(Validators.entropy("ab"), 1, accuracy: 0.0001)
    }

    func testLooksLikeSecret() {
        XCTAssertFalse(Validators.looksLikeSecret("https://example.com/AbCdEf"))
        XCTAssertFalse(Validators.looksLikeSecret("/Users/ryan/local-dev/Cheapshot"))
        XCTAssertTrue(Validators.looksLikeSecret("dGhpcyBpcyBhIHNlY3JldCB0b2tlbiBub2JvZHkgc2hvdWxkIHNlZQ=="))
    }

    // ISO 13616 examples; one check digit changed must fail.
    func testIBAN() {
        XCTAssertTrue(Validators.iban("GB82WEST12345698765432"))
        XCTAssertTrue(Validators.iban("DE89 3704 0044 0532 0130 00"))
        XCTAssertFalse(Validators.iban("GB00WEST12345698765432"))
        XCTAssertFalse(Validators.iban("GB82WEST1234"))            // too short
    }

    func testBasicAuthNeedsDecodableUserColonPassword() {
        XCTAssertTrue(Validators.basicAuth("Basic YWxhZGRpbjpvcGVuc2VzYW1l"))   // aladdin:opensesame
        XCTAssertFalse(Validators.basicAuth("Basic setup"))                    // decodes to bytes, no colon
        XCTAssertFalse(Validators.basicAuth("Basic dXNlcm5hbWU="))             // "username", no colon
    }

    func testDigitCount() {
        XCTAssertTrue(Validators.digitCount("+44 7911 123456", in: 8...15))
        XCTAssertFalse(Validators.digitCount("+120 -30", in: 8...15))
    }

    func testSecretValueVetoesPlaceholdersAndCode() {
        XCTAssertTrue(Validators.secretValue("hunter22"))
        XCTAssertTrue(Validators.secretValue("9f86d081884c7d659a2feaa0c55ad015"))
        XCTAssertTrue(Validators.secretValue("correcthorsebatterystaple"))   // letters only, long
        XCTAssertFalse(Validators.secretValue("forgotten"))                  // letters only, short
        XCTAssertFalse(Validators.secretValue(""))                           // empty: an empty Cookie pair (gap 1)
        XCTAssertFalse(Validators.secretValue("[OPENAI_KEY]"))               // already redacted
        XCTAssertFalse(Validators.secretValue("${DB_PASSWORD}"))
        XCTAssertFalse(Validators.secretValue("process.env.API_KEY"))
        XCTAssertFalse(Validators.secretValue("getToken()"))
        XCTAssertFalse(Validators.secretValue("********"))
        XCTAssertFalse(Validators.secretValue("YOUR_API_KEY_HERE"))
        XCTAssertFalse(Validators.secretValue("https://example.com/x"))
        XCTAssertFalse(Validators.secretValue("/etc/secrets"))
        XCTAssertFalse(Validators.secretValue("4096"))                       // under 6 characters
    }

    // Review finding 2: the veto is whole-value reference shapes, not a single leading symbol.
    // Inputs here are not secret-shaped for scanners (short or obviously fake).
    func testSecretValueKeepsPasswordsWithSymbols() {
        XCTAssertTrue(Validators.secretValue("$ecretP4ss!"))        // "$" not followed by an UPPER_IDENT
        XCTAssertTrue(Validators.secretValue("#Tr0ub4dor"))
        XCTAssertTrue(Validators.secretValue("%9fK2xQ7mZ"))
        XCTAssertTrue(Validators.secretValue("Hunter2(prod)"))      // parens, but not call syntax
        XCTAssertTrue(Validators.secretValue("/x9Kq2vB7"))          // one slash is not a path
        XCTAssertTrue(Validators.secretValue("yourpass99!"))        // starts with "your", not a placeholder
        XCTAssertFalse(Validators.secretValue("$DB_PASSWORD"))
        XCTAssertFalse(Validators.secretValue("%DB_PASSWORD%"))
        XCTAssertFalse(Validators.secretValue("%(password)s"))
        XCTAssertFalse(Validators.secretValue("{{ secrets.TOKEN }}"))
        XCTAssertFalse(Validators.secretValue("<your-token>"))
        XCTAssertFalse(Validators.secretValue("getSecret(name)"))   // camelCase name reads as code
        XCTAssertFalse(Validators.secretValue("os.getenv(\"X\")"))
        XCTAssertFalse(Validators.secretValue("xxxx-xxxx"))         // mask
        XCTAssertFalse(Validators.secretValue("~/.ssh/id_rsa"))      // path
        XCTAssertFalse(Validators.secretValue("is required"))        // quoted prose
    }

    // PR #23: a pattern NSRegularExpression rejects never matches on Windows, while Apple's
    // String.range(of:options: .regularExpression) may still accept it. Compile every shape strictly.
    func testReferenceShapesAreValidICU() {
        for p in Validators.referenceShapes + [Validators.codeReferenceChain] {
            XCTAssertNoThrow(try NSRegularExpression(pattern: p), p)
        }
        XCTAssertFalse(Validators.secretValue("\u{2022}\u{2022}\u{25CF}\u{25CF}\u{2022}\u{2022}"))   // bullet mask
    }

    // Review finding 8: decoded UTF-8 is fine, control characters are not.
    func testBasicAuthAcceptsUTF8() {
        XCTAssertTrue(Validators.basicAuth("Basic am9zZTpjb250cmHDsWE="))   // jose:contraña
        XCTAssertFalse(Validators.basicAuth("Basic dXNlcjoBAgM="))          // user: plus 0x01 0x02 0x03
    }

    // Review finding 7: a phone needs a separator and is not a date or thousands grouping.
    func testInternationalPhone() {
        XCTAssertTrue(Validators.internationalPhone("+44 7911 123456"))
        XCTAssertTrue(Validators.internationalPhone("+33 1 42 68 53 00"))
        XCTAssertTrue(Validators.internationalPhone("+1.415.555.1234"))
        XCTAssertFalse(Validators.internationalPhone("+12345678"))
        XCTAssertFalse(Validators.internationalPhone("+12.345.678"))
        XCTAssertFalse(Validators.internationalPhone("+2026-11-20"))
        XCTAssertFalse(Validators.internationalPhone("+44 7911 123456 2024"))   // 16 digits
    }

    /// F1 (post-merge review): 20 to 31 character secrets used to need 4.4 bits/char, which is
    /// out of reach at 20 and rare below 32. Seeded random base62 strings, so no secret-shaped
    /// literal sits in the source: at least 85% of each length must pass now (measured ~91%).
    func testShortRandomSecretsPassTheScaledGate() {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var state: UInt64 = 0x5EED_CAFE
        // Swift: a tiny xorshift generator, deterministic across runs and platforms.
        func next() -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(alphabet.count))
        }
        for length in 20...31 {
            var caught = 0
            for _ in 0..<400 {
                let s = String((0..<length).map { _ in alphabet[next()] })
                if Validators.looksLikeSecret(s) { caught += 1 }
            }
            XCTAssertGreaterThanOrEqual(caught, 340, "length \(length): \(caught)/400")
        }
    }

    /// The shape checks that keep code out of the short gate.
    func testShortGateRefusesCodeShapes() {
        for s in ["getElementsByClassName", "testUTF8Decoding2Bytes", "iPhone15ProMaxSimulator",
                  "x86_64-apple-macOS14.0", "SHA256DigestComputer", "com.apple.Safari.v17",
                  "Ubuntu-22.04-LTS-arm64", "k8sApiServerEndpoint3", "CVE-2024-3094-xzUtils",
                  "HTTP2ServerConnection", "IMG_20231105_143022.jpg",
                  "iVBORw0KGgo" + "AAAANSUhEUgAA",   // PNG header, split for secret scanners
                  "src/components/Button2.tsx", "WKWebView.loadHTMLString2"] {
            XCTAssertFalse(Validators.looksLikeSecret(s), s)
        }
        // A dotted random password is still caught, even with four lowercase letters in a row.
        XCTAssertTrue(Validators.looksLikeSecret("Kx9.mQ2vB7nZ4wR8tY1pL3sD6fH"))
        XCTAssertTrue(Validators.looksLikeSecret("Kx9.mQ2vB7nZmqvbR8tY1pL3sD6fH"))
    }

    func testSecretValueVetoesCodePathsAndFractions() {
        XCTAssertFalse(Validators.secretValue("response.data.token"))
        XCTAssertFalse(Validators.secretValue("req.body.password"))
        XCTAssertFalse(Validators.secretValue("142/150"))
        XCTAssertFalse(Validators.secretValue("123.4k/200k"))
        XCTAssertTrue(Validators.secretValue("my.s3cret.pass"))   // a digit: not a code path
        XCTAssertFalse(Validators.secretValue("props.user.authToken"))  // a code root
        XCTAssertTrue(Validators.secretValue("correct.horse.battery"))  // dotted passphrase
        XCTAssertTrue(Validators.secretValue("john.smith"))
        XCTAssertTrue(Validators.secretValue("data.center.rocks"))
        XCTAssertTrue(Validators.secretValue("open.sesame.secret"))    // secret-name leaf alone
        XCTAssertTrue(Validators.secretValue("iLove.myDog"))           // camelCase alone: passphrase
        XCTAssertTrue(Validators.secretValue("horse_battery.staple"))  // "_" alone: passphrase
        XCTAssertTrue(Validators.secretValue("my_secret.phrase"))
    }
    // CHE-131 review: the prose veto refuses technical words, not passwords that resemble them.
    func testProseSecretValue() {
        for v in ["v3ryS3cret", "x7Yq9Lm2pQ", "es9fKw2LpZ", "md5aK29fLqP", "int8Xq9Lm2pQ7",
                  "1234qwer", "2024Winter", "hupvEw-8nyrba-cyrqok", "Kq9-Lm2-Xp7-Wz4",
                  "ab12-cd34-ef56-gh78", "Winter2024-rocks", "Tr0ub4dor-horse", "Summer1!",
                  "0x4c0883a69102937d6231471b5dbb6204fe5129617082792ae468d01a3f362318",
                  // CHE-131 Fable round 2: a number glued to a word, a 128-bit 0x key, a narrow
                  // technical-looking shape, and lowercase grouped recovery codes stay secrets.
                  "1234qwerty", "2024winter", "007jamesbond", "1234abcde",
                  "0x9f8e7d6c5b4a39281706f5e4d3c2b1a0", "v2abc1234", "x9zq4821",
                  "x7k2-mfqz-91ab", "abcd-1234-efgh-5678",
                  // CHE-131 second review: more number-and-word passwords, a 40-hex key, a
                  // capitalised key file name, a value ending in `(`, trailing punctuation.
                  "123password", "1qazxswedc", "0xa1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1",
                  "Hunter22.key", "Secr3t.pem", "Ocx7ZMSdx(", "Tr0ub4dor&3...", "Hunter2024;)",
                  "pa55word,",
                  // CHE-131 Fable round 3: a password with a hyphenated word after it, a value
                  // with a `(` that is no call, and a capitalised word or short prefix with a
                  // year or a long number stay secrets.
                  "Winter2024-spring", "Dragon42-king", "Coffee99-table", "Tiger2024-elephant",
                  "Passw0rd-changed", "Hunter2-red", "Qx7Lm2-bed", "P4ssw0rd-ring",
                  "kT9(xQ2m", "tq(8Kd#mP2x", "kq7(mZp2x9", "abc(123456", "p(ssw0rd123",
                  "my_pass(1234", "hunter2(prod)",
                  "Blake2024", "Blake2024!", "Prime2024", "Curve2025", "Python2024", "Float2024",
                  "Salsa2024", "Base2024", "Http2024", "Node2024x", "Ed19870623", "Rs19850412",
                  "x1234567", "ed123456", "md5abc12",
                  // CHE-131 Fable round 4: a technical word with a number it never takes, in
                  // any case, a caps code with a year, and mixed-case values ending in `(`.
                  "blake2024", "python2024", "prime2023", "salsa2024", "curve2025!", "float1999",
                  "node2024x", "base1234abc", "http8080", "BLAKE2024", "PYTHON2024", "Blake1234",
                  "Python123", "Blake24x", "Salsa007", "NYC2024-spring",
                  "myS3cretPass(", "kqZp2x9m(", "ab1Xk9Qz7(", "abcD3fgh(ij",
                  // CHE-131 Fable round 6: grouped codes with digits in one group, quotes inside
                  // or around a value, and a password whose last part only looks like a suffix.
                  "ux6f-zsby-hwgk", "k9x2-mfqz-abcd", "x7kq-mnbv-plok-wert",
                  "Tr0\"ub4dor&3xyz", "P@ss'w0rd123", "(\"abc123xyz9\")", "Tiger2024-elephant"] {
            XCTAssertTrue(Validators.proseSecretValue(v), v)
        }
        for v in ["8characters", "3600seconds", "base64url", "utf8mb4", "sha256sum", "node18",
                  "secp256k1", "OAuth2.0", "base64url-encoded", "RS256-signed", "node18-compatible",
                  "gpt-4o-mini", "ChaCha20-Poly1305", "XSalsa20-Poly1305", "HS512/RS256",
                  "claude-3-5-sonnet-20241022", "0x1234abcd5678", "1024x768", "id_ed25519",
                  "key1.pem", "getToken2(", "abc12",
                  // CHE-131 Fable round 2: upper-case algorithm names, a word with a hyphenated
                  // participle, versions, calls with arguments (the rule leaves the `)` out),
                  // number-plus-unit words, and a 40-hex address are not secrets.
                  "RSA-2048", "AES-256-GCM", "AES-128-CBC", "HMAC-SHA256", "ECDSA-P256",
                  "PBKDF2-HMAC-SHA256", "JWT/HS256", "PKCS8-encoded", "SOC2-compliant",
                  "K8s-managed", "ISO8601-formatted", "v1.2.3-beta.1", "v2.0.0-rc1",
                  "getToken(userId2", "hmacSha256(secret", "sha256(password+salt", "env(API_KEY_2",
                  "4096bits", "3600secs", "32bytes/256bits", "bcrypt/12rounds",
                  // CHE-131 second review: `!` and `?` after a refused word are dropped first.
                  "3600seconds?", "base64url-encoded!", "getToken(userId2).",
                  // CHE-131 Fable round 3: the tightened vetoes still refuse these, a reference
                  // shape keeps its veto behind `!` or `?`, and calls with digits or a nested
                  // call in the name are calls.
                  "UTF8-encoded", "SHA256-hashed", "X509-signed", "Base64-encoded",
                  "md5sum", "rsa2048", "RSA2048", "poly1305", "sha512", "prime256v1",
                  "$API_TOKEN_V2!", "${GITHUB_TOKEN_2}?", "{{api_token_2}}!",
                  "getV2Token(", "oauth2Client.getToken(", "base64Encode(token",
                  "base64(hmac(key2", "sha256(hmac(secret",
                  // CHE-131 Fable round 4: real family numbers and tails, and a `v` or five-digit
                  // caps code before a participle.
                  "curve25519", "Curve25519", "X25519/Curve25519", "JWT/ES256K", "ES256K-signed",
                  "UUIDv4-formatted", "ISO27001-compliant", "python3.12", "utf16le", "blake2b",
                  "int64", "x86", "tls1.3", "brainpoolP256r1", "sect233k1", "Base58",
                  "aes128gcm", "aes256cbc", "aes256ctr", "base32hex", "sha256hex", "rsa2048pss", "blake2bp",
                  // CHE-131 Fable round 6: an algorithm, a number and a participle or `bit`, a
                  // quoted short word, and wrapper punctuation around a technical word.
                  "SHA-256-hashed", "SHA-1-hashed", "AES-256-encrypted", "UTF-8-encoded",
                  "HMAC-SHA256-signed", "OAuth2.0-compliant", "RSA-2048-bit", "\"hunter2\"",
                  "(base64url-encoded)", "\u{201C}base64url\u{201D}", "**base64url**", "_utf8mb4_",
                  "[8characters]", "{base64url}", "base64url\u{2026}"] {
            XCTAssertFalse(Validators.proseSecretValue(v), v)
        }
    }

    // CHE-131 Fable round 3: trimming sentence punctuation is linear, so a value that ends in a
    // long run of `.` or `)` cannot stall the redactor.
    func testProseSecretValueTrimIsLinear() {
        for tail in [".", ")"] {
            let v = "Xq9Lm2pQ" + String(repeating: tail, count: 400_000)
            let start = Date()
            XCTAssertTrue(Validators.proseSecretValue(v))
            XCTAssertLessThan(Date().timeIntervalSince(start), 2.0, "tail \(tail)")
        }
    }

    // PR #23 again: compile the prose veto's patterns strictly too.
    func testProseShapesAreValidICU() {
        for p in Validators.proseVetoShapes + [Validators.proseTechnicalWord, Validators.proseAlgorithmName] {
            XCTAssertNoThrow(try NSRegularExpression(pattern: p), p)
        }
    }
}
