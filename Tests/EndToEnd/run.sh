#!/bin/bash
# Dictates a recording into TextEdit through the real app and checks what was typed.
# For disposable CI Macs only: it edits the system privacy database to grant Accessibility.
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ "${CI:-}" == true ]] || { echo "This changes system privacy settings. CI only."; exit 1; }

app="$PWD/dist/MurMur Flow.app"
out="$PWD/dist/shots"
models="$HOME/Library/Application Support/MurMur Flow/Models"
mkdir -p "$out"
swiftc -o dist/hold-key Tests/EndToEnd/hold-key.swift

grant() { # service, client, client type (0 bundle id, 1 path)
    sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
        "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags) VALUES ('$1', '$2', $3, 2, 4, 1, 'UNUSED', 0);"
}
grant kTCCServiceAccessibility com.murmurflow.app 0
grant kTCCServiceAccessibility "$PWD/dist/hold-key" 1
grant kTCCServicePostEvent "$PWD/dist/hold-key" 1

# 1. First launch: nobody touches anything, and the recommended model should install itself.
MURMUR_TEST_AUDIO="$PWD/Resources/sample.wav" "$app/Contents/MacOS/MurMurFlow" >dist/app.log 2>&1 &
pid=$!
sleep 6
screencapture -x "$out/1-first-launch.png"
echo "waiting for the automatic install"
for _ in $(seq 240); do
    defaults read com.murmurflow.app preferences >/dev/null 2>&1 && ls "$models" | grep -qv partial && \
        defaults export com.murmurflow.app - | plutil -extract preferences raw -o - - | base64 -D | grep -q '"model"' && break
    kill -0 $pid || { cat dist/app.log; exit 1; }
    sleep 2
done
echo "installed: $(ls "$models")"
defaults export com.murmurflow.app - | plutil -extract preferences raw -o - - | base64 -D; echo
sleep 1
screencapture -x "$out/2-installed.png"

# 2. Dictate into another app.
printf 'He said:' > dist/note.txt
open -a TextEdit dist/note.txt
sleep 4
osascript -e 'tell application "TextEdit" to activate' -e 'delay 1' \
    -e 'tell application "System Events" to key code 125 using command down'
printf 'keep me' | pbcopy
(for i in 1 2 3; do sleep 2.6; screencapture -x "$out/3-dictating-$i.png"; done) &
dist/hold-key 11
sleep 0.15
screencapture -x "$out/4-thinking.png"
for _ in $(seq 60); do
    text="$(osascript -e 'tell application "TextEdit" to get text of document 1')"
    [[ "$text" == *country* ]] && break
    sleep 1
done
sleep 1
screencapture -x "$out/5-typed.png"
echo "TextEdit now reads: $text"
[[ "$text" == "He said: "*"sk not what your country can do for you"* ]] || { cat dist/app.log; exit 1; }
[[ "$(pbpaste)" == "keep me" ]] || { echo "clipboard was not restored: $(pbpaste)"; exit 1; }

kill $pid
echo "passed"
