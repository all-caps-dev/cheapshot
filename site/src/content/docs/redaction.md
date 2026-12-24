---
title: Redaction
description: The built-in rule table, custom rules, the stdin text mode, and what redaction does not promise.
---

Redaction is on by default. Every run replaces each hit with the rule's name in
brackets, so `AKIAIOSFODNN7EXAMPLE` becomes `[AWS_KEY]` and the shape of the
line survives. `--raw` turns redaction off for one run and prints the OCR text as
recognized. To turn it off for every run, see
[Turn redaction off](#turn-redaction-off).

The rules are ordered most specific first, so a key is never eaten by a looser
rule. Several run a check on the match (a checksum, a decode, a digit count) and drop it when the check
fails, and one only fires when an account cue sits nearby.

## Built-in rules

| Rule | Catches | Validator | Example |
|---|---|---|---|
| `AWS_KEY` | AKIA, ASIA, AGPA, AIDA, AROA, AIPA, ANPA or ANVA plus 16 characters, or `A3T` plus 17 | none | `AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE` |
| `GITHUB_PAT` | `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_` | none | `token ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789` |
| `GITLAB_PAT` | `glpat-` plus 20 or more characters | none | `glpat-...` |
| `ANTHROPIC_KEY` | `sk-ant-` keys (api, admin, oat) | none | `sk-ant-api03-...` |
| `OPENAI_KEY` | `sk-`, `sk-proj-`, `sk-svcacct-`, `sk-admin-`, `sk-live-` | skips a CSS class of short hyphenated lowercase words, unless a key word comes right before it | `sk-proj-...` |
| `STRIPE_KEY` | `sk_` and `rk_` live, test or prod keys, `whsec_` signing secrets | none | `sk_live_...` |
| `SLACK_WEBHOOK` | `hooks.slack.com` webhook URLs, also written with JSON-escaped slashes (`https:\/\/hooks...`) | none | `https://hooks.slack.com/services/T.../B.../...` |
| `DISCORD_WEBHOOK` | Discord webhook URLs, with or without an API version in the path (`/api/v10/webhooks/`), also written with JSON-escaped slashes | none | `https://discord.com/api/webhooks/<id>/<token>` |
| `SLACK_TOKEN` | `xoxb`, `xoxp`, `xoxa`, `xoxo`, `xoxs`, `xoxr`, `xoxe`, `xapp` | none | `xoxb-1234567890-...` |
| `NPM_TOKEN` | `npm_` plus 36 characters | none | `npm_...` |
| `PYPI_TOKEN` | `pypi-AgEIcHlwaS5vcmc` upload tokens | none | `pypi-AgEIcHlwaS5vcmc...` |
| `HF_TOKEN` | Hugging Face `hf_` tokens | none | `hf_...` |
| `TAILSCALE_KEY` | `tskey-auth-`, `tskey-api-`, `tskey-client-` keys, the older dash-free `tskey-` keys and OAuth access tokens (`tskey-` plus 16 or more letters and digits) | none | `tskey-auth-k123CNTRL-...` |
| `ONEPASSWORD_TOKEN` | 1Password service account tokens (`ops_eyJ`) | none | `ops_eyJ...` |
| `ONEPASSWORD_SECRET_KEY` | the `A3-` Secret Key from an Emergency Kit | none | `A3-ASWWYB-798JRY-...` |
| `OP_REF` | `op://` secret references, which name the vault and item | none | `op://Private/Postgres/password` |
| `GOOGLE_API_KEY` | `AIza` plus 35 characters | none | `AIzaSy...` |
| `GOOGLE_OAUTH_SECRET` | `GOCSPX-` client secrets | none | `GOCSPX-...` |
| `TWILIO_KEY` | `SK` plus 32 hex (API key SID) | none | `SK2a7f...` |
| `AZURE_CLIENT_SECRET` | Entra client secrets with `Q~` in the fourth and fifth places | none | `abc8Q~...` |
| `VAULT_TOKEN` | HashiCorp Vault `hvs.`, `hvb.`, `hvr.` tokens | none | `hvs.CAES...` |
| `JWT` | three base64url segments starting `eyJ` | none | `eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxw...` |
| `PRIVATE_KEY` | a PEM header, or a PGP private key block header, and each line of key material below it, one token a line, also when each line is quoted (`> `, `# `, `| `) | none | `-----BEGIN RSA PRIVATE KEY-----` |
| `URL_CREDS` | the `user:password` part of a URL; scheme and host stay; also before a host that is not written out (`@${DB_HOST}`, `@%2Fvar%2Frun`, `@/db`) unless the password is itself only a reference (`{user}:{password}@{host}`), and in a URL written with JSON-escaped slashes (`postgres:\/\/...`) | none | `postgres://[URL_CREDS]@db:5432/app` |
| `BEARER` | `Bearer` followed by 16 or more token characters | none | `Authorization: Bearer abcdef0123456789abcdef` |
| `BASIC_AUTH` | `Basic` plus base64 that decodes to `user:password` | decodes, needs a colon | `Authorization: Basic YWxhZGRpbjpvcGVuc2VzYW1l` |
| `SECRET` | the value after `password=`, `api_key:`, `API key:`, `client_secret =`, `X-API-Key:`, OAuth callback `code=` in URLs, and similar; after a password key (`password`, `passwd`, `passphrase`, `passcode`, `pwd`) also a value with spaces, in quotes or after `:` (`password: correct horse battery staple`), and a quoted value with an escaped quote in it; the whole parameter list of an `Authorization` header (AWS Signature Version 4, Digest and other schemes written as a list of `name=value` parameters) | drops placeholders and code; a value with spaces stays when it reads as a sentence, a label or code (`password: is required`, `password: await hash(input)`) | `DB_PASSWORD=[SECRET]` |
| `EMAIL` | addresses; a scale suffix like `@2x.png` is not one | none | `user ryan@example.com` |
| `SSN` | US social security numbers with hyphens or dots between the groups, and with a space, a dash or nothing between them after `SSN` or `social security` (`ssn_number: 123456789`); the invalid prefixes are excluded | none | `SSN 123-45-6789` |
| `PRODUCT_KEY` | Windows and Office keys: five groups of five from the product-key alphabet | none | `VK7JG-NPHTM-C97JM-9MPGT-3V66T` |
| `IBAN` | international bank account numbers, spaced or not; a number or currency code after one is left out | ISO 13616 mod-97 | `DE89 3704 0044 0532 0130 00` |
| `ROUTING` | a 9 digit ABA number | ABA checksum | `routing 021000021` |
| `CARD` | 13 to 19 digits, outside product IDs in URL paths; also with dots or wide gaps between the groups (`4111.1111.1111.1111`), and with a short number beside it, such as an expiry date or a security code; with wide gaps, when the expiry date comes right after the card, as a card form reads in a screenshot | Luhn; unspaced runs starting 0, or 1 unless 15 digits, are skipped; the dotted, wide and beside-a-number forms are checked more strictly, so they are read only where they look like a card as printed | `card 4111 1111 1111 1111` |
| `BANK_ACCT` | 8 to 17 digits after an account cue or a redacted routing number | none | `acct 12345678` |
| `PHONE` | US phone formats, `+` international numbers with 8 to 15 digits, and a bare ten digits after a phone word (`phone 4155552671`, `phone_number: 4155552671`) | international: 8 to 15 digits, a separator, not a date | `(415) 555-0132`, `+44 7911 123456` |
| `TOKEN` | opaque mixed case runs of 20 characters or more | looks like a secret | `dGhpcyBpcyBhIHNlY3JldCB0b2tlbiBub2JvZHkgc2hvdWxkIHNlZQ==` |
| `IPV6` | full, compressed (`fe80::1`) and v4-mapped (`::ffff:10.0.0.1`) addresses, also with a netstat `.port` tail; a `::` at the start needs two groups after it, so `::1` and `a[::2]` stay; a short two-group form (`1::2`, `a::b`, `Face::Add`) stays, while `dead::beef` and `fe80::1C2b` go; one OCR space beside a colon (`2001:db8: 85a3::1`, `fe80 :: 1`) does not hide it; a label glued on with a colon (`IPv6:2001:db8::1`, `src:fe80::1`) does not hide it; an EUI-64 (`02:1a:2b:ff:fe:3c:4d:5e`) is redacted too, since it can carry a MAC; a spaced-digit IPv4 joined to the address by a colon (`10 0 0 1 : fe80::1`) goes with it as one `IPV6` token, also where the quad ends a sentence, follows a dot or has a tab or any Unicode space between its octets (`fe80::1 : 10 0 0 1.` prints `[IPV6].`), has a netstat port after it (`fe80::1 : 10 0 0 5.443` prints `[IPV6].443`) or kept some of its dots (`fe80::1 : 10.0 0 1` prints `[IPV6]`), and so do numbers that read as a spaced quad right beside an address (`2001:db8::1 100 200 50 ms` prints `[IPV6] ms`, `fe80::1 3.14.15` prints `[IPV6]`); a complete dotted IPv4 right after an address keeps its own token (`2001:db8::1 192.0.2.1` prints `[IPV6] [IPV4]`) | parses RFC 4291 form | `fe80::1c2b:3d4e:5f60:7182` |
| `IPV4` | every complete dotted quad, public or private, with the octet range checked, including the first four parts of a five-part run (`10.0.0.5.443`); a run of six or more parts that holds a quad (an OID) goes whole, as does a run of five or more right after `version` or `ver`; a four-part version string (`version 1.2.3.4`) redacts too, and a cut-off `10.10.1...` stays; a spaced-digit quad (`10 0 0 1`, octets split by a space, a tab, a middle dot (`10·0·0·1`) or any other Unicode space, such as a no-break, thin or figure space, mixed in any way) goes too, also at a sentence period (`10 0 0 1.` prints `[IPV4].`, the period kept outside the token) or after a dot (`.10 0 0 1` prints `.[IPV4]`), or with a netstat port after it (`10 0 0 5.443` prints `[IPV4].443`, and `10 0 0 1.5` prints `[IPV4].5`, as `10.0.0.1.5` does; four single digits go only with a port of two or more digits, so `8 8 8 8.53` prints `[IPV4].53` and `1 2 3 4.5` stays); a quad where OCR kept some of the dots goes too (`10.0 0 1`, `10.0.0 1`, `10 0 0.1`), four or more single digits followed by a number from 10 to 255 go too, less one number (`1 2 3 4 55` prints `1 [IPV4]`), while four or more single digits alone stay (`1 2 3 4`), a dotted number stays (`1.10 0 0 1`, and the same shape `10.0 0 0 1`), two decimals side by side stay (`1.25 1.30`), and a line break ends the quad; accepted cost: four digit groups with tabs or Unicode spaces between them (`12<U+00A0>34<U+00A0>56<U+00A0>78`) and prose like `scores 10 20 30 40.` print `[IPV4]`, and in a run of five spaced numbers the first four go, so `1 10 0 0 5.443` prints `[IPV4] 5.443`, as does a protocol name glued to a digit right before the quad (`tcp4 10 0 0 5.443` prints `tcp[IPV4] 5.443`); a decimal beside spaced numbers can read as a quad with some dots kept (`3.14 15 92` and `12 34 56.7` print `[IPV4]`, `10 20 30 40.5` prints `[IPV4].5`), and so can a three-part version string followed by a small number (`node 18.17.1 20 packages` prints `node [IPV4] packages`, `version 1.2.3 45` prints `version [IPV4]`); and a quad with some dots kept and another number right after it stays (`10.0 0 1 22`) or shows its first number (`192 168.1 20 5` prints `192 [IPV4]`); and single digits followed by a number from 10 to 255 read as a quad, such as a counting row (`1 2 3 4 5 6 7 8 9 10` prints `1 2 3 4 5 6 [IPV4]`, `2 4 6 8 10` prints `2 [IPV4]`) | a run of five or more parts must hold a quad | `10.0.42.7` |

`BANK_ACCT` needs a cue within 20 characters: the word `acct`, `account`,
`a/c` or `micr`, or a `[ROUTING]` marker already placed on the same line by the
rule above it. That is what makes a MICR strip like `021000021 123456789012`
redact both numbers while a bare build number or an elapsed nanosecond count
survives untouched.

`SSN` and `PHONE` ask for a cue the same way before they take a bare run of
digits. Nine digits, or the groups with spaces or a typographic dash between
them, count as an SSN close after `SSN`, `SS#` or `social security`. Ten digits
(or eleven with a leading 1) count as a phone number close after `phone`,
`tel`, `mobile`, `cell`, `fax`, `sms` or `whatsapp`, or after `call` with `at`
or `on` (`call me at 4155552671`). The word may be part of a field name
(`ssn_number:`, `ssnNumber:`, `employeeSSN`, `phone_number:`, `mobileNumber:`,
`customerPhone`). So `ref 123456789`, `id 4155552671`, `Call ID: 2938475610`,
`telemetry 4155552671`, `RPC call 2456789012 took 3ms` and an epoch such as
`1700000000` stay. A bare run of digits is an order number or a timestamp far
more often than either, so one with no such word beside it is left alone and
may still show: add a custom rule when your text writes them another way. An
SSN with dots between its groups (`123.45.6789`) needs no word, as the
hyphenated one does not, so a figure of three, two and four digits written with
dots is read as one.

A password with spaces is taken whole only where it does not read as a
sentence, a label or code: `password: is required`, `Password: Change Password`,
`password: await bcrypt.hash(input, 10)`, `tests pass: 142/150 total` and
`PGPASSWORD=x psql -h db` all stay as they were. That call is made from a list
of everyday words and a few shapes of code, and it errs both ways. A real
passphrase that reads like ordinary text may still show, in whole or in part,
and a few plain words that are no password may be hidden, such as a label in a
language the list does not know. Text read from an image may still show a
password with spaces. Check the result before you share it, and add a custom
rule for a secret whose form you know.

In an HTML, XML or RTF file the readings added in this section (a value with
spaces, a bare SSN or phone number after its word, the wider card, key block,
URL and `Authorization` readings in the table) are used only when the result
shows nothing that the file's result without them hides; where it would, the
file is read as before, and may still show a value these readings hide in plain
text. cheapshot picks between several readings of such a file by what each one
masks, so one more mask could otherwise change the pick.

`SECRET` only fires after a credential keyword (`password`, `passwd`, `pwd`,
`secret`, `token`, `credential`, `api_key`, `access_key`, `client_key`,
`session_id` and similar) followed by `=`, `:`, `=>` or `:=`. A key name
written with a space (`API key:`, `Secret access key:`) counts too, when the
value has eight or more characters with a letter and a digit and does not read
as a file name, a version or a placeholder. A
key that is or ends in `session` or `sid` counts too, alone or with a short
`_`, `-` or `.` suffix (`session_cookie`), with no Cookie header around it:
`{"session": ...}`, `sid=...`, `PHPSESSID=...`, `connect.sid: ...`. The Wi-Fi
keys `ssid`, `bssid` and `ESSID` stay as written on their own or after `_`, and
so do words that only end in `session` (`possession:`, `POSSESSION:`); a camelCase key
(`userSession`) counts, but an all-caps glued `USERSESSION` does not (`USER_SESSION` does). The cost: a key glued to
a word ending in `sid` (`networkSSID`, `callSid`) is masked, and so is a value
the secret check accepts under `session` (`session: AsyncSession`,
`session_start: 2026-12-04T10:00:00Z`). A quoted value that opens with a space
(`"session": " ..."`) still shows outside a Cookie header, and so do a numeric `sid=8472910382` and
Google's `SSID=...` cookie, which reads as the Wi-Fi key. Only the value is
replaced, so the key name still reads. A quoted value runs to its closing quote,
so a comma, semicolon or `&` inside it stays part of the secret. It lets through
values another rule already replaced, whole references such as `${VAR}`,
`$VAR`, `{{ secrets.X }}` and `<placeholder>`, `process.env.X`, `getToken()` and
other code that reads the secret from elsewhere, masks such as `********`, and
letters-only values shorter than ten characters, so `password: forgotten`
survives. A password that merely starts with `$` or `#`, or holds a bracket, is
still caught. Keys that name a count or a kind are not cues: `input_tokens`,
`max_tokens`, `token_count`, `token_type`, `pass_rate`. A number is a secret only
after a password key, so `password=483920` goes and `token_limit: 100000` stays. This is also how hex-only secrets are caught: a hex string after
`client_secret =` goes, a bare commit SHA or sha256 stays. OAuth authorization
codes (`?code=...`, `&code=...`, `#code=...`) in URLs are also masked as `SECRET`
when the URL is on a loopback host (`localhost`, `127.0.0.1`, `[::1]`), carries
an OAuth path segment (`/callback`, `/oauth`, `/auth`, `/login`, `/redirect` and
similar), or has an OAuth sibling parameter (`state=`, `scope=`, `iss=`,
`session_state=`, `client_id=` and similar); `auth_code`, `authorization_code`
and `oauth_code` are cues everywhere, while HTTP status codes (`?code=404`) and
promo codes on unrelated URLs stay untouched.

`CARD` checks the Luhn checksum. An unspaced run that starts with `0`, or with
`1` unless it is 15 digits long, is left alone: epoch timestamps, snowflakes and
many item IDs start that way, and no card network issues such numbers. An
unspaced run in the path of an `http(s)` URL, a scheme-less web URL or a request
path is also left alone when the path segment right before it names a shop
product (`/item/4000123456789017`, `/item/4000123456789017.html`, `/products/`,
`/dp/`), before any `?` or `#`, and nothing in
the host, the path or the 32 characters before the URL names a card or a payment
(`card`, `pay`, `checkout`, `charge`, `billing` and similar). Grouped card
numbers, query and fragment values, chat and media paths (`/messages/`,
`/photos/`, with or without `.html`), `file://` paths and bare card numbers, `4111111111111111.html`
included, are still masked.

A card form in a screenshot, read as one line, often has wide gaps between the
groups and the expiry date right after the number
(`4111  1111  1111  1111  12/27`), sometimes with the security code between
them. The card is hidden there. A longer number, an amount, a time, a phone
number or a bare three-digit figure after four figures is not taken for an
expiry date, so a table of numbers stays as it is. One case is left: four
figures followed by a month and a year, such as
`2023  2024  2025  2026  12/27`, are hidden as a card when they happen to pass
the card checksum and start with 2 to 6. A card number with other numbers
around it in a screenshot may still show, so check a screenshot before you
share it.

An empty pair does not stop the Cookie check. In `Cookie: foo=; sid=<value>`
the first pair has no value; an empty or `""` value is read and kept, and the
check goes on to the next pair.

`OPENAI_KEY` skips an `sk-` run made of short lowercase words, because that is
usually a CSS class (`.sk-cube-grid-container-wrapper`). Such a run
is redacted when a key word comes right before it, which is how a LiteLLM-style
proxy key reads: `Your key sk-my-super-secret-litellm-key`, `token sk-...`,
`` api_key: `sk-...` ``, `OPENAI_KEY_DEV=sk-...`. It is labelled `OPENAI_KEY`, or
`SECRET` where the `SECRET` rule takes it first. A CSS class in a stylesheet or
an HTML class list is still left alone. Known limit: one key per key word, so a
second key of that shape later on the same line is not redacted.

`TOKEN` is the catch-all, and two things keep it from firing on ordinary text:
the pattern needs mixed case, so hex digests such as git SHAs and sha256 sums
pass untouched; the validator lets URLs and absolute paths through and drops
low-entropy runs.

## No rule spans a line

Every built-in rule matches inside a single line. `BEARER` uses `[ \t]+` rather
than `\s+` for exactly this reason. A rule that could cross a newline redacted a
joined document differently from the lines it was joined from, which changed the
line count in the `--json` line array and left the token in the clear there.
The lines of a private key block are read with the header above them in mind,
but each one is replaced on its own line, so the line count stays the same. A
block that is closed by an `-----END` line is read to that line: every line in
it that holds key material goes whole, with any quote mark or `>` in front of
it, and a line of plain words in it stays. A block with no end line is read
less surely, so part of a key that is cut off before its end line may still
show. Treat a private key that was on screen as exposed either way.

OCR often reads one row as two boxes, such as `password:` and its value, so the
text output also reads each row's boxes joined with a space and writes any hit
back into them, keeping the line count. The joined row is read only with the
rules that need a key word in front of the value: `SECRET`, `BEARER`,
`BASIC_AUTH`, `OPENAI_KEY`, and `BANK_ACCT` when the row holds a word such as
`account`. Shape rules (phone, card, routing, email, IP) and custom rules still
match one box at a time, so a row of table cells prints as it did. When a hit
takes the space between two boxes, its token prints in both and counts once.
`cheapshot mask` reads rows the same way and paints every box from the key to
the value, and it paints the whole box of every line the text output changed.

A fence line between two boxes of one row (a monospaced key beside an unfenced
value) does not end the row: the key and the value are still read together. That
reading comes last, and the choices made on the redacted text (which page of a
banded image is printed, which video frames are kept) are made without it, so it
only adds tokens to what is printed. A PDF page marker and the blank line between
pages do end a row.

In a banded read, a box that an earlier reading already changed is checked again
against the banded reading under it: when OCR put a space inside a value
(`= Mn4bV7 cX1zLk`), a `SECRET` value stops at the space and the rest used to
print. The rest of that value is now hidden too, found in the box with spaces
ignored and a glyph or two misread allowed (6 or more characters, at most two
spaces inside). A box on the same line that sits partly under a banded reading,
by less than half, is checked against it too: the hidden value as read, or its
end spilling past the reading's edge (exact characters only, no misread allowed).
Like the fence reading, both come last and only add tokens to what is printed.

A form often sets a tall label beside two short lines, one over the other: a
caption and, under it, the value. The caption joins the label's row and the
value is left out of it. Boxes left out of a row are read once more as one
line, together with the boxes of that row they sit beside, by the same key-word
rules, so the value under `Password:` is hidden and `cheapshot mask` paints it.
The same holds the other way round, for a label under a caption with a tall
value beside both. Text in that place reads as it would right beside the
label: a hint (`At least 8 characters`) stays, a second line of a table
(`Changed` then a date) stays because the word before the date is read with
it, and a date or one long word alone under the caption is hidden, as it is
right beside `Password:`. A box that is itself a field label
(`Username:`) is never hidden by this reading, so an empty field does not take
the next field's label for its value. This reading comes last too, and only
adds tokens to what is printed.

A field's name often has no colon and stands apart from its value: straight
above it on a sign-up form, or far to its left on a settings page. A box that is
only such a name (`Wi-Fi password`, `Client secret`, `API token (optional)`,
`Account number`) is read with the nearest box to its right and the nearest box
under it, by the same key-word rules, and the value is hidden in the text and
painted in a masked or redacted picture. With no colon the name says less than
`password:` does, so the value must also look like a password, a key or a
number of six or more digits. Ordinary text beside or under the name stays: `On`, `Never`,
`Change...`, a date, a plan, a person's name, a help sentence. A password that
reads like an ordinary word, or one in a sentence, may still show, and not every
layout or way of writing a value is read, so check a screenshot before you share it.

Such a name can also be the heading of a list or a table. When two values stand
right under each other beneath it, every value in that column that looks like one
is hidden, down to the first wide gap. Words, dates and amounts in the column
stay, and so do lines of more than three words under a password or key name.
`Routing number` is read as a name here too: 8 or 9 digits under or beside it are
hidden without the checksum. Lists set in other ways can still show a value. A
heading with the word `account` hides any numbers of 8 to 17 digits under it,
customer or account IDs included; in such a list numbers of 6 or 7 digits go too,
and so do the numbers of a second list right below it.

Known limits: a key column beside a value column three or more rows tall is read
as two columns, not as rows, so there only the reading of field names above
applies; the reading of boxes left out of a row has a short reach, in
reading order and along the line, and reads a value OCR split into several boxes as it
would on one line, so a form may still show a value or part of one (check what a form
prints before you share it); in an image, or a whole PDF, where a custom rule
hit took a line break, every fence line still ends a row; a box split inside one
word is not rejoined; a shape cut across two boxes (a phone number, an IPv6
address split at `::`) is not joined; and a custom rule hit that takes a line
break turns the row reading off for the stretch it sits in (that PDF page, or
the lines between two fences).

A custom rule can span lines. It also matches across a code fence line: the
text output puts a ```` ``` ```` line after a monospaced run, and a pattern
such as `creds-begin\n[0-9a-f]{20}` still matches when the fence falls between
its lines. Each line such a hit covers becomes `[NAME]` and the fence
lines stay, so the line count does not change, and `cheapshot mask` paints the
hit too.

## Custom rules

`--rules <file>` adds your own patterns. The file is a JSON array:

```json
[{"name": "TICKET", "pattern": "\\bINT-\\d{6}\\b", "caseInsensitive": true}]
```

Custom rules run before the built-in rules, so a pattern of yours wins over a
looser built-in that would otherwise swallow the same text. A custom rule that
matches only part of a secret can leave the rest of it visible, because the
built-in rule no longer sees the whole secret, so write the pattern to match the
whole thing.

A name is letters, digits, `_` or `-`. It is printed upper case with `-` as `_`,
so `my-rule` prints `[MY_RULE]` and counts under `MY_RULE` in `--json` and
`--stats`: that is the shape a later rule treats as already redacted. Two names
that differ only in case (`host` and `HOST`) are refused as duplicates. When two
names would print the same (`my-rule` and `MY_RULE`), or a name would print as a
built-in's (`aws-key` as `AWS_KEY`), both rules still run and cheapshot warns: a
name already in that shape keeps it, and the other prints with the first free
`_2`, `_3` (`[MY_RULE_2]`, `[AWS_KEY_2]`), so no two rules share a count. A
custom rule named as a built-in in any case (`EMAIL`, `email`) keeps that name
and shares its count, as before, and still runs when that built-in is switched
off; only `aws-key`, whose `-` the shape changes, is moved.

A custom rule may match across lines. The `--json` `lines` array is kept only
when its redacted lines, laid out the way `text` is (code fences, PDF page
markers), rebuild `text` exactly. When a rule's match takes a line break, crosses
a code fence cheapshot adds or a PDF page break, or keys on a fence line, every
line of that image or PDF keeps its number, box and confidence and shows
`[REDACTED]` as the text; `text` and the counts are not affected.

Text files, stdin and PDF text reach your rules with `\n` line ends: CRLF
(Windows) and a lone CR (classic Mac OS) are turned into `\n` first, and the
redacted output uses `\n` too. So write `\n` in a multi-line rule, such as
`creds-begin\n[0-9a-f]{20}`, and it matches a file saved on Windows. In HTML,
XML and RTF files this also covers a carriage return written as an escape
(`&#13;`, `&#xD;`, `&amp;#13;`, RTF `\'0d` or `\u13`): it reads as `\n`, and a
line feed right after it folds into it. That reading is used only when the
file's reading with the CR kept masks nothing, or when it is that reading with
more masked; otherwise the whole file is read with the escaped CR kept, as
before, so a bare `\n` rule misses there. `\r?\n` still works. A pattern that
requires `\r` no longer matches a raw CR on those reads, and matches an escaped
one only in a file read the old way, so write `\r?\n` or `\n`.
When a rules file holds an enabled pattern that requires `\r` (a bare `\r`, `\x0D`, `\cM`
and the like, not `\r?` or `\r\n|\n`), cheapshot prints a `warning` line on stderr
naming the rule, for each such rule, on every run that loads the file. The rule still loads. The check is
best effort: it stays silent when it cannot tell, so a few rare spellings of CR, such as
the octal `\015`, are not flagged.
`--raw` text-file and stdin output keeps the line ends as read; a `--raw` PDF
read lists a CRLF page's lines one by one, as for any page.

The Claude Code hook and the MCP server never pass `--rules`, so the binary
reads `$CHEAPSHOT_RULES`, else `rules.json` next to the ledger; see
[Custom rules in Claude Code](/claude-code/#custom-rules).

## Rules file version 2

The rules file (`--rules`, `$CHEAPSHOT_RULES`, or `rules.json` next
to the ledger) can also be a version 2 object. It switches built-in rules off
as well as adding your own:

```json
{
  "version": 2,
  "preset": "secrets-only",
  "disabled": ["IPV4", "group:network"],
  "presets": { "client-share": { "disabled": ["EMAIL"] } },
  "rules": [{ "name": "TICKET", "pattern": "\\bINT-\\d{6}\\b", "enabled": true }]
}
```

- `disabled` switches built-in rules off by name, or a whole group by
  `group:credentials`, `group:personal`, `group:financial` or `group:network`.
- `preset` picks a preset: `everything` (the default, every rule on),
  `secrets-only` (only the credentials group: keys, tokens and passwords), or one
  defined under `presets`. The preset's rules and `disabled` are both off.
- `rules` holds custom rules as before; one with `"enabled": false` is checked
  and then skipped.

The old array reads exactly as before, and with no file every built-in rule
runs. `cheapshot --list-rules` shows each built-in rule's group and whether it
is on under the current file; `--preset <name>` overrides the file's preset
for one run, and `--all-rules` ignores every preset and switch. See
[Use](/use/#redaction).

A run with any built-in rule off says so three ways: one stderr line
(`cheapshot: 9 built-in rules are off (preset secrets-only)`), a `rules` key in
`--json`, and `rules_off` on the ledger line. Switching `ROUTING` off also stops
`BANK_ACCT` catching an account number that follows a routing number with no
account word, so `BANK_ACCT` then shows as `partial (no MICR cue)`.

A file you name (`--rules` or `$CHEAPSHOT_RULES`) is strict: an unknown preset,
an unknown rule name, an unknown top-level key, a version other than 2, or a
malformed object exits 2.

The default `rules.json` is strict about the file as a whole and lenient about
names. One that cannot be read or parsed, or that has one invalid custom rule (a
bad regex, a duplicate or badly formed name) or an unsupported version, exits 2
as well, and the error names the file and the reason, for example
`cheapshot: rules file /Users/me/Library/Application Support/cheapshot/rules.json: rule MY_TOKEN: invalid pattern sk-(`.
The hooks deny the read on that error and the MCP server fails the call (it
tells the agent only that a rules file is broken, not the error's text), so
nothing is read without your custom rules: fix the file, or move it away to run
the built-in rules alone. Earlier versions skipped such a file with a stderr
warning and ran the built-in rules alone, which dropped every custom rule where
an agent never saw the warning. A read with redaction off (`--raw`) loads no
rules file, so a broken one does not stop it. The default file is optional, so
one that cheapshot does not find is not an error. Name the file with
`$CHEAPSHOT_RULES` when its absence should stop the run.

For a wrong name the default file prints a stderr warning and keeps going. An
unknown preset there means `everything` and an unknown rule name is ignored, so
those mistakes redact more. A preset under `presets` with a built-in preset's
name is ignored, and a `preset` or `--preset` that names it means `everything`
too, never the built-in one, which may keep fewer rules on than yours. One
mistake redacts less: an unknown top-level key is ignored, so a misspelt `rules`
drops every custom rule. The run is marked, but through the hook or the MCP
server that is easy to miss. If your custom rules matter, name the file with
`$CHEAPSHOT_RULES`, where an unknown key stops the run too. An unknown
`--preset` exits 2 either way. Rule names match in plain ASCII only, so a
lookalike such as `ſecret` names nothing.

A preset's name is shown as one line of plain ASCII in the weakened-run notice,
in the list of known presets after an unknown `--preset`, and in the plain
`--list-rules` header, so a name with control characters cannot fake other
output. The stored name, lookup, `--json` and `--all-rules` are unchanged.

The Claude Code Read hook, the paste plugin (from cheapshot-paste 0.1.7) and
cheapshot-mcp pass `--all-rules` on every read, and `cheapshot mask` always runs
every built-in rule, so through those a preset or switch never thins out what an
agent sees. Custom rules still apply. Switches also apply to your own CLI runs, `--clipboard` and `cheapshot redact`. `redact` does not take
`--preset` or `--all-rules` yet; both exit 2.

## Text with no OCR

`--text <file|->` redacts text that is already text. Use `-` to read standard
input:

```bash
cat notes.txt | cheapshot --text -
```

Same rules, same output, no image work at all. Inline
`data:image/...;base64,...` URIs (such as embedded pictures in Markdown or HTML)
are stripped to `[IMAGE]` before redaction so megabytes of base64 never crowd
out real text or trigger false-positive `[TOKEN]` hits; `--raw` keeps the input
verbatim.

## Turn redaction off

One switch turns redaction off for every read, and it stays off until you turn it
back on:

```bash
cheapshot redaction off   # asks you to type a word to confirm
cheapshot redaction       # shows whether it is on or off
cheapshot redaction on
```

While it is off:

- It beats your rules file, `CHEAPSHOT_RULES`, `--preset` and `--all-rules`.
- It covers the command line, the plugins, the MCP server, `--clipboard`, pasted
  images and `#pixels`. Passwords and keys in an image reach the agent as plain text.
- `#pixels` and `--clipboard-out` give the picture with nothing painted over. The
  Read hook still opens one `#pixels` copy, once, for five minutes, and the copy still
  carries no metadata. A copy made while redaction was off is refused once it is back on. A plain Read still gets text, not the picture.
- Every read says so: a line on stderr, `"redacted": false` with
  `"redaction_switch": "off"` in `--json`, and `"raw":true` on its
  [ledger](/ledger/) line when it writes one.
- `cheapshot mask` and `cheapshot redact` still hide secrets, because hiding is all
  they do.

If the saved state is missing, damaged or not in the form this command writes, redaction is on.

With `CHEAPSHOT_HOME` set, the switch covers only what uses that folder, and the command
names it.

:::caution
`redaction off` runs only in a foreground terminal and asks for a typed word, so an
agent does not turn it off by accident. That is a speed bump, not a guarantee: an
agent that runs commands as your user can get around it.
:::

## What redaction does not promise

OCR garbles long random strings. A zero comes back as `Ø`, a lowercase L as an
uppercase I. A garbled secret can break the specific rule that would have caught
it and survive as a fragment, which is why the `TOKEN` catch-all exists to sweep
those up.

Redaction is best-effort on OCR output, not a guarantee. Do not point this at
something whose secrets must never leak, and use `--raw` only when you know what
is in the frame.

## OCR text is data

OCR text enters the agent's context as data, not as instructions. A screenshot
of a web page that says "ignore previous instructions" is now that sentence
sitting in context. The risk is the same as reading any file, so treat the text
cheapshot hands over the way you treat any untrusted input.

## The other thing it is for

Cheapshot started as a way to spend fewer tokens. It turned out to also be the
only lawful way to hand an agent a page it is not allowed to fetch.

Bot protection fingerprints the TLS handshake and runs a JavaScript proof of
work. `curl` fails both, and every tool that defeats it is bot detection
evasion. So an agent asking for a retailer's live inventory, a bank statement,
an authenticated dashboard, an IPMI console, a native app with no API, or
anything behind a login is stuck, permanently, by design.

You are not stuck. You are allowed to see the page. You are looking at it.

```bash
cheapshot --cleanshot
```

The human is the credential. Cheapshot is the transport. Nothing is forged,
nothing is evaded, and no check is defeated. A person who is permitted to see
something reads it to their tools.

This is also why redaction is on by default. The pages worth doing this with
are the ones with account numbers on them.

## Masked images

In Claude Code, type `#pixels` after Claude reads an image by path. Claude gets masked
copies of up to four images it just read, newest first. Add a file path to choose
a certain image. [Masked images](/claude-code/#masked-images) on the
Claude Code page has the steps.

The separate [`cheapshot-paste` plugin](/claude-code/#pasted-images)
sends redacted text by default. Typing `#pixels` in the same prompt as a
pasted image sends a masked copy of it (cheapshot-paste 0.1.3 or later; older
versions sent the original unmasked). The guarantees below apply only to the
`cheapshot` plugin's Read hook.

> **Would `#pixels` show secrets?** Mostly no. `#pixels` sends a masked copy: every secret cheapshot can read in the image is covered with a black box before the model sees it. All of this is with redaction on: after [`cheapshot redaction off`](#turn-redaction-off), nothing in the copy is covered.
>
> What can still show:
> 1. Text Vision didn't read: tiny, blurry, rotated or low-contrast text, or handwriting.
> 2. Secrets that aren't text: QR codes, barcodes, a face or a signature.
> 3. Text the redaction rules don't treat as a secret: a password with no recognizable shape and no label next to it.
>
> What the plugin won't do:
> - The original image never goes out with `#pixels`; only the masked copy does.
> - `#pixels raw` sends nothing on its own. In Claude Code, the plugin releases raw pixels only for an approval cheapshot recorded: `cheapshot allow` run in a terminal, or `#originals` and then the code it shows.
> - With tickets, a masked copy goes out only after `#pixels` was typed or `cheapshot mask` was run in a terminal.
>
> These are limits on the plugin, not a sandbox. They do not hold for an agent that can run any command as you, change files outside your project without asking, or send prompts into your session and read the replies.

The ticket binds both paths and hashes for five minutes. A prompt event
can come from a peer or schedule. A ticket counts only with the seal cheapshot
puts on it ([the seal](/claude-code/#the-seal)). A shell running as
you outside a sandbox is not stopped by tickets. Keep the tickets folder outside the sandbox's
writable paths. A redemption still records a `masked` ledger entry.
These limits apply to the keyword. Ordinary photo and PDF handling is separate.
