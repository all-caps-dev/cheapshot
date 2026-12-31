---
title: Redaction
description: What cheapturn hides, what it can miss, what to do before you share, and how to add your own rules.
---

Redaction replaces a secret in the text with a label that names its kind. It is
on by default. `AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE` becomes
`AWS_ACCESS_KEY_ID=[AWS_KEY]`, so the line still makes sense.

:::caution
Redaction can miss a secret. [Check the text or the picture](#before-you-share)
before you share it.
:::

## What is hidden

Cheapturn looks for 38 kinds of secrets, in four groups:

| Group | What it hides |
|---|---|
| Keys, tokens and passwords | API keys and tokens from common services, private keys, logins in a URL, the value after a word such as `password`, `token` or `secret`, and long random-looking strings |
| Personal details | Email addresses, phone numbers and US social security numbers |
| Bank and card numbers | Card numbers, IBANs, US routing numbers, and bank account numbers that have an account word beside them |
| Network addresses | IPv4 and IPv6 addresses, public and private |

[Built-in rules](#built-in-rules) lists all 38. You can
[add your own](#custom-rules).

## What redaction does not promise

Redaction is best effort, not a guarantee. Do not use cheapturn on something whose
secrets must never leak.

**It covers only what cheapturn reads.** [Supported apps](/install/#supported-apps) shows where a
pasted or dragged image is covered.

**It does not look for** names, street addresses, dates of birth, usernames or
hostnames. They stay readable unless you add a [custom rule](#custom-rules).

**It can miss:**

- **Text that was read wrong.** OCR, the step that turns a picture into text, garbles
  long random strings: a zero can come back as `Ø`, a lowercase L as an uppercase I. It can
  also cut a secret into pieces. Part of a secret may then still show.
- **Passwords that look like ordinary text.** A short or simple password, or a
  passphrase made of everyday words, may still show, even beside the word `password`.
- **Secrets in a form, a table or a list**, where the name and the value stand apart.
- **Cookies and browser storage.** Some session values may still show.
- **Numbers close together**, such as a card number with other numbers around it, or an IP
  address that OCR broke up.
- **Several keys close together.** One may still show.
- **A private key cut off before its end line.** Part of it may still show. Treat a private
  key that was on screen as exposed, hidden or not.
- **A bare number with no word beside it.** Nine digits may be an SSN and ten may be
  a phone number, but most are order numbers or timestamps.
  [Numbers that need a word beside them](#numbers-that-need-a-word-beside-them) says when
  they are hidden.

A picture with no text is not safe either: a photo opened by path goes to Claude as
it is. In a masked copy, whatever was not read as text stays visible: a QR code, a face, a
signature, or tiny, blurry or handwritten text.

## Before you share

1. Run this in Terminal, with your own file. It prints the text Claude would get when
   it reads that file. A paste can differ if you use custom rules:

   ```bash
   cheapturn --all-rules shot.png
   ```

2. Read the text. Look hardest at passwords, tables, forms, cookies and keys.
3. If a secret shows, crop it out of the picture and run the command again. If you need it
   hidden every time, add a [custom rule](#custom-rules).
4. If no text comes out, look at the picture itself. No text does not mean it is safe.
5. If you want to share the picture and not the text, make a masked copy: a copy with a solid
   black bar over each secret the rules found. The command prints where the copy is. Open it and look at it before you share it.

   ```bash
   cheapturn mask shot.png
   ```

`--raw` turns redaction off for one run. Use it only when you know what is in the picture.

## Built-in rules

Each rule prints its own label, such as `[EMAIL]`. To see the list in Terminal, with each
rule on or off, run `cheapturn --list-rules`.

### Keys, tokens and passwords

These 29 rules are the `credentials` group:

| Label | What it hides | Example |
|---|---|---|
| `AWS_KEY` | AWS access key IDs: AKIA, ASIA, AGPA, AIDA, AROA, AIPA, ANPA or ANVA plus 16 characters, or `A3T` plus 17 | `AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE` |
| `GITHUB_PAT` | GitHub tokens: `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_` | `token ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789` |
| `GITLAB_PAT` | GitLab tokens: `glpat-` plus 20 or more characters | `glpat-...` |
| `ANTHROPIC_KEY` | Anthropic keys (API, admin, OAuth): `sk-ant-` | `sk-ant-api03-...` |
| `OPENAI_KEY` | OpenAI keys: `sk-`, `sk-proj-`, `sk-svcacct-`, `sk-admin-`, `sk-live-`. A CSS class made of short lowercase words, such as `sk-cube-grid-container-wrapper`, stays unless a key word comes right before it | `sk-proj-...` |
| `STRIPE_KEY` | Stripe `sk_` and `rk_` keys (live, test, prod) and `whsec_` signing secrets | `sk_live_...` |
| `SLACK_WEBHOOK` | `hooks.slack.com` webhook URLs, also with JSON-escaped slashes (`https:\/\/hooks...`) | `https://hooks.slack.com/services/T.../B.../...` |
| `DISCORD_WEBHOOK` | Discord webhook URLs, with or without an API version (`/api/v10/webhooks/`), also with JSON-escaped slashes | `https://discord.com/api/webhooks/<id>/<token>` |
| `SLACK_TOKEN` | Slack tokens: `xoxb`, `xoxp`, `xoxa`, `xoxo`, `xoxs`, `xoxr`, `xoxe`, `xapp` | `xoxb-1234567890-...` |
| `NPM_TOKEN` | npm tokens: `npm_` plus 36 characters | `npm_...` |
| `PYPI_TOKEN` | PyPI upload tokens | `pypi-AgEIcHlwaS5vcmc...` |
| `HF_TOKEN` | Hugging Face tokens | `hf_...` |
| `TAILSCALE_KEY` | Tailscale `tskey-auth-`, `tskey-api-` and `tskey-client-` keys, and `tskey-` plus 16 or more letters and digits (older keys and OAuth access tokens) | `tskey-auth-k123CNTRL-...` |
| `ONEPASSWORD_TOKEN` | 1Password service account tokens | `ops_eyJ...` |
| `ONEPASSWORD_SECRET_KEY` | The `A3-` Secret Key from a 1Password Emergency Kit | `A3-ASWWYB-798JRY-...` |
| `OP_REF` | `op://` secret references, which name the vault and the item | `op://Private/Postgres/password` |
| `GOOGLE_API_KEY` | Google API keys: `AIza` plus 35 characters | `AIzaSy...` |
| `GOOGLE_OAUTH_SECRET` | Google OAuth client secrets | `GOCSPX-...` |
| `TWILIO_KEY` | Twilio API key SIDs: `SK` plus 32 hex digits | `SK2a7f...` |
| `AZURE_CLIENT_SECRET` | Microsoft Entra client secrets, with `Q~` in the fifth and sixth places | `abc8Q~...` |
| `VAULT_TOKEN` | HashiCorp Vault tokens: `hvs.`, `hvb.`, `hvr.` | `hvs.CAES...` |
| `JWT` | JSON Web Tokens: three parts, the first starting `eyJ` | `eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxw...` |
| `PRIVATE_KEY` | The header of a PEM or PGP private key and the lines of the key below it, also when each line is quoted (`> `, `# `, `\| `) | `-----BEGIN RSA PRIVATE KEY-----` |
| `URL_CREDS` | The `user:password` part of a URL. The scheme and host stay. A password that is itself only a reference, as in `{user}:{password}@{host}`, stays | `postgres://[URL_CREDS]@db:5432/app` |
| `BEARER` | `Bearer` and the 16 or more token characters after it | `Authorization: Bearer abcdef0123456789abcdef` |
| `BASIC_AUTH` | `Basic` and base64 that decodes to `user:password` | `Authorization: Basic YWxhZGRpbjpvcGVuc2VzYW1l` |
| `SECRET` | The value after a password or key word, in `Authorization` and `Cookie` headers, and in sign-in codes in a URL. See [Values after a key word](#values-after-a-key-word) | `DB_PASSWORD=[SECRET]` |
| `PRODUCT_KEY` | Windows and Office keys: five groups of five | `VK7JG-NPHTM-C97JM-9MPGT-3V66T` |
| `TOKEN` | The catch-all for keys no other rule knows: random-looking strings of 20 characters or more that mix upper and lower case. It also picks up some keys that OCR garbled. Web addresses and file paths stay | `dGhpcyBpcyBhIHNlY3JldCB0b2tlbiBub2JvZHkgc2hvdWxkIHNlZQ==` |

### Personal details

These 3 rules are the `personal` group:

| Label | What it hides | Example |
|---|---|---|
| `EMAIL` | Email addresses. A file name such as `shot@2x.png` is not one | `user ryan@example.com` |
| `SSN` | US social security numbers with hyphens or dots between the groups. With spaces, a dash or nothing between them, only after a word such as `SSN`. Numbers that can't be an SSN stay | `SSN 123-45-6789` |
| `PHONE` | US phone formats, and many international numbers that start with `+`. Some formats stay visible. A bare ten digits only after a word such as `phone` | `(415) 555-0132`, `+44 7911 123456` |

### Bank and card numbers

These 4 rules are the `financial` group:

| Label | What it hides | Example |
|---|---|---|
| `IBAN` | International bank account numbers, spaced or not, that pass the IBAN checksum | `DE89 3704 0044 0532 0130 00` |
| `ROUTING` | 9-digit US routing numbers that pass the ABA checksum | `routing 021000021` |
| `CARD` | Card numbers of 13 to 19 digits that pass the card checksum, also with dots or wide gaps between the groups, or with an expiry date or security code beside them | `card 4111 1111 1111 1111` |
| `BANK_ACCT` | 8 to 17 digits after an account word or a hidden routing number | `acct 12345678` |

Some long numbers are not read as cards, because no card looks like that: numbers without spaces that start
with 0, or with 1 unless they have 15 digits. Product numbers in a shop's web address
(`/item/4000123456789017`) stay too, unless the address or the text before it mentions a card or a payment.

### Network addresses

These 2 rules are the `network` group:

| Label | What it hides | Example |
|---|---|---|
| `IPV4` | Complete IPv4 addresses, public or private. Many that OCR read with spaces in place of dots are hidden too | `10.0.42.7` |
| `IPV6` | Full and shortened IPv6 addresses, IPv4 addresses written as IPv6 (`::ffff:10.0.0.1`), and EUI-64 device IDs, which can carry a MAC address. `::1` stays | `fe80::1c2b:3d4e:5f60:7182` |

### Numbers that need a word beside them

A bare run of digits is an order number or a timestamp far more often than a secret. So these
three are hidden only when a word close before them, on the same line, says what they are:

| Number | Words that count |
|---|---|
| Bank account, 8 to 17 digits | `acct`, `account`, `a/c` or `micr` within 20 characters, or a routing number hidden on the same line, as on a check |
| SSN, 9 digits | `SSN`, `SS#` or `social security` |
| US phone number, 10 digits, or 11 starting with 1 | `phone`, `tel`, `mobile`, `cell`, `fax`, `sms`, `whatsapp`, or `call` with `at` or `on` (`call me at 4155552671`) |

For an SSN or a phone number, the word can be part of a field name, such as `ssn_number:` or
`customerPhone`. `ref 123456789` and `id 4155552671` stay. If your text names these numbers another
way, add a [custom rule](#custom-rules).

### Values after a key word

The `SECRET` rule hides the value and keeps the name, so you can still see what was there.

It hides the value after:

- `password`, `passwd`, `pwd`, `passphrase`, `passcode`, `secret`, `token`, `credential`,
  `api_key`, `access_key`, `client_key`, `session_id` and similar words, followed by `=`, `:`, `=>`
  or `:=`. The word can be part of a longer name, such as `DB_PASSWORD`;
- a key name written with a space, such as `API key:`, when the value looks like a key. A
  simple value can stay visible;
- a name that is or ends in `session` or `sid`, such as `PHPSESSID=` or `connect.sid:`;
- `Authorization:`, including AWS Signature Version 4 and Digest;
- `code=` in a sign-in URL, and `auth_code`, `authorization_code` and `oauth_code` anywhere.

It leaves these alone:

- references and code, such as `${VAR}`, `{{ secrets.X }}`, `<placeholder>`,
  `process.env.X` and `getToken()`;
- masks such as `********`;
- settings that only sound like a secret, such as `max_tokens`, `token_count` and `pass_rate`;
- a number after any word but a password word: `password=483920` is hidden and
  `token_limit: 100000` stays;
- a value with spaces that reads as a sentence, a label or code: `password: is required`,
  `Password: Change Password`;
- Wi-Fi names (`ssid`, `bssid`), and HTTP status and promo codes in a URL (`?code=404`).

A bare git commit ID or sha256 sum stays. After a key word such as `client_secret =`, a value like that is hidden.

### What can be hidden by mistake

Cheapturn would rather hide too much than too little. You may see a label over:

- a version number with four parts (`version 1.2.3.4`), or a row of plain numbers, which can look like an
  IP address;
- a figure written like an SSN with dots (`123.45.6789`);
- a harmless value after `session`, or after a name that ends in `sid`, such as `callSid`;
- three or more ordinary words after `password:`, for example in a language cheapturn's word list does not cover;
- customer or account IDs of 8 to 17 digits under a heading with the word `account`;
- a row of four years followed by a month and year, which can pass as a card number.

## Custom rules

Add a rule for anything of yours that must be hidden, such as a project name, a hostname or a ticket
number.

1. Write a JSON file with one entry per rule:

   ```json
   [{"name": "TICKET", "pattern": "\\bINT-\\d{6}\\b", "caseInsensitive": true}]
   ```

2. Save it as `~/Library/Application Support/cheapshot/rules.json`, or as
   `rules.json` in `$CHEAPSHOT_HOME` if you set that. The Claude Code Read hook, the MCP server and
   your own runs all look there.
3. Run `cheapturn --list-rules`. Your rule's name is on the last line. If the file is broken, you see the
   reason.
4. Run `cheapturn shot.png` on a picture that holds the text, and check that it is hidden.

Rules can also come from another file:

- `--rules <file>` names a file for one run.
- `$CHEAPSHOT_RULES` names a file for every run. The Claude Code Read hook and the MCP server follow it
  too. See [Custom rules in Claude Code](/claude-code/#custom-rules).
- For pasted images, the `cheapshot-paste` plugin uses `~/.config/cheapshot/redaction-rules.json`
  in place of the files above, if that file exists.

When you write a rule:

- **Match the whole secret.** Your rules run before the built-in ones. If yours matches only part of a
  secret, the rest can stay visible, because the built-in rule no longer sees all of it.
- **Match whole words** by putting `\\b` at both ends, as in the example. Without it, a rule for
  `cat` also hides the start of `category`.
- **Name it** with letters, digits, `_` or `-`. `my-rule` prints as `[MY_RULE]`.
- **Upper and lower case** count as the same unless you set `"caseInsensitive": false`.

[Custom rules in detail](#custom-rules-in-detail) covers rules that span lines and names that clash.

## Rules file version 2

The rules file can also switch built-in rules off. Write it as an object with `"version": 2`:

```json
{
  "version": 2,
  "preset": "secrets-only",
  "disabled": ["IPV4", "group:network"],
  "presets": { "client-share": { "disabled": ["EMAIL"] } },
  "rules": [{ "name": "TICKET", "pattern": "\\bINT-\\d{6}\\b", "enabled": true }]
}
```

- `disabled` switches built-in rules off by name, or a whole group: `group:credentials`,
  `group:personal`, `group:financial` or `group:network`.
- `preset` picks a set of rules: `everything` (the default, every rule on), `secrets-only` (only keys, tokens
  and passwords), or one you define under `presets`. Rules the preset switches off and rules in
  `disabled` are all off.
- `rules` holds your custom rules. One with `"enabled": false` is checked for mistakes and then skipped.

The plain list from [Custom rules](#custom-rules) still works. With no file, every built-in
rule runs.

### Where the switches count

Reads through the plugins and the MCP server use every built-in rule, whatever your file switches off:

| Read | Built-in rules that run |
|---|---|
| Claude Code Read hook, Codex hook, `cheapshot-paste` (0.1.7 or later), cheapturn-mcp, `cheapturn mask` | Always all of them |
| `cheapturn` run in a terminal, `--clipboard`, `cheapturn redact` | The ones your file leaves on |

Custom rules apply to both.

For one run, `--preset <name>` picks another preset and `--all-rules` ignores every preset and switch.
`cheapturn redact` takes neither yet and exits 2. See [Use](/use/#redaction).

A run with a built-in rule off says so in three places: a line on stderr
(`cheapturn: 9 built-in rules are off (preset secrets-only)`), a `rules` key in `--json`, and `rules_off`
in the [ledger](/ledger/).

Switching `ROUTING` off weakens `BANK_ACCT` too: it no longer hides an account number that follows a
routing number with no account word. `--list-rules` then shows `BANK_ACCT` as `partial (no MICR cue)`.

### When the rules file has a mistake

These mistakes stop a run that uses a file you name with `--rules` or `$CHEAPSHOT_RULES`. The default `rules.json` is more
forgiving about names:

| Mistake | A file you named | The default `rules.json` |
|---|---|---|
| It can't be read or parsed, a custom rule is not valid, or an object has a `version` other than 2 | Stops, exit 2 | Stops, exit 2 |
| The file is missing | Stops, exit 2 | No error, and no custom rules |
| Unknown preset | Stops, exit 2 | Warns and uses `everything` |
| Unknown rule name in `disabled` | Stops, exit 2 | Warns and ignores that name |
| A preset of yours has a built-in preset's name | Stops, exit 2 | Warns, ignores yours, and uses `everything` if you pick it |
| Unknown key at the top level, such as a misspelled `rules` | Stops, exit 2 | Warns and ignores the key, **so the custom rules under it do not run** |

An unknown name after `--preset` always exits 2. A misspelled optional key inside a rule or a preset, such as
`enabled`, is ignored with no warning in both files.

When a rules file stops the run, nothing is read without your rules: the hooks deny the read and the MCP
server fails the call. The MCP server tells the agent only that a rules file is broken. Run
`cheapturn --list-rules` to see why, for example
`cheapturn: rules file /Users/me/Library/Application Support/cheapshot/rules.json: rule MY_TOKEN: invalid pattern sk-(`.
Fix the file, or move it away to run the built-in rules alone. `--raw` loads no rules file, so a
broken one does not stop it.

If your custom rules matter, name the file with `$CHEAPSHOT_RULES`. Then a missing file or a misspelled
key stops the read. With the default file, a misspelled key gives only a warning, which is easy to miss
through the hook or the MCP server. A missing file gives no warning at all.

## Turn redaction off

One switch turns redaction off for every read. It stays off until you turn it back on:

```bash
cheapturn redaction off   # asks you to type a word to confirm
cheapturn redaction       # shows whether it is on or off
cheapturn redaction on
```

While it is off:

- **Passwords and keys in an image reach the agent as plain text.** This covers the command line, the
  plugins, the MCP server, `--clipboard`, pasted images and `#pixels`.
- It wins over your rules file, `CHEAPSHOT_RULES`, `--preset` and `--all-rules`.
- `#pixels` and `--clipboard-out` give the picture with nothing covered. The Read hook still
  opens a `#pixels` copy only once, within five minutes, and the copy still carries no metadata. A
  copy made while redaction was off is refused once it is back on. A plain Read still gets text, not the picture.
- Every read says so: a line on stderr, `"redacted": false` with `"redaction_switch": "off"` in
  `--json`, and `"raw":true` on its [ledger](/ledger/) line when it writes one.
- `cheapturn mask` and `cheapturn redact` still hide secrets, because hiding is all they do.

If the saved setting is missing, damaged or not in the form this command writes, redaction is on.

With `CHEAPSHOT_HOME` set, the switch covers only what uses that folder, and the command names it.

:::caution
`redaction off` runs only in a foreground terminal and asks for a typed word, so an agent does not
turn it off by accident. That is a speed bump, not a guarantee: an agent that runs commands as your
user can get around it.
:::

## Masked images

After Claude reads an image by path, type `#pixels` to let it see the picture. Claude gets
masked copies of up to four recent images it read, newest first. Add a file path to choose one image. The
steps are on the [Claude Code page](/claude-code/#masked-images).

For an image you paste, the separate [`cheapshot-paste` plugin](/claude-code/#pasted-images) sends redacted
text. Type `#pixels` in the same prompt to send a masked copy (cheapshot-paste 0.1.3 or later; older
versions sent the original with nothing covered).

What follows applies only to the `cheapshot` plugin's Read hook:

> **Would `#pixels` show secrets?** Mostly no. `#pixels` sends a masked copy: every secret its rules catch in the image is covered with a black box before the model sees it. All of this is with redaction on: after [`cheapturn redaction off`](#turn-redaction-off), nothing in the copy is covered.
>
> What can still show:
> 1. Text Vision didn't read: tiny, blurry, rotated or low-contrast text, or handwriting.
> 2. Secrets that aren't text: QR codes, barcodes, a face or a signature.
> 3. Text the redaction rules don't treat as a secret: a password with no recognizable shape and no label next to it.
>
> What the plugin won't do:
> - The original image never goes out with `#pixels`; only the masked copy does.
> - `#pixels raw` does not send the original on its own. Claude gets a masked copy, and you get the command to approve the original. In Claude Code, the plugin releases raw pixels only for an approval cheapturn recorded: `cheapturn allow` run in a terminal, or `#originals` and then the code it shows. Claude can also get the original without one, for example: a photo cheapturn finds no text in, a PDF you answer Yes for when Claude Code asks, a PDF while jq is missing, and any file while `CHEAPSHOT_PASSTHROUGH=1` is set.
> - With tickets, a masked copy goes out only after `#pixels` was typed or `cheapturn mask` was run in a terminal.
>
> These are limits on the plugin, not a sandbox. They do not hold for an agent that can run any command as you, change files outside your project without asking, or send prompts into your session and read the replies.

Typing `#pixels` makes a ticket: permission to open that one copy, for five minutes. It is tied to the paths and the
contents of the image and its copy.

- A prompt can also come from another agent or a schedule, not only from you.
- A ticket counts only with [the seal](/claude-code/#the-seal) cheapturn puts on it.
- Tickets do not stop a shell that runs as you outside a sandbox. Keep the tickets folder outside the
  folders your sandbox may write to.
- Each copy that is opened is a `masked` entry in the ledger.

These limits are for `#pixels`. Ordinary photos and PDFs are handled separately, as the list above says.

## Text with no OCR

`--text <file>` redacts text that is already text. Use `-` to read it from another command:

```bash
cat notes.txt | cheapturn --text -
```

The rules are the same. A picture stored inside the text (`data:image/...;base64,...`, as in some Markdown
and HTML files) becomes `[IMAGE]`. `--raw` keeps the text as it was.

## OCR text is data

Text from a picture reaches the agent as something to read, not as instructions. A screenshot of a web page
that says "ignore previous instructions" still puts that sentence in front of the agent. The risk is the
same as with any file, so treat the text as untrusted.

## Details

You don't need this part to use cheapturn. It explains how the rules read a page, for when a result surprises you.

The rules run in order, the most specific first, so a known key gets its own label and not a general
one. Several rules check a match before they hide it, with a checksum, a decode or a digit count, and drop it
when the check fails.

### No rule spans a line

Every built-in rule matches inside a single line, so the built-in rules never change the number of lines. The lines of
a private key are read together with the header above them, but each one is replaced on its own line. In a key that
has its end line, a line of plain words stays.

OCR often reads one row of a picture as two pieces, such as `password:` and its value. So cheapturn also reads
the pieces of a row together:

- Only the rules that need a key word read a joined row: `SECRET`, `BEARER`, `BASIC_AUTH`,
  `OPENAI_KEY`, and `BANK_ACCT` when the row holds a word such as `account`. The rules that go by shape (phone,
  card, routing, email, IP) and your custom rules match one piece at a time.
- When a secret covers two pieces, its label prints in both and counts once.
- `cheapturn mask` reads rows the same way. It covers every piece from the name to the value, and
  the whole of every line the text output changed.
- A PDF page break ends a row.

### Forms, settings pages and lists

A name and its value often stand apart, with no colon between them. Cheapturn looks for the value:

- under a caption beside its label, as on many forms;
- right under a name such as `Wi-Fi password` or `Client secret`, or to its right on the same row;
- in the column under such a name, down to the first wide gap, when two values stand right under each other.

With no colon, a value is hidden only when it looks like a password, a key or a long number. A simple
password can stay visible. So do words such as `On` or `Never`, dates, people's names and help text.

`Routing number` counts as such a name: 8 or 9 digits under or beside it are hidden without the checksum. A
heading with the word `account` hides the account numbers under it in most lists. Other numbers near it can go
too, such as those of a second list right below.

Not every layout is read, so a form, a table or a list can still show a value.

### Custom rules in detail

**Rules that span lines.** A custom rule can match across lines, and across the ```` ``` ```` lines cheapturn puts around
code. When the match crosses such a line, each line it covers becomes `[NAME]`. Any other match becomes one
`[NAME]`, so the text can have fewer lines. `cheapturn mask` covers the match too. Two things to know:

- Around such a match, the pieces of a row are not read together, so more may show there. Check that text before you share it.
- In `--json`, when a match changes the number of lines, the entries of `lines` show `[REDACTED]` as their text, and keep
  their number, box and confidence. That covers the whole image, or the PDF pages the match touches, and sometimes the
  whole PDF. `text` and the counts are not affected.

**Line ends.** Write `\n` for a line break, as in `creds-begin\n[0-9a-f]{20}`, or `\r?\n`. Text files, standard input
and PDF text are changed to `\n` line ends before your rules run, and the redacted output uses `\n` too. So a
pattern that needs `\r` no longer matches there. Cheapturn warns about such a rule on stderr when it can tell; a rare
spelling can go unnoticed. In an HTML, XML or RTF file where the line end is written as an escape (`&#13;`), a
bare `\n` can miss it, so check that file's result. `--raw` keeps a text file's line ends as they were.

**Names that clash.** Two names that differ only in case (`host` and `HOST`) are refused. When two names would print the same
(`my-rule` and `MY_RULE`), or a name would match a built-in label (`aws-key` as `AWS_KEY`), both rules run. Cheapturn warns, and
one gets a number: `[MY_RULE_2]` or `[AWS_KEY_2]`. A custom rule with a built-in's own name (`EMAIL` or `email`) shares its label and its
count, and still runs when that built-in is switched off.

### HTML, XML and RTF files

Cheapturn reads these files in several ways and picks one result. Some wider readings are used only when they show nothing the
narrower result hides: passwords with spaces, a bare SSN or phone number after its word, and the wider card, private key, URL and
`Authorization` forms. So such a file may still show a value that would be hidden in plain text.
