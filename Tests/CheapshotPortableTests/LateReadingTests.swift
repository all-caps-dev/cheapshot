import XCTest
@testable import CheapshotPortable

/// The second readings several rules gained as late hits (``Rule/lateMatcher``): the rule's own
/// pass is unchanged, and these only turn more of the text into a token. Each test holds the
/// shapes that now go and, beside them, ordinary text that must stay readable.
///
/// Secret-shaped strings are joined at runtime (``GoldenTests/joinMarker``), as elsewhere.
final class LateReadingTests: XCTestCase {
    private static let m = GoldenTests.joinMarker
    private static func a(_ raw: String) -> String { GoldenTests.assemble(raw) }
    private func a(_ raw: String) -> String { GoldenTests.assemble(raw) }
    private func r(_ s: String) -> String { Redactor().redact(s).text }
    private func stays(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        for s in lines { XCTAssertEqual(r(s), s, s.debugDescription, file: file, line: line) }
    }

    /// The builtins with every late reading taken off: what the rules' own passes do.
    private static let ownPasses = Redactor(rules: Rule.builtin.map {
        Rule(name: $0.name, pattern: $0.pattern, options: $0.options, validator: $0.validator,
             retryShorter: $0.retryShorter, replacesCaptureGroup: $0.replacesCaptureGroup,
             matcher: $0.matcher, rescansValues: $0.rescansValues, absorbsPlaceholder: $0.absorbsPlaceholder,
             cueRules: $0.cueRules)
    })

    /// Lines the late readings leave exactly as the rules' own passes leave them, whatever
    /// those passes do with them.
    private func asBefore(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        for s in lines { XCTAssertEqual(r(s), Self.ownPasses.redact(s).text, s.debugDescription, file: file, line: line) }
    }

    private static let hookToken = a("AbCdEfGhIjKlMnOpQrSt" + m + "UvWxYz0123456789_-AbCdEfGhIjKlMnOpQrStUvWx")
    private static let card = a("4111 1111 " + m + "1111 1111")

    // MARK: webhooks

    func testDiscordWebhookWithAnAPIVersion() {
        let id = "1234567890123456789"
        for path in ["api/webhooks", "api/v10/webhooks", "api/v9/webhooks", "api/v6/webhooks"] {
            XCTAssertEqual(r("hook https://disc" + "ord.com/\(path)/\(id)/\(Self.hookToken) ok"), "hook [DISCORD_WEBHOOK] ok", path)
        }
        XCTAssertEqual(r("https://canary.disc" + "ordapp.com/api/v10/webhooks/\(id)/\(Self.hookToken)"), "[DISCORD_WEBHOOK]")
        stays(["https://discord.com/api/v10/users/1234567890123456789", "https://discord.com/api/v10/webhooks",
               "https://discord.com/invite/abc123"])
    }

