# KeyboardLogic

An iPhone keyboard for people who write in English and Salvadoran Spanish, often in the same sentence. The keyboard is
UIKit, the app around it is SwiftUI, and the logic is a Swift package with its own tests.

<p align="center">
  <img src="media/swipe-trails.webp" width="640" alt="Words swiped on the keyboard. The trail behind the finger is lightning, then a galaxy, Matrix rain, fireworks, an aura and neon.">
</p>

This is the source code of version 57, with example IDs for you to replace with your own.

## See it move

Above: six of the sixteen swipe trails. The clips on this page were recorded in the iOS simulator, with sample words and a
pretend voice, and show version 44: the bottom row and a few looks have changed since. The same clips as full-quality videos are in [`media/`](media), to download.

### Dictation

While the keyboard listens, the keys dim and one of ten animations plays: here Nebula, Charge, Beam, Shield, Vortex and
City.

<p align="center">
  <img src="media/dictation.webp" width="640" alt="The keyboard while it listens. The bar above the dimmed keys shows a nebula, then a red charge, green light beams, a shield of hexagons, a blue vortex and city lights.">
</p>

### Taking words back

Slide left from the delete key: each step takes back one more word, and sliding right puts words back. Let go and they're
gone, in one of fourteen looks: here Progress, Stack, CRT and Terminal.

<p align="center">
  <img src="media/delete.webp" width="640" alt="A finger slides left from the delete key and words leave the text. In each look the deleted words are destroyed differently when the finger lifts.">
</p>

### Split keys

On the iPhone Duo's inner screen the keys can split into two halves, small or big. The third button in the bar splits and
joins them.

<p align="center">
  <img src="media/split-keys.webp" width="800" alt="The keyboard split into a left and a right half, with rainbow light around each key.">
</p>

### The app

The small keyboard at the top of the Keyboard page plays each look as you pick it.

<p align="center">
  <img src="media/app.webp" width="380" alt="The app's Keyboard page. The small keyboard plays a swipe trail, a dictation animation and the key lights as each one is picked.">
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="media/app-dark.webp">
    <img src="media/app-light.webp" width="800" alt="Three pages of the app: Dictation with its engines and languages, Words with a personal dictionary, and Keyboard with the looks.">
  </picture>
</p>

### Settings behind the keys

The settings you change most open right where the keys are, without leaving the app you're typing in.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="media/panel-dark.webp">
    <img src="media/panel-light.webp" width="800" alt="Three pages of the settings panel inside the keyboard: Dictation, Feel and Words.">
  </picture>
</p>

## What it does

- **Typing** in both languages at once: next-word suggestions, five key sizes, split keys for the iPhone Duo's inner
  screen, a tap test that moves each tap toward where you aim, symbols by holding a key (you set how long), an emoji panel
  behind the return key, a key that puts the keyboard away, and hot keys that type a text or open an app.
- **Autocorrect of its own**, without Apple's spell checker: Light, Default or Aggressive. It leaves voseo and slang alone,
  finds missed spaces, and puts accents back where the sentence asks for them ("me gusta la musica").
- **Swipe typing**, read by a small neural network on the phone, with a classic reader (after SHARK2) behind it.
  Swipe typing is powered by "FUTO Swipe" technology.
- **Swiping with both thumbs**: each thumb slides over its own letters, or taps one, and the word goes in when both are up.
  Each stroke is read by itself, then the word list is searched for the word whose letters fit them all.
- **Key sounds**: thirteen, off until you pick one.
- **Dictation inside the keyboard**, with your choice of engine:
  - in the cloud, with your own key: ElevenLabs, Gemini, or Gemini's Transcribe Live;
  - on the iPhone, with or without internet: Parakeet (Spanish and English) and Kirinki (English);
  - ElevenLabs+, which uses Parakeet when there's no internet.
- **Word lists** for Salvadoran Spanish and for Bible names in Reina-Valera 1960 spelling, plus a personal dictionary.
- **Looks**: key backgrounds and lights, swipe trails, dictation animations, and what happens to the words you delete.

What you type stays on the iPhone, and the logs hold counts only, never text. The cloud engines get your voice and your
★ words while you dictate, and only if you pick one of them.

## What's where

| Folder | What it holds |
|---|---|
| `Keyboard/` | The keyboard extension: the typing screen, dictation, swipe trails, lights, and the files it reads |
| `App/` | The app: settings, looks, words, downloads, and where you save your keys |
| `SpikeKit/` | The logic as a Swift package without dependencies, and its tests |
| `LocalSpeech/` | Parakeet and Kirinki, through FluidAudio |
| `SwipeNet/` | The swipe network, run by ExecuTorch |
| `WordLists/`, `Prompts/` | The word lists, and the texts sent to the cloud engines |
| `Tools/` | The scripts that fetch Kirinki and make the emoji catalogue |
| `media/` | The pictures and clips on this page |

The Xcode project, its targets and some comments still use the first working name, Mic Test (`KeyboardMicTest`,
`MicTest`, `MicTestKeyboard`): it all started as a test of whether a keyboard could use the microphone.

## Building it

You need Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and an iPhone with iOS 26 or later. The simulator
runs everything except the microphone.

1. In `project.yml`, change `com.example.keyboardlogic` to an ID of your own and set your team, then make the same change
   in `SpikeKit/Sources/SpikeKit/Signals.swift`. The App Group must be the same in both files.
2. Kirinki's files (82 MB) aren't in this repository. To build without Kirinki, make an empty folder:

   ```bash
   mkdir Kirinki
   ```

   To build with it, run `Tools/get-kirinki.sh`, which fetches the files and checks each one. Its last file,
   `kirinki-joint.bin`, is made from Kirinki's trainable version by `Tools/kirinki-joint.py`; the script's first lines say
   how.
3. Make the project and open it:

   ```bash
   xcodegen generate
   open KeyboardMicTest.xcodeproj
   ```

4. Run the `MicTest` scheme on your iPhone. Then add the keyboard in Settings › General › Keyboard › Keyboards › Add New
   Keyboard, and turn on Allow Full Access: the keyboard needs it to hear you and to read what you set in the app.

The logic's tests run on the Mac:

```bash
cd SpikeKit
swift test
```

The sample sentences in the tests are made up or come from public recordings.

`build-release.sh` makes a fully optimized build for the A19 chip or newer. It needs Kirinki's files.

There are no keys in this repository. For ElevenLabs or Gemini, paste your own in the app, under Account: it's kept in the
iPhone's Keychain.

## Credits

This keyboard uses other people's work: FUTO's swipe network, Android's word lists, word counts from
OpenSubtitles, Tatoeba's sentences, Kirinki and Parakeet, Unicode's emoji data, FluidAudio, ExecuTorch, and the page logic of ios-keyboard-dictation.
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) says what comes from where and under which licence.

## Licence

KeyboardLogic is under the [MIT License](LICENSE), except for the parts made by others: those keep their own licences, listed
in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
