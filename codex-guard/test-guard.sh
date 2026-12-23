#!/bin/sh
# macOS integration tests. Needs codex, cheapshot 0.7.1+, jq and ImageMagick.
# No model request or real screenshot. Keep the catalog and ledger private to this run.
set -eu
cd "$(dirname "$0")"
d=$(mktemp -d)
trap 'rm -rf "${d:?}"' EXIT
export CHEAPSHOT_HOME="$d/home"
cp guard.py "${d:?}/"
/usr/bin/python3 -I "$d/guard.py" catalog > "$d/models.json"
binary=$(command -v cheapshot)
submit() {
    jq -cn --arg model "$1" --arg prompt "$2" --arg cwd "$d" \
        '{hook_event_name:"UserPromptSubmit", model:$model, prompt:$prompt, cwd:$cwd,
          session_id:"test", turn_id:"1", permission_mode:"default", transcript_path:null}' |
        /usr/bin/python3 -I "$d/guard.py" submit "$binary"
}

# Happy: actual bundled models and a Finder-style drop of a synthetic image.
jq -e '(.models | length > 0) and all(.models[]; .input_modalities == ["text"])' "$d/models.json" >/dev/null
model=$(jq -r '.models[0].slug' "$d/models.json")
fake=AKIA
fake="${fake}ABCDEFGHIJKLMNOP"
magick -background white -fill black -font /System/Library/Fonts/Monaco.ttf -pointsize 56 \
    label:"key $fake" -bordercolor white -border 60 "$d/test image.png"
submit "$model" "Read $d/test\ image.png" | jq -e --arg fake "$fake" '
    (has("decision") | not) and (tostring | contains($fake) | not) and
    (.hookSpecificOutput | .hookEventName == "UserPromptSubmit" and
        (.additionalContext | contains("[AWS_KEY]")))' >/dev/null
echo "ok: $(jq '.models | length' "$d/models.json") text-only models and redacted image context"

# Happy: a person switched redaction off, so the text goes on as read and both sides are told. Any
# other unredacted answer still blocks. A stand-in binary, so no real switch is touched.
for sw in ',"redaction_switch":"off"' ''; do
    printf '#!/bin/sh\necho '\''{"redacted":false%s,"results":[{"text":"key %s","ocr_status":"ok","retried":false}]}'\''\n' "$sw" "$fake" > "$d/fake-cheapshot"
    chmod +x "$d/fake-cheapshot"
    binary="$d/fake-cheapshot"
    if [ -n "$sw" ]; then
        submit "$model" "Read $d/test\ image.png" | jq -e --arg fake "$fake" '
            (.systemMessage | contains("redaction is OFF")) and
            (.hookSpecificOutput.additionalContext | contains($fake) and contains("NOT redacted"))' >/dev/null
    else
        submit "$model" "Read $d/test\ image.png" | jq -e '.decision == "block"' >/dev/null
    fi
done
binary=$(command -v cheapshot)
echo "ok: redaction switched off is passed on and named; other unredacted output blocked"

# Failure: #pixels asks for pixels Codex never gets, so an image prompt with it is refused.
submit "$model" "Look at $d/test\ image.png #pixels" | jq -e '
    .decision == "block" and (.reason | contains("#pixels is not supported"))' >/dev/null
echo "ok: #pixels with an image blocked"

# Happy: the marker with no image is ordinary text.
submit "$model" "what does #pixels do" | jq -e '. == {}' >/dev/null
echo "ok: #pixels without an image passes"

# Failure: a model outside the generated catalog must stop the turn.
submit not-a-real-model hello | jq -e '
    .decision == "block" and (.reason | contains("model absent"))' >/dev/null
echo "ok: unknown model blocked"
