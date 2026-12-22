# MurMur Flow

Dictation for the Mac that never leaves the Mac. Hold a key, talk, let go, and your words are typed
wherever your cursor is.

- **Offline.** Speech is turned into text on your own machine. The network is used once, to download the model.
- **Sets itself up.** It reads your Mac's chip, memory and free disk, looks at the languages you use, picks the
  model that suits them, installs it and times it on your Mac.
- **Small.** A menu bar item, and a line near the bottom of the screen while you talk.

## Install

You need macOS 14 or later, and Xcode 26 or its Command Line Tools to build it.

```bash
git clone https://github.com/Sanchitgogna/MurMur-Flow.git
cd MurMur-Flow
scripts/install.sh
```

A ready-made copy is attached to every successful run under
[Actions](https://github.com/Sanchitgogna/MurMur-Flow/actions) as `MurMur-Flow`. It isn't notarized by Apple, so
macOS blocks it the first time. After trying to open it, go to System Settings, Privacy & Security, and choose
Open Anyway.

## Use

| To | Do this |
|---|---|
| Dictate | Hold right ⌥, talk, let go |
| Dictate hands-free | Tap right ⌥ twice, talk, tap once to finish |
| Cancel | Press Escape |
| Start a new line | Say "new line" or "new paragraph" as its own phrase |

The key can also be right ⌘ or fn, under Settings. The Dictionary page fixes names it keeps getting wrong.

## Which model it picks

| Your Mac | You speak | Model | Download |
|---|---|---|---|
| Apple silicon | Any of 25 European languages | Parakeet Ultra | 632 MB |
| Apple silicon | Anything else, such as Hindi or Japanese | Whisper Turbo | 574 MB |
| Pro, Max or Ultra chip, 16 GB or more | Anything else | Whisper Large | 1.1 GB |
| Intel, four cores or more | Any | Whisper Small | 190 MB |
| Older Intel | Any | Whisper Base | 60 MB |

If the disk is nearly full it steps down to a smaller one and says so. After installing, it transcribes a short
recording to measure the real speed on your Mac, and suggests a lighter model if that turns out slow. You can
switch at any time under Models. The rules are in
[`Recommender.swift`](Sources/MurMurCore/Recommender.swift).

On a phone hotspot or in Low Data Mode it asks before downloading.

## The line

The floating line is a drawing of what the microphone hears, laid out like text being typed.

- The caret is at the right, in your Mac's accent colour, and your voice trails off to its left.
- **Vowels rise and breathy consonants drop.** Two filters measure 120–1000 Hz and 3–7 kHz separately, so "s", "t"
  and "f" hang below the baseline the way descenders do. Each word gets its own outline.
- **Pauses are word spaces.** Silence is a faint dot.
- **It adapts.** Levels are scaled between the room's noise and your own loudness, so a quiet voice fills the line
  and a fan doesn't move it.
- **The caret behaves like a caret.** It is dim until the microphone is really on, still while you speak, and blinks
  when it hears nothing.
- While transcribing, the caret reads the line back from left to right.
- With Reduce Motion on, nothing travels. A single stroke beside the caret shows your level.

The analysis is in [`VoiceMeter.swift`](Sources/MurMurCore/VoiceMeter.swift) and the drawing in
[`VoiceLine.swift`](Sources/MurMurFlow/VoiceLine.swift).

## Privacy

- Audio is held in memory while you talk and dropped once it has been transcribed. It is never written to disk.
- Your last 200 dictations are kept in `~/Library/Application Support/MurMur Flow`. Turn that off under Settings.
- The only network requests are model downloads from huggingface.co. Each file is pinned to an exact revision and
  checked against its SHA-256.
- Text is inserted by pasting. Your clipboard is put back straight afterwards.

## Code

| Folder | What it holds |
|---|---|
| `Sources/MurMurCore` | Recommendation, voice line analysis, transcript tidying and key gestures. Plain Swift; also builds on Linux |
| `Sources/MurMurKit` | Reading the hardware, installing and running models, microphone, keyboard, typing |
| `Sources/MurMurFlow` | The app: menu bar item, floating line, setup and windows |

```bash
swift test
```

On a Mac, the tests download two models. On CI, `Tests/EndToEnd/run.sh` also starts the app on a clean machine, waits
for it to install a model by itself, dictates a recording into TextEdit and checks the result.

## Credits

- [Parakeet](https://huggingface.co/FluidInference/parakeet-ultra-coreml) by NVIDIA, tuned by Moondream and converted
  by Fluid Inference, CC BY 4.0. Run with [FluidAudio](https://github.com/FluidInference/FluidAudio).
- [Whisper](https://github.com/openai/whisper) by OpenAI, MIT. Run with
  [whisper.cpp](https://github.com/ggml-org/whisper.cpp).
- `Resources/sample.wav` is from President Kennedy's 1961 inaugural address, public domain.