    func testURLsWrittenWithEscapedSlashes() {
        let slack = a(#"https:\/\/hooks.sl"# + Self.m + #"ack.com\/services\/T024BE7LD\/B01HQ3KJ5ML\/x3QwErTyUiOpAsDfGhJkLzXc"#)
        XCTAssertEqual(r("{\"webhook\":\"\(slack)\"}"), "{\"webhook\":\"[SLACK_WEBHOOK]\"}")
        let discord = #"https:\/\/disc"# + #"ord.com\/api\/webhooks\/1234567890123456789\/"# + Self.hookToken
        XCTAssertEqual(r("{\"webhook\":\"\(discord)\"}"), "{\"webhook\":\"[DISCORD_WEBHOOK]\"}")
        let versioned = #"https:\/\/disc"# + #"ord.com\/api\/v10\/webhooks\/1234567890123456789\/"# + Self.hookToken
        XCTAssertEqual(r("{\"webhook\":\"\(versioned)\"}"), "{\"webhook\":\"[DISCORD_WEBHOOK]\"}")
        // The password goes. The host goes with it here: EMAIL reads `password@host` as an
        // address, and the two hits join into one token.
        let pw = a("s3cr3t-" + Self.m + "Pa55")
        let dsn = r(#"{"dsn":"postgres:\/\/app:"# + pw + #"@db.internal:5432\/app"}"#)
        XCTAssertFalse(dsn.contains(pw), dsn)
        XCTAssertEqual(dsn, #"{"dsn":"postgres:\/\/[URL_CREDS]:5432\/app"}"#)
        XCTAssertEqual(r(#"{"dsn":"redis:\/\/:"# + pw + #"@10.0.0.5:6379\/0"}"#), #"{"dsn":"redis:\/\/[URL_CREDS]@[IPV4]:6379\/0"}"#)
        // One escaped slash is enough: after the scheme, or only in the path.
        for mixed in [#"postgres:\//app:"# + pw + "@db.internal/app", #"postgres:/\/app:"# + pw + "@db.internal/app"] {
            XCTAssertFalse(r(mixed).contains(pw), mixed)
        }
        let pathOnly = a("https://hooks.sl" + Self.m + #"ack.com\/services\/T024BE7LD\/B01HQ3KJ5ML\/x3QwErTyUiOpAsDfGhJkLzXc"#)
        XCTAssertEqual(r("{\"webhook\":\"\(pathOnly)\"}"), "{\"webhook\":\"[SLACK_WEBHOOK]\"}")
        stays([#"{"url":"https:\/\/example.com\/a\/b"}"#, #"{"docs":"https:\/\/hooks.slack.com\/"}"#,
               #"{"path":"C:\/Users\/me\/file.txt"}"#, #"{"url":"http:\/\/localhost:8080\/x"}"#])
    }

    // MARK: URL credentials

    func testURLCredentialsBeforeAHostThatIsNotWrittenOut() {
        let pw = a("hunter" + Self.m + "2pass")
        XCTAssertEqual(r("DATABASE_URL=postgres://admin:\(pw)@${DB_HOST}/db"), "DATABASE_URL=postgres://[URL_CREDS]@${DB_HOST}/db")
        XCTAssertEqual(r("postgres://admin:\(pw)@$DB_HOST:5432/db"), "postgres://[URL_CREDS]@$DB_HOST:5432/db")
        XCTAssertEqual(r("postgres://admin:\(pw)@%2Fvar%2Frun%2Fpostgresql/db"), "postgres://[URL_CREDS]@%2Fvar%2Frun%2Fpostgresql/db")
        XCTAssertEqual(r("postgres://admin:\(pw)@/db?host=/var/run"), "postgres://[URL_CREDS]@/db?host=/var/run")
        XCTAssertEqual(r("redis://:\(pw)@{{ redis_host }}:6379"), "redis://[URL_CREDS]@{{ redis_host }}:6379")
        // A password with an `@` in it, before such a host: the last `@` ends it.
        XCTAssertEqual(r("postgres://admin:p@ss\(pw)@${DB_HOST}/db"), "postgres://[URL_CREDS]@${DB_HOST}/db")
        // Unchanged: a written host, a port, and URLs with no credential.
        XCTAssertEqual(r("postgres://admin:\(pw)@db.example.com/db"), "postgres://[URL_CREDS]@db.example.com/db")
        stays(["https://unpkg.com/react@18/umd/react.js", "http://localhost:3000/x@/y", "https://example.com/a@$b",
               "https://example.com:8443/path@%20x", "https://host/@/x"])
        asBefore(["git@github.com:org/repo.git", "ssh://git@github.com/org/repo.git", "https://user@example.com/x"])
        // A template holds no password: where the password is only a reference, the wide
        // reading leaves the line as it was.
        stays(["postgresql://{user}:{password}@{host}:{port}/{db}", "postgres://${DB_USER}:${DB_PASS}@${DB_HOST}/app",
               "postgres://%s:%s@%s/app", "mysql://$USER:$PASS@$HOST/db", "amqp://<user>:<password>@{host}/vhost",
               "postgres://%(user)s:%(password)s@%(host)s/db", "redis://#{user}:#{pass}@#{host}/0", "redis://:{{password}}@{{host}}:6379"])
        // A reference that holds a value to fall back on holds a password.
        XCTAssertFalse(r("postgres://u:${DB_PASS:-\(pw)}@${DB_HOST}/db").contains(pw))
        // A written password before such a host still goes, whatever the user is.
        XCTAssertEqual(r("postgres://${DB_USER}:\(pw)@${DB_HOST}/app"), "postgres://[URL_CREDS]@${DB_HOST}/app")
        XCTAssertEqual(r("postgres://{user}:\(pw)@{host}/app"), "postgres://[URL_CREDS]@{host}/app")
    }

    func testAReferenceIsOneWholeReference() {
        func ref(_ s: String) -> Bool { URLCreds.isReference(ArraySlice(Array(s.utf16))) }
        for s in ["${DB_PASS}", "$PASS", "$DB_PASS_1", "{password}", "{{password}}", "#{pass}", "<password>", "%s", "%d", "%v", "%@", "%(password)s",
                  "${{secrets.DB_PASS}}", "{}", "{{.Values.db.password}}", "<your-password>", "#{db.pass}"] {
            XCTAssertTrue(ref(s), s)
        }
        for s in ["", "$", "{", "%", "s3cret", "${A}x", "x${A}", "${A}${B}", "$A-b", "{a}{b}", "{{a}}b", "{a}}", "<a>b", "<a><b>", "%20", "%sx",
                  "%(a)d", "%()", "{a{b}c}", "#{a}b", "#a", "${A:-b}", "${A:=hunter2}", "${A-b}x", "${}", "{a:b}", "{{a|b}}", "<a:b>", "<>",
                  "#{a+b}", "#{}", "${{a}", "{{}}"] {
            XCTAssertFalse(ref(s), s)
        }
    }

    // MARK: Authorization

    func testAuthorizationParameterListGoesWhole() {
        let sig = a("5d672d79c15b13162d9279b0855cfba6" + Self.m + "789a8edb4c82c400e06b5924a6f2b5d7")
        let aws = "Authorization: AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20261222/us-east-1/s3/aws4_request, SignedHeaders=host;x-amz-date, Signature=\(sig)"
        XCTAssertEqual(r(aws), "Authorization: AWS4-HMAC-SHA256 [SECRET]")
        let response = a("f1d2d3e4f5a6b7c8" + Self.m + "d9e0f1a2b3c4d5e6")
        let digest = "Digest username=\"alice\", realm=\"example\", nonce=\"abc123\", uri=\"/\", response=\"\(response)\", qop=auth, nc=00000001"
        XCTAssertEqual(r("Authorization: \(digest)"), "Authorization: Digest [SECRET]")
        XCTAssertEqual(r("Proxy-Authorization: \(digest)"), "Proxy-Authorization: Digest [SECRET]")
        // In quotes, the value ends at the quote that closes it, so what follows stays.
        XCTAssertEqual(r("curl -H 'Authorization: \(digest)' https://example.com/x"),
                       "curl -H 'Authorization: Digest [SECRET]' https://example.com/x")
        // Also when the name has a prefix.
        XCTAssertEqual(r("curl -H 'Proxy-Authorization: \(digest)' https://example.com/x"),
                       "curl -H 'Proxy-Authorization: Digest [SECRET]' https://example.com/x")
        XCTAssertEqual(r("env \"X_HTTP_AUTHORIZATION: Digest username=alice, nonce=abc123, response=\(response)\" tail"),
                       "env \"X_HTTP_AUTHORIZATION: Digest [SECRET]\" tail")
        XCTAssertEqual(r("{\"Authorization\": \"AWS4-HMAC-SHA256 Credential=abc/x, Signature=\(sig)\"} tail"),
                       "{\"Authorization\": \"AWS4-HMAC-SHA256 [SECRET]\"} tail")
        // One token, one count.
        XCTAssertEqual(Redactor().redact(aws).report.counts["SECRET"], 1)
        // Unchanged: Bearer and Basic keep their rules; no parameter list, no late hit.
        XCTAssertEqual(r("Authorization: Bearer " + a("abcdef0123" + Self.m + "456789abcdef")), "Authorization: [BEARER]")
        XCTAssertEqual(r("Authorization: token " + a("0123456789abcdef" + Self.m + "0123")), "Authorization: token [SECRET]")
        stays(["Authorization: required for all endpoints", "Authorization: none", "authorization = optional"])
        // After `=` only a scheme that takes parameters: a log line of fields is not a header.
        asBefore(["authorization=granted user=alice method=sso latency=12ms", "authorization = allowed scope=read ttl=30"])
        XCTAssertEqual(r("Authorization=\(digest)"), "Authorization=Digest [SECRET]")
        XCTAssertEqual(r("authorization = OAuth oauth_consumer_key=\"k\", oauth_signature=\"\(response)\""), "authorization = OAuth [SECRET]")
        // After `:` a scheme that is not a known one needs a list: a first parameter, then a comma.
        asBefore(["Authorization: granted user=alice method=sso latency=12ms", "Authorization: Custom keyId=k1 sig=abc"])
        XCTAssertEqual(r("Authorization: Custom keyId=\"k1\", sig=\"\(response)\""), "Authorization: Custom [SECRET]")
        // Spaces before a parameter's `=`.
        XCTAssertEqual(r("Authorization: Digest username = \"alice\", nonce=\"abc123\", response=\"\(response)\""), "Authorization: Digest [SECRET]")
        XCTAssertEqual(r("Authorization: Digest username = alice, response = \(response)"), "Authorization: Digest [SECRET]")
        // The name after `_`, as CGI and WSGI write it.
        XCTAssertEqual(r("HTTP_AUTHORIZATION: \(digest)"), "HTTP_AUTHORIZATION: Digest [SECRET]")
        asBefore(["myAuthorization: Digest a=b", "reauthorization: Digest a=b"])
    }

    // MARK: passwords

    func testUnquotedPasswordWithSpacesGoesWhole() {
        for (line, want) in [
            ("password: correct horse battery staple", "password: [SECRET]"),
            ("password: " + Self.a("correct" + Self.m + "horse battery staple"), "password: [SECRET]"),
            ("password: " + Self.a("Tr0ub4" + Self.m + "dor secret tail"), "password: [SECRET]"),
            ("DB_PASSWORD: correct horse battery staple", "DB_PASSWORD: [SECRET]"),
            ("userPassword: correct horse battery staple", "userPassword: [SECRET]"),
            ("passphrase:   correct horse battery staple", "passphrase:   [SECRET]"),
            ("  password: correct horse battery staple # prod", "  password: [SECRET] # prod"),
            ("password: correct horse battery staple, user: bob", "password: [SECRET], user: bob"),
            ("password: correct horse battery staple user: bob", "password: [SECRET] user: bob"),
            ("password: " + Self.a("hunt er " + Self.m + "2xyz user: bob"), "password: [SECRET] user: bob"),
            // A word between the value and the next key goes with the value.
            ("password: " + Self.a("hunter" + Self.m + "2xyz export API_KEY=Zq7mW"), "password: [SECRET] API_KEY=Zq7mW"),
        ] {
            XCTAssertEqual(r(line), want, line)
        }
        XCTAssertEqual(Redactor().redact("password: " + Self.a("correct" + Self.m + "horse battery staple")).report.counts, ["SECRET": 1])
        // What the rule's own pass already did is unchanged: the first word alone, the rest kept
        // where it reads as a sentence, a flag, a command or the next key.
        for (line, want) in [
            ("password: hunter22. Next", "password: [SECRET] Next"),
            ("password=hunter22 --verbose", "password=[SECRET] --verbose"),
            ("password: hunter22 is the old one", "password: [SECRET] is the old one"),
            ("password: hunter22 user: bob", "password: [SECRET] user: bob"),
            ("password: hunter22 (expired)", "password: [SECRET] (expired)"),
            ("PGPASSWORD=hunter22 psql -h db", "PGPASSWORD=[SECRET] psql -h db"),
        ] {
            XCTAssertEqual(r(line), want, line)
        }
        stays(["password: is required", "Password: Forgot your password?", "Password: Change Password",
               "Password: must be at least 8 characters", "password: must not be empty", "Password: Sign in to continue",
               "tests pass: 142/150 total", "compass: north east south west", "bypass: enabled for staging hosts",
               "PGPASSWORD=x psql -h db", "pwd: /Users/me/My Documents/x",
               "password: $(cat /run/secrets/db) | head", "Password: Donner Summit"])
        asBefore(["password: admin_pass: authentication failed", "password: superpassword: denied",
                  "password: hunter22 was rejected", "Password: ******** Show", "password: hunter22 \\",
                  "password: hunter22 -", "password: hunter22 ...",
                  // A folder with spaces in its name.
                  "pwd: ~/Shared Team Drive/x", "pwd: ~/Shared Team Drive", "pwd: /tmp My Folder/x",
                  "password: ~/Shared Team Drive/x"])
        // A value that only opens like a path is still read whole after a key that is no
        // working-directory label.
        XCTAssertEqual(r("password: ~/correct horse battery staple"), "password: [SECRET]")
    }

    /// In an image the row pass joins a row's boxes with one space, so the column gap that ends
    /// an unquoted value is gone there: the words of the next column are not a passphrase.
    func testWordsInTheNextColumnOfAnImageRowAreNotAPassphrase() {
        func row(_ cells: [String]) -> [String] {
            let boxes: [CGRect?] = cells.indices.map { CGRect(x: 40 + 170 * $0, y: 100, width: 160, height: 16) }
            return RowRedaction.redact(cells.joined(separator: "\n"), boxes: boxes, with: Redactor()).text
                .components(separatedBy: "\n")
        }
        XCTAssertEqual(row(["Password:", "Guest Network", "Kitchen"]), ["Password:", "Guest Network", "Kitchen"])
        XCTAssertEqual(row(["Password: Guest", "Network", "Kitchen"]), ["Password: Guest", "Network", "Kitchen"])
        // A value in quotes ends at its quote, so it is read in a join too.
        XCTAssertEqual(row(["password:", "\"correct horse battery staple\"", "Kitchen"]),
                       ["password:", "\"[SECRET]\"", "Kitchen"])
        // The rule's own pass still reads the value beside its label.
        XCTAssertEqual(row(["password:", "hunter22", "Kitchen"]), ["password:", "[SECRET]", "Kitchen"])
    }

    /// Code and config after a `password:` key. None of these holds a password; the late
    /// reading must leave each as the rule's own pass leaves it.
    func testCodeAndConfigAfterAPasswordKeyAreNotAPassphrase() {
        stays(["password: await bcrypt.hash(password, 10)", "password: opts.password ?? process.env.PGPASSWORD,",
               "Password: contains uppercase letter", "passwd:     files sss systemd", "password: refactor hashing service",
               "\"password\": \"Mot de passe oublié\""])
        asBefore(["\"forgot_password\": \"Passwort vergessen bitte\"", "password: str = Field(default=None)",
                  "password: string | undefined", "password: {{ vault_db_password }}", "password: <your password here>",
                  "password: z.string().min(8)",
                  "password: isProd ? prodPassword : devPassword,", "Password: Last modified yesterday",
                  "Password: !Ref DBPassword", "password: !secret mqtt_password", "password: user.password || fallbackPassword",
                  "password: hashSync(plain, salt) as string", "password: self.cleaned_data.get('password')",
                  "password: config.get('db.password') + suffix", "password: req.body.password // from the form",
                  "password: new FormControl('')", "password: fix reset flow", "password: add strength meter",
                  "password: hunter22 + salt", "password: derive(key) -> bytes"])
        // A value with spaces that is not code still goes.
        XCTAssertEqual(r("password: " + Self.a("hunter" + Self.m + "2xyz second third (old)")), "password: [SECRET] (old)")
    }

    /// A line of `password:` with no space never ends a word, so every key used to read to the
    /// end of the line. A word is cut off at ``PassPhrase/maxWordLength``.
    func testAnUnquotedValueStopsAtALongRun() {
        let long = String(repeating: "x", count: PassPhrase.maxWordLength + 1)
        XCTAssertFalse(PassPhrase.isProse("alpha") || PassPhrase.isProse("second") || PassPhrase.isProse("third"))
        asBefore(["password: \(long) second third", "password: alpha \(long) third", "password: alpha second \(long)"])
        let fits = String(repeating: "x", count: PassPhrase.maxWordLength)
        for line in ["password: \(fits) second third", "password: alpha \(fits) third", "password: alpha second \(fits)"] {
            XCTAssertEqual(r(line), "password: [SECRET]", String(line.prefix(24)))
        }
    }

    func testQuotedPassphraseOfPlainWordsGoes() {
        XCTAssertEqual(r("password: \"correct horse battery staple\""), "password: \"[SECRET]\"")
        XCTAssertEqual(r("password = 'correct horse battery staple'"), "password = '[SECRET]'")
        XCTAssertEqual(r("{\"password\": \"correct horse battery staple\"}"), "{\"password\": \"[SECRET]\"}")
        XCTAssertEqual(r("passcode: \"correct horse battery\""), "passcode: \"[SECRET]\"")
        XCTAssertEqual(r("password: \"swordfish trombone\""), "password: \"[SECRET]\"")       // two words, 16 or more characters
        stays(["password: \"is required\"", "password: \"must not be empty\"", "password: \"Forgot your password\"",
               "password: \"too short\"", "password: \"horse staple\"", "label: \"correct horse battery staple\""])
        asBefore(["\"password\": \"The password field is required.\"", "password: \"Enter your password\""])
    }

    func testQuotedValueWithAnEscapedQuoteGoesWhole() {
        let head = Self.a("abc" + Self.m + "def")
        XCTAssertEqual(r("{\"password\": \"\(head)\\\"ghi\"}"), "{\"password\": \"[SECRET]\"}")
        XCTAssertEqual(r("password: \"\(head)\\\"ghi\""), "password: \"[SECRET]\"")
        XCTAssertEqual(r("{\"password\": \"abc\\\"\(head)ghi\"}"), "{\"password\": \"[SECRET]\"}")
        XCTAssertEqual(r("password = '\(head)\\'ghi' # note"), "password = '[SECRET]' # note")
        XCTAssertEqual(r("{\"password\": \"\(head)\\\"ghi\", \"user\": \"bob\"}"), "{\"password\": \"[SECRET]\", \"user\": \"bob\"}")
        stays(["{\"password\": \"a\\\"b\"}", "{\"msg\": \"{\\\"password\\\": \\\"none\\\"}\"}"])
        asBefore(["\"password\": \"must not contain \\\"password\\\"\"", "password: \"is \\\"required\\\"\""])
    }

    func testPasscodeIsAPasswordKey() {
        XCTAssertEqual(r("passcode: 482913"), "passcode: [SECRET]")
        XCTAssertEqual(r("PASSCODE=" + Self.a("x9Kq2" + Self.m + "vB7")), "PASSCODE=[SECRET]")
        XCTAssertEqual(r("door_passcode: 482913"), "door_passcode: [SECRET]")
        stays(["passcode: required", "passcode_length: 6", "passcode: 1234", "Enter passcode:"])
    }

    // MARK: private key blocks

    private static let keyLines = [
        a("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJ" + m + "CQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcp"),
        a("MIIEpAIBAAKCAQEAx7Kq2mZ9vB3nR8tY1pL4sD6fHq7Jw2Xc" + m + "5Vb8Nm1Qz3Er6Ty9Ui0Op4As7Df1Gh2Jk5Lm8Nb0Vc3Xz6Yq"),
        a("+abc/DEF0123" + m + "456789=="),
    ]
    private static let begin = a("-----BEGIN RSA PRIV" + m + "ATE KEY-----")
    private static let end = "-----END RSA PRIVATE KEY-----"

    func testPrivateKeyBodyLinesGoEachOnItsOwnLine() {
        let input = ([Self.begin] + Self.keyLines + [Self.end, "after"]).joined(separator: "\n")
        let out = Redactor().redact(input)
        XCTAssertEqual(out.text, (["[PRIVATE_KEY]"] + Self.keyLines.map { _ in "[PRIVATE_KEY]" } + [Self.end, "after"]).joined(separator: "\n"))
        XCTAssertEqual(out.report.counts, ["PRIVATE_KEY": 4])
        // Indented, with CRLF, with the armor's own header lines and a blank line: those stay.
        let armored = ["  " + Self.begin, "  Proc-Type: 4,ENCRYPTED", "  DEK-Info: AES-128-CBC,0123456789ABCDEF", "",
                       "  " + Self.keyLines[0], "  " + Self.keyLines[1], "  " + Self.end].joined(separator: "\r\n")
        XCTAssertEqual(r(armored), ["  [PRIVATE_KEY]", "  Proc-Type: 4,ENCRYPTED", "  DEK-Info: AES-128-CBC,0123456789ABCDEF", "",
                                    "  [PRIVATE_KEY]", "  [PRIVATE_KEY]", "  " + Self.end].joined(separator: "\r\n"))
        // Code-fence lines between the lines (Layout.text writes them) are read past and kept.
        let fenced = [Self.begin, "```", Self.keyLines[0], "```", Self.keyLines[1], Self.end].joined(separator: "\n")
        XCTAssertEqual(r(fenced), ["[PRIVATE_KEY]", "```", "[PRIVATE_KEY]", "```", "[PRIVATE_KEY]", Self.end].joined(separator: "\n"))
        // Two blocks, and a block with no end line.
        let two = [Self.begin, Self.keyLines[0], Self.end, Self.begin, Self.keyLines[0]].joined(separator: "\n")
        XCTAssertEqual(r(two), ["[PRIVATE_KEY]", "[PRIVATE_KEY]", Self.end, "[PRIVATE_KEY]", "[PRIVATE_KEY]"].joined(separator: "\n"))
    }

    func testPrivateKeyBlockEndsAtTheFirstLineThatIsNotKeyMaterial() {
        // A header in a sentence or in docs: the lines after it are not a key body.
        let slash = "/usr/local/Cellar/python/3/Frameworks/Python/Versions/Current/lib"
        for tail in ["The file starts with this header.\n\(slash)", "...\n\(slash)", "(paste your key here)\n\(slash)",
                     "\(Self.end)\n\(slash)"] {
            let input = Self.begin + "\n" + tail
            XCTAssertEqual(r(input), "[PRIVATE_KEY]\n" + tail, input.debugDescription)
        }
        // A line that opens with `/` outside a block still reads as a path.
        stays([slash, Self.keyLines[0].replacingOccurrences(of: "+", with: "/")].filter { $0.hasPrefix("/") })
        // A public key block has no private header: nothing changes.
        let pub = "-----BEGIN PUBLIC KEY-----\n/usr/local/lib\n-----END PUBLIC KEY-----"
        XCTAssertEqual(r(pub), pub)
    }

    /// A block that is closed by its `-----END` line is read to that line: a line OCR misread,
    /// or one with a mark in front of it, no longer ends the block with the rest of the key in
    /// the clear. A line of plain words inside stays.
    func testAClosedPrivateKeyBlockIsReadToItsEndLine() {
        let k = Self.keyLines
        let misread = k[1].replacingOccurrences(of: "x7", with: "x|")
        let slash = k[0]                                   // opens with `/`: TOKEN reads it as a path
        var input = [Self.begin, k[1], misread, slash, k[1], Self.end, "after"].joined(separator: "\n")
        XCTAssertEqual(r(input), ["[PRIVATE_KEY]", "[PRIVATE_KEY]", "[PRIVATE_KEY]", "[PRIVATE_KEY]", "[PRIVATE_KEY]", Self.end, "after"].joined(separator: "\n"))
        // Quoted in an email or a comment: each line goes whole, mark included.
        for mark in ["> ", "# ", "| ", "\"", "- "] {
            input = ([Self.begin] + k.prefix(2) + [Self.end]).map { mark + $0 }.joined(separator: "\n") + "\nafter"
            let out = r(input).components(separatedBy: "\n")
            XCTAssertEqual(out.count, 5, mark)
            XCTAssertEqual(out[0], mark + "[PRIVATE_KEY]", mark)
            XCTAssertEqual(Array(out[1...2]), ["[PRIVATE_KEY]", "[PRIVATE_KEY]"], mark)
            XCTAssertEqual(Array(out[3...]), [mark + Self.end, "after"], mark)
        }
        // A line of plain words inside a closed block stays, and the lines after it still go.
        input = [Self.begin, k[1], "tail of the page", slash, Self.end].joined(separator: "\n")
        XCTAssertEqual(r(input), ["[PRIVATE_KEY]", "[PRIVATE_KEY]", "tail of the page", "[PRIVATE_KEY]", Self.end].joined(separator: "\n"))
        // Not closed: another `-----BEGIN` comes before any `-----END`, so the block ends at the
        // first line that is not key material, as an open one does.
        let cert = ["-----BEGIN CERTIFICATE-----", slash, "-----END CERTIFICATE-----"]
        input = ([Self.begin, k[1], "words here", slash] + cert).joined(separator: "\n")
        XCTAssertEqual(r(input), (["[PRIVATE_KEY]", "[PRIVATE_KEY]", "words here"] + [slash] + cert).joined(separator: "\n"))
    }

    func testPGPPrivateKeyBlockWithItsChecksumLine() {
        let k = Self.keyLines
        let begin = Self.a("-----BEGIN PGP PRIV" + Self.m + "ATE KEY BLOCK-----")
        let end = "-----END PGP PRIVATE KEY BLOCK-----"
        let short = Self.a("Qk1Gc" + Self.m + "2RA")            // the short last line of the body
        let input = [begin, "Version: GnuPG v2", "Comment: https://example.org", "", k[1], k[0], short, "=AbC1", end, "after"].joined(separator: "\n")
        let out = Redactor().redact(input)
        XCTAssertEqual(out.text, ["[PRIVATE_KEY]", "Version: GnuPG v2", "Comment: https://example.org", "", "[PRIVATE_KEY]", "[PRIVATE_KEY]",
                                  "[PRIVATE_KEY]", "[PRIVATE_KEY]", end, "after"].joined(separator: "\n"))
        XCTAssertEqual(out.report.counts, ["PRIVATE_KEY": 5])
        // Quoted, as in a mail or a comment: the mark in front of each line is set aside, so the
        // short last line and the checksum line go too.
        for mark in ["> ", "# ", "| ", ">"] {
            let quoted = input.components(separatedBy: "\n").map { $0.isEmpty ? String(mark.prefix(1)) : mark + $0 }.joined(separator: "\n")
            let got = r(quoted).components(separatedBy: "\n")
            XCTAssertEqual(got.count, 10, mark)
            XCTAssertEqual(Array(got[4...7]), Array(repeating: "[PRIVATE_KEY]", count: 4), mark)
            XCTAssertEqual(got[1], mark + "Version: GnuPG v2", mark)
            XCTAssertEqual(got[8], mark + end, mark)
            XCTAssertEqual(got[9], mark + "after", mark)
        }
        // Left open (no end line): the short last line and the checksum still go, by the line
        // that follows each.
        let open = [begin, "", k[1], short, "=AbC1"].joined(separator: "\n")
        XCTAssertEqual(r(open), ["[PRIVATE_KEY]", "", "[PRIVATE_KEY]", "[PRIVATE_KEY]", "[PRIVATE_KEY]"].joined(separator: "\n"))
    }

    /// An open block is read for ``KeyBlock/maxLines`` lines and no further.
    func testAnOpenPrivateKeyBlockStopsAtItsLineLimit() {
        let line = Self.keyLines[0]                           // opens with `/`, so only this reading takes it
        let input = ([Self.begin] + Array(repeating: line, count: KeyBlock.maxLines + 3)).joined(separator: "\n")
        let out = r(input).components(separatedBy: "\n")
        XCTAssertEqual(out.count, KeyBlock.maxLines + 4)
        XCTAssertTrue(out.prefix(KeyBlock.maxLines + 1).allSatisfy { $0 == "[PRIVATE_KEY]" })
        XCTAssertEqual(Array(out.suffix(3)), Array(Self.ownPasses.redact(input).text.components(separatedBy: "\n").suffix(3)))
    }

    // MARK: numbers

    func testSSNWithDotsAndAfterItsWord() {
        for (line, want) in [
            ("SSN 123 45 6789", "SSN [SSN]"), ("SSN 123.45.6789", "SSN [SSN]"), ("SSN 123456789", "SSN [SSN]"),
            ("ssn: 123456789.", "ssn: [SSN]."), ("Social Security Number: 123 45 6789", "Social Security Number: [SSN]"),
            ("SS# 123456789", "SS# [SSN]"), ("born 1980, 123.45.6789 on file", "born 1980, [SSN] on file"),
            ("SSN 123-45-6789", "SSN [SSN]"), ("ssnNumber: 123456789", "ssnNumber: [SSN]"), ("userSsnNumber: 123456789", "userSsnNumber: [SSN]"),
        ] {
            XCTAssertEqual(r(line), want, line)
        }
        stays(["order 123 45 6789 shipped", "ref 123456789", "version 123.45.6789.1", "build 1.123.45.6789",
               "SSN 000 12 3456", "SSN 666456789", "SSN 923456789", "SSN 123 00 6789", "SSN 1234567890",
               "session 123456789", "ssn-like id abcdefghijklmnopqrstu 123456789"])
        // The word inside a field name, and the dashes and gaps a word processor or OCR leaves.
        for (line, want) in [
            ("ssn_number: 123456789", "ssn_number: [SSN]"), ("user_ssn: 123456789", "user_ssn: [SSN]"),
            ("\"employeeSSN\": 123456789", "\"employeeSSN\": [SSN]"), ("socialSecurityNumber: 123456789", "socialSecurityNumber: [SSN]"),
            ("social_security_number=123456789", "social_security_number=[SSN]"), ("soc sec 123456789", "soc sec [SSN]"),
            ("SSN 123\u{2013}45\u{2013}6789", "SSN [SSN]"), ("SSN 123  45  6789", "SSN [SSN]"), ("SSN 123\u{00A0}45\u{00A0}6789", "SSN [SSN]"),
        ] {
            XCTAssertEqual(r(line), want, line)
        }
        stays(["ISSN 123456789", "lessn 123456789", "assns 123456789", "DNSSN 123456789", "SSN 123 45  6789",
               "pages 123\u{2013}45\u{2013}6789"])
    }

    func testBarePhoneNumberAfterAPhoneWord() {
        for cue in ["phone", "Phone:", "tel:", "mobile", "cell", "fax", "sms", "Telephone", "WhatsApp", "phone_number:", "\"phoneNumber\":",
                    "home_phone =", "customerPhone:", "userMobile:", "fax_no:", "call me at", "Call us on", "call back at",
                    "mobileNumber:", "telNumber:", "userMobileNumber:", "cellPhone"] {
            XCTAssertEqual(r("\(cue) 4155552671 now"), "\(cue) [PHONE] now", cue)
        }
        XCTAssertEqual(r("tel 14155552671."), "tel [PHONE].")
        XCTAssertEqual(r("call (415) 555-2671 now"), "call [PHONE] now")
        // The word has to be within 20 characters before the number.
        stays(["id 4155552671", "order 4155552671", "call 1700000000 now", "phone 0155552671", "phone 4151552671",
               "phone 41555526710", "syscall 4155552671", "call the function with the id 4155552671 and wait"])
        // The word and the number are on one line, whatever ends the line.
        stays(["phone\rOrder 4155552671", "phone\u{2028}Order 4155552671", "SSNumber 123456789", "telemetry 4155552671", "cellId: 2938475610"])
        // `call` alone is as often a function call, and an id is not a number to ring.
        stays(["call 4155552671 now", "Call ID: 2938475610", "RPC call 2456789012 took 3ms", "Cell ID: 2938475610",
               "phone_id: 4155552671", "phone ids 4155552671", "hotel 4155552671", "cancelled 4155552671", "intel 4155552671",
               "callback at 4155552671", "recall at 4155552671"])
    }

    func testCardBesideAShortNumberOrWithDotsOrWideGaps() {
        let c = Self.card
        for (line, want) in [
            ("card \(c) 12/27", "card [CARD] 12/27"), ("card \(c) 123", "card [CARD] 123"), ("ref 12 \(c)", "ref 12 [CARD]"),
            ("card \(c.replacingOccurrences(of: " ", with: "-")) 123", "card [CARD] 123"),
            ("card \(c.replacingOccurrences(of: " ", with: "")) 123", "card [CARD] 123"),
            ("card \(c.replacingOccurrences(of: " ", with: "."))", "card [CARD]"),
            ("card \(c.replacingOccurrences(of: " ", with: ".")).", "card [CARD]."),
            ("card \(c.replacingOccurrences(of: " ", with: "  "))", "card [CARD]"),
            ("card 4111 1111  1111 1111", "card [CARD]"),
            ("amex 3782.822463.10005", "amex [CARD]"), ("amex 3782 822463 10005 1234", "amex [CARD] 1234"),
            ("card \(c)", "card [CARD]"), ("\(c) 2027", "[CARD] 2027"),
            // After a date or a four-digit number: the candidate is cut at 19 digits, inside the card.
            ("2026-12-22 \(c) $54.00", "2026-12-22 [CARD] $54.00"), ("Order 5521 \(c)", "Order 5521 [CARD]"),
            ("ids 5521 \(c.replacingOccurrences(of: " ", with: "-"))", "ids 5521 [CARD]"),
        ] {
            XCTAssertEqual(r(line), want, line)
        }
        // A card read past its candidate must end the run of digits, so a row of figures gets
        // one more try at its end and no more.
        asBefore(["Order 5521 \(c) 9", "2019 2020 2021 2022 2023 2024 2025", "1990 1991 1992 1993 1994 1995 1996 1997"])
        // 4-6-4 (Diners Club) and 19 digits, each beside a short number.
        XCTAssertEqual(r("diners 3056 930902 5904 12/27"), "diners [CARD] 12/27")
        XCTAssertEqual(r("ref 12 6212 3456 7890 1234 569"), "ref 12 [CARD]")
        stays(["version 4111.1111.1111.1112", "v 4111.1111.1111.1111.5", "2019 2020 2021 2022 2023 2024",
               "1024  2048  4096  8192", "sizes 0111 1111 1111 1111 12", "9111 1111 1111 1111 12", "4111  1111  1111  1111  2027",
               "1.4111.1111.1111.1111"])
    }

    /// A card form in a screenshot, read as one line: wide gaps between the groups, and the
    /// expiry date right after the card, or the security code and then the expiry date.
    func testCardWithWideGapsAndItsExpiryRightAfterIt() {
        let c = Self.card, w = c.replacingOccurrences(of: " ", with: "  "), w3 = c.replacingOccurrences(of: " ", with: "   ")
        for (line, want) in [
            ("card \(w)  12/27", "card [CARD]  12/27"), ("\(w) 12/27", "[CARD] 12/27"), ("\(w3)   12/2027", "[CARD]   12/2027"),
            ("\(w)  1/27", "[CARD]  1/27"), ("\(w)  09 / 27", "[CARD]  09 / 27"), ("\(w)  12/27/2026", "[CARD]  12/27/2026"),
            ("card 4111 1111  1111 1111 12/27", "card [CARD] 12/27"),
            ("Card number  \(w)  12/27  123", "Card number  [CARD]  12/27  123"),
            ("\(w)  123  12/27", "[CARD]  123  12/27"), ("\(w)  12/27.", "[CARD]  12/27."), ("\(w) 12/27 Jane Doe", "[CARD] 12/27 Jane Doe"),
            ("amex 3782  822463  10005  04/28", "amex [CARD]  04/28"), ("amex 3782  822463  10005  1234  04/28", "amex [CARD]  1234  04/28"),
            ("diners 3056  930902  5904  12/27", "diners [CARD]  12/27"),
            ("6212  3456  7890  1234  569  12/27", "[CARD]  12/27"),
            // Nineteen digits whose first sixteen pass the checksum too: the longest grouping is
            // read first, so the last group is not taken for a security code and left showing.
            ("6212  3456  7890  1232  563  12/27", "[CARD]  12/27"),
            // A number more than three spaces before the card is not beside it.
            ("2019    \(w)  12/27", "2019    [CARD]  12/27"),
            // Two cards on one line, each with its own expiry.
            ("\(w)  12/27 and \(w)  01/29", "[CARD]  12/27 and [CARD]  01/29"),
            // The cost: four figures that pass the checksum and start with 2 to 6, with a month
            // and a year right after them, read as a card.
            ("2023  2024  2025  2026  12/27", "[CARD]  12/27"),
        ] {
            XCTAssertEqual(r(line), want, line)
        }
        // Ordinary rows that must read as they did. Every row here has four figures that pass
        // the checksum and start with 2 to 6 (the card stands in for such figures), so only
        // what stands around them keeps the row.
        asBefore([
            // A table: a fifth figure of four digits or of three, with or without more after it.
            "\(w)  2027", "\(w)  2027  2028", "2023  2024  2025  2026  2027", "2023  2024  2025  2026  2027  2028",
            "2023  2024  2025  2026  365", "2100  2900  1800  1950  350", "\(w)  123", "\(w)  123.", "\(w) 123 Jane Doe",
            "\(w)  123%", "2100  2900  1800  1950  250ms", "amex 3782  822463  10005  1234", "diners 3056  930902  5904  1234",
            // Not from the middle of a row: a number before the first group, or a first group
            // that is the end of a date, a decimal or a hyphenated number.
            "2019  \(w)  12/27", "12  \(w)  12/27", "Order 5521  \(w)  12/27", "12/2026  1100  3000  5600  12/27",
            "3.\(w)  12/27", "1-\(w)  12/27", "10:\(w)  12/27", "2025\u{2013}\(w)  12/27",
            // After it, a number that is not an expiry date: an order or invoice number, a phone
            // number, an amount, a time, a count, a date written another way, a ratio.
            "\(w)  12345", "\(w)  123456", "\(w)  20261222", "\(w)  555-0199", "\(w)  415 555 2671", "\(w)  123.45",
            "\(w)  123,456", "\(w)  12:30", "\(w)  12", "\(w)  7", "\(w)  2026-12-22", "\(w)  123/45", "\(w)  123 4",
            "\(w)  3/10.5", "\(w)  12/27.5", "\(w)  12/27-28", "\(w)  12/27:30",
            // Not a month, or not a year.
            "\(w)  13/27", "\(w)  0/27", "\(w)  00/27", "\(w)  12/271", "\(w)  12/7", "\(w)  12/20271",
            // A fraction or a ratio with a unit: a four-digit year is 2000 to 2099, and no
            // letter or percent sign comes right after the year.
            "\(w)  1/1000", "\(w)  12/1024", "\(w)  12/1999", "\(w)  12/2100", "\(w)  8/16GB", "\(w)  10/50ms", "\(w)  3/10%",
            // A code is three digits, or four only after a group of five; and only one code.
            "\(w)  1234  12/27", "\(w)  12  12/27", "\(w)  123  456  12/27", "amex 3782  822463  10005  12345  04/28",
        ])
        // Figures that fail the checksum or start outside 2 to 6 stay whatever follows.
        stays(["4111  1111  1111  1112  12/27", "1024  2048  4096  8192  12/27", "9111  1111  1111  1111  12/27",
               "2019  2020  2021  2022  12/27", "totals 1200  3400  5600  7800  12/27", "2026  1222  1030  4512  04/27"])
    }

    // MARK: markup files

    /// A late hit in a first reading of a markup file must not stop a later reading that hides
    /// more (``AddedReadings``): the file is read once more without the added readings, and
    /// their result stands only when it shows nothing that reading hides. Here the key split by
    /// formatting inside a variant header group is masked only by the variant reading, which
    /// runs only when the plain reading masked nothing, and the phone line is one only a late
    /// reading masks.
    func testAMarkupFileWithALateHitHidesWhatItHidWithoutOne() {
        let key = a("IOSFODNN" + Self.m + "7EXAMPLE")
        let header = "{\\headerr AK{\\b IA}\(key)}x\\par"
        // Control: alone in the file, the key is masked.
        let alone = Redactor().redactMarkup("{\\rtf1 \(header)}", format: .rtf).text
        XCTAssertFalse(alone.contains(key), alone)
        // With the phone line beside it, the key is still masked.
        let mixed = Redactor().redactMarkup("{\\rtf1 \(header) phone 4155552671\\par}", format: .rtf).text
        XCTAssertFalse(mixed.contains(key), mixed)
        // Where the late hit takes nothing from another reading, the file gets it.
        let sources: [(String, MarkupDecode.Format)] = [("{\\rtf1 phone 4155552671\\par}", .rtf),
                                                        ("<p>phone 4155552671</p>", .markup)]
        for (source, format) in sources {
            let out = Redactor().redactMarkup(source, format: format)
            XCTAssertFalse(out.text.contains("4155552671"), out.text)
            XCTAssertEqual(out.report.counts["PHONE"], 1, "\(out.report.counts) for \(source)")
        }
    }

    /// A late hit only a view finds. The value has a control word inside it, so the source
    /// pass cannot read it and the result with the late hit is a view, not the source with a
    /// mask. Without the late readings nothing is masked and the result is the input, which
    /// shows everything, so the result with them stands (two seeds of
    /// RTFSkippedGroupJoinTests.testNeverShowsAPieceMainHid, which runs its own reference
    /// reading with the late readings on).
    func testALateHitOnlyAViewFindsStands() {
        let tail = "Zx9q" + "LmW4"
        let onlyInAView = "{\\rtf1 {\\footnote see below. }\\pin0 password:x!9$ \\pin0  x!9$\(tail)kQ#2\\par \\pin0 {\\footer {\\footnote see below. }\\par}"
        let without = AddedReadings.$off.withValue(true) { Redactor().redactMarkup(onlyInAView, format: .rtf).text }
        XCTAssertEqual(without, onlyInAView, "the reading without the late readings masks nothing here")
        let out = Redactor().redactMarkup(onlyInAView, format: .rtf).text
        XCTAssertFalse(out.contains(tail), out)
        XCTAssertTrue(out.contains("[SECRET]"), out)
        // A stated limit: here the late hit changes which view is printed, and the checks
        // cannot tell that the new view shows nothing the other reading hid (its words are
        // glued differently), so the reading without the late readings stands and the late
        // hit is lost for this file. Never less than before the late readings existed.
        let otherView = "{\\rtf1 apikey=qODNN7EXAMPLE {\\*\\bkmkstart a}token=\\pin0 hunttoken={\\*\\atrfstart 1}{\\*\\bkmkstart a}password:kQ#2password:\\plain \(tail){\\fonttbl{\\f0 Arial;}} \\par}"
        let before = AddedReadings.$off.withValue(true) { Redactor().redactMarkup(otherView, format: .rtf).text }
        XCTAssertTrue(before.contains(tail), "the reading without the late readings shows it: \(before)")
        XCTAssertEqual(Redactor().redactMarkup(otherView, format: .rtf).text, before)
        // The rule itself: the input shows everything, a view with more masked stands, and a
        // result that shows a word the other reading hid does not.
        XCTAssertTrue(Redactor.addedStands("x [SECRET]", over: "{\\rtf1 x y}", input: "{\\rtf1 x y}", format: .rtf))
        XCTAssertTrue(Redactor.addedStands("<p>a [PHONE]</p>", over: "<p>a 1</p>", input: "<p>a 1 b</p>", format: .markup))
        XCTAssertFalse(Redactor.addedStands("key hunter22zq [SECRET]", over: "key [SECRET] tail", input: "{\\rtf1 key hunter22zq tail}", format: .rtf))
        XCTAssertFalse(Redactor.addedStands("<p>hunter22zq</p>", over: "<p>[SECRET]</p>", input: "<p>hunter22zq</p>", format: .markup))
    }

    /// A reading started inside another one's (a fresh redactor called while a file is being
    /// read) tells the one around it that an added reading hit, so that one's check runs too.
    func testANestedMarkupReadingTellsTheOneAroundIt() {
        let around = AddedReadings.Witness()
        let out = AddedReadings.$witness.withValue(around) {
            Redactor().redactMarkup("<p>phone 4155552671</p>", format: .markup).text
        }
        XCTAssertFalse(out.contains("4155552671"), out)
        XCTAssertTrue(around.hit)
        let quiet = AddedReadings.Witness()
        _ = AddedReadings.$witness.withValue(quiet) { Redactor().redactMarkup("<p>order 4155552671</p>", format: .markup) }
        XCTAssertFalse(quiet.hit)
    }

    // MARK: every late reading only adds

    /// The builtins with every late reading stripped redact as the rules' own passes do. Over
    /// every line of this file's shapes and seeded mixes of their parts, the full output must
    /// be the stripped output with some stretches turned into tokens: nothing it hid shows.
    func testLateReadingsNeverShowWhatTheRulesOwnPassesHid() throws {
        let full = Redactor(), plain = Self.ownPasses
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        let pw = Self.a("hunter" + Self.m + "2pass"), sig = Self.a("5d672d79c15b1316" + Self.m + "2d9279b0855cfba6")
        let frags = ["password: ", "password=", "\"password\": \"", "passcode: ", "DB_PASSWORD: ", "pwd: ", "pass: ",
                     "Authorization: ", "Digest ", "AWS4-HMAC-SHA256 ", "Bearer ", "username=\"alice\", ", "Signature=\(sig)",
                     "response=\"\(sig)\"", "SSN ", "ssn: ", "phone ", "call ", "tel:", "card ", "acct ", "routing ",
                     "123 45 6789", "123.45.6789", "123456789", "4155552671", Self.card, Self.card.replacingOccurrences(of: " ", with: "."),
                     Self.card.replacingOccurrences(of: " ", with: "  "), "12/27", "123", "12 ", "021000021",
                     "correct horse battery staple", "correcthorse", pw, "is required", "user: bob", "\\\"", "\"", "'", " # ", ", ",
                     "; ", " ", " ", "  ", "\t", ".", " Next", "postgres://admin:\(pw)@", "${DB_HOST}/db", "%2Fvar%2Frun/db", "/db",
                     "db.example.com", #"https:\/\/"#, #"postgres:\/\/app:"# + pw + "@", #"db.internal:5432\/app"#,
                     "bob@example.org", "10 0 0 1", "fe80::1", Self.begin, Self.keyLines[0], Self.keyLines[1], Self.end, "\n", "\n", "```\n"]
        var state: UInt64 = 0x1A7E
        func next(_ n: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(n))
        }
        var widened = 0, lines = 0
        for _ in 0..<4000 {
            var s = ""
            for _ in 0..<(2 + next(9)) { s += frags[next(frags.count)] }
            if s.contains("[") || s.contains("]") || SpacedQuadDifferentialTests.holdsSentinel(s) { continue }
            lines += 1
            let a = plain.redact(s), b = full.redact(s)
            if a.text != b.text { widened += 1 }
            XCTAssertTrue(try SpacedQuadDifferentialTests.hidesAtLeast(b.text, a.text, token: token),
                          "the full output shows text the rules' own passes hid\n in:    \(s.debugDescription)\n plain: \(a.text.debugDescription)\n full:  \(b.text.debugDescription)")
            XCTAssertEqual(b.text.components(separatedBy: "\n").count, s.components(separatedBy: "\n").count, "line count: \(s.debugDescription)")
            XCTAssertTrue(b.report.counts.values.allSatisfy { $0 > 0 }, "\(b.report.counts) for \(s.debugDescription)")
        }
        XCTAssertGreaterThan(lines, 3000)
        XCTAssertGreaterThan(widened, 300, "too few lines widened: the run proves nothing")
    }

    /// Each new reading on a 100,000-character line built to make it rescan.
    func testLateReadingsFinishFastOnHundredThousandCharacterLines() {
        let n = 100_000
        func rep(_ s: String) -> String { String(repeating: s, count: n / s.count) }
        let head = a("-----BEGIN PRIV" + Self.m + "ATE KEY-----")
        let shapes: [String] = [
            rep("password: "), rep("password: \""), rep("password: 'a "), rep("password: a b "), "password: " + rep("ab "),
            rep("password:"), rep("pwd:"), rep("password:a"), "password: " + rep("a"), rep("password: a  "),
            head + "\n" + rep("x\n") + "-----END", rep(head + "\nx\n"), head + "\n" + rep("-----BEGIN\n"),
            rep("5521 4111 1111 1111 1111 "), rep("4111 1111 1111 1111 1111 1111 "), rep("2026-12-22 "), rep("phone_number: "), rep("ssn_"),
            rep("Authorization=Digest a=b "), rep("postgres://{u}:{p}@{h} "),
            "password: \"" + rep("a\\\""), rep("Authorization: Digest a=b, "), "Authorization: Digest a=" + rep("b, c=\""),
            rep(head + "\n"), head + "\n" + rep("QUJD\n"), head + "\n" + rep("A"), head + "\n" + rep("QUJD\n\n\n"),
            head + "\nQUJD\n" + rep(" ") + "\n" + head + "\nQUJD\n" + rep(" "),
            rep("SSN 123 45 6789 "), "SSN " + rep("1"), rep("phone "), "phone " + rep("4"), rep("4111 1111 1111 1111 12 "),
            rep("4111.1111.1111.1111."), rep("4111  "), rep(#":\/\/"#), rep(#"a:\/\/b:c@d "#), rep("postgres://u:p@$"),
            "postgres://u:" + rep("a@$"), "postgres://u:" + rep("a@/"),
        ]
        let redactor = Redactor()
        for s in shapes {
            let start = Date()
            _ = redactor.redact(s)
            XCTAssertLessThan(Date().timeIntervalSince(start), 20.0, String(s.prefix(40)).debugDescription)
        }
    }

    /// Each reader alone, on the shapes built to make it rescan, at one length and at four
    /// times that length. A linear reader takes about four times as long; a quadratic one
    /// sixteen times (`password:` repeated with no space was one). The bound is eight times,
    /// with a floor so a run too short to time cannot fail.
    func testEachLateReaderScalesLinearly() {
        let head = a("-----BEGIN PRIV" + Self.m + "ATE KEY-----")
        let readers: [(name: String, read: (String) -> [NSRange], shapes: [(Int) -> String])] = [
            ("PassPhrase", { PassPhrase.ranges(in: $0) }, [
                { String(repeating: "password:", count: $0 / 9) }, { String(repeating: "pwd:", count: $0 / 4) },
                { String(repeating: "password: \"", count: $0 / 11) }, { String(repeating: "password: a b ", count: $0 / 14) },
                { "password: " + String(repeating: "a", count: $0) }, { "password: \"" + String(repeating: "a\\\"", count: $0 / 3) },
                { String(repeating: "password: a  ", count: $0 / 13) },
            ]),
            ("AuthHeader", { AuthHeader.ranges(in: $0) }, [
                { String(repeating: "Authorization: Digest a=b, ", count: $0 / 27) },
                { "Authorization: Digest a=" + String(repeating: "b, c=\"", count: $0 / 6) },
                { String(repeating: "Authorization=Digest ", count: $0 / 21) },
            ]),
            ("KeyBlock", { KeyBlock.bodyRanges(in: $0) }, [
                { String(repeating: head + "\n", count: $0 / 28) }, { head + "\n" + String(repeating: "x\n", count: $0 / 2) + "-----END" },
                { String(repeating: head + "\nx\n", count: $0 / 30) }, { head + "\n" + String(repeating: "-", count: $0) },
                { String(repeating: head + "\n" + String(repeating: "x\n", count: 600), count: max(1, $0 / 1228)) },
                { String(repeating: head + " ", count: $0 / 28) + "\nx" },
            ]),
            ("NumberCues.ssn", { NumberCues.ssnRanges(in: $0) }, [
                { String(repeating: "SSN 123 45 6789 ", count: $0 / 16) }, { "SSN " + String(repeating: "1", count: $0) },
                { String(repeating: "ssn_", count: $0 / 4) }, { String(repeating: "social security ", count: $0 / 16) + "123456789" },
            ]),
            ("NumberCues.phone", { NumberCues.phoneRanges(in: $0) }, [
                { String(repeating: "phone ", count: $0 / 6) }, { "phone " + String(repeating: "4", count: $0) },
                { String(repeating: "call me at ", count: $0 / 11) }, { String(repeating: "phone_number: 4155552671 ", count: $0 / 25) },
            ]),
            ("PaymentCard.late", { PaymentCard.lateRanges(in: $0) }, [
                { String(repeating: "4111 1111 1111 1111 12 ", count: $0 / 23) }, { String(repeating: "5521 4111 1111 1111 1111 ", count: $0 / 25) },
                { String(repeating: "4111 ", count: $0 / 5) }, { String(repeating: "4111.1111.1111.1111.", count: $0 / 20) },
                { String(repeating: "4111  ", count: $0 / 6) }, { String(repeating: "2026-12-22 ", count: $0 / 11) },
                { String(repeating: "4111  1111  1111  1111  12/27 ", count: $0 / 30) }, { String(repeating: "4111  1111  1111  1111  12 /   ", count: $0 / 31) },
                { String(repeating: "4111  1111  1111  1111  123  12 ", count: $0 / 32) }, { String(repeating: "4", count: $0) + "  1111" },
            ]),
            ("URLCreds.wide", { URLCreds.wideHostRanges(in: $0) }, [
                { String(repeating: "postgres://u:p@$ ", count: $0 / 17) }, { "postgres://u:" + String(repeating: "a@$", count: $0 / 3) },
                { String(repeating: "postgres://{u}:{p}@{h} ", count: $0 / 23) }, { "postgres://u:" + String(repeating: "{", count: $0) + "@$" },
            ]),
            ("EscapedSlash", { EscapedSlash.urlCredsRanges(in: $0) + EscapedSlash.slackWebhookRanges(in: $0) }, [
                { String(repeating: #":\/\/"#, count: $0 / 5) }, { String(repeating: #"a:\/\/b:c@d "#, count: $0 / 12) },
            ]),
        ]
        func seconds(_ body: () -> Void) -> TimeInterval {
            var best = TimeInterval.infinity
            for _ in 0..<3 {
                let start = Date()
                body()
                best = min(best, Date().timeIntervalSince(start))
            }
            return best
        }
        let n = 50_000
        for reader in readers {
            for (k, shape) in reader.shapes.enumerated() {
                let small = shape(n), large = shape(4 * n)
                let t1 = seconds { _ = reader.read(small) }, t4 = seconds { _ = reader.read(large) }
                XCTAssertLessThan(t4, 8 * max(t1, 0.02), "\(reader.name) shape \(k): \(t1) s at \(n), \(t4) s at \(4 * n)")
            }
        }
    }

    /// A key name written with a space (`API key: <v>`), over a value TOKEN does not find random enough.
    func testAKeyNameWithASpace() {
        let value = "9f3b61c07ad24e58" + "b1c6f02e7d9a4835"
        for name in ["API key: ", "API Key = ", "Secret access key: ", "App key:\t"] {
            XCTAssertEqual(Redactor().redact(name + value).text, name + "[SECRET]")
        }
        XCTAssertEqual(Redactor().redact("API key: " + "demo" + "1234&token=").text, "API key: [SECRET]&token=")
        for line in ["API key: created 3 days ago", "Access key: required", "Primary key: order_id_2026", "App key: F12", "Client key: SHA-256",
                     "Private key: id_ed25519", "Monkey: banana2026x", "The API key expires on 2026-12-31", "API key: not set"] {
            XCTAssertEqual(Redactor().redact(line).text, line)
        }
    }
}
