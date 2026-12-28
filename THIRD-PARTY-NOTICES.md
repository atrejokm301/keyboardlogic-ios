# Third-party notices

These parts of KeyboardLogic come from other people, each under its own licence. The licences below cover those parts only.

## In this repository

### FUTO Swipe model

- File: `Keyboard/futo-swipe.pte`, FUTO's own int8 export, unchanged.
- By FUTO Holdings, Inc., under the FUTO Model Weights License 1.0: `Keyboard/futo-swipe-LICENSE.txt`.
- The licence asks every app that uses it to show this notice where its users can see it, and this app does (Keyboard
  page): Swipe typing is powered by "FUTO Swipe" technology.

### Android word lists

- Files: `Keyboard/swipe-words.bin`, and `Keyboard/swipe-trie.bin`, which is made from it.
- From `en_US_wordlist.combined` and `es_wordlist.combined` in the Android Open Source Project's
  [LatinIME](https://android.googlesource.com/platform/packages/inputmethods/LatinIME/) (`dictionaries/`).
- Copyright (c) 2008, The Android Open Source Project, under the Apache License 2.0. Its notice, which also says "Includes
  Dictionaries © Lexiteria LLC. Used by permission.", is in `Licenses/Android-LatinIME-NOTICE.txt`.
- Changed: rare words left out, the two lists joined in one file, the numbers of everyday chat words raised, the
  words of `WordLists/salvadoreno.txt` and `WordLists/biblia.txt` added, everyday Spanish words and verb forms added, and
  the Spanish words' numbers weighed anew with how often each is said (see OpenSubtitles).

### OpenSubtitles

- Files: `Keyboard/known-words.txt` (names and shorthand autocorrect leaves alone) and the Spanish words' numbers in
  `Keyboard/swipe-words.bin`.
- Counted from part of the English and Spanish film subtitles in
  [OPUS OpenSubtitles v2018](https://opus.nlpl.eu/OpenSubtitles.php), which come from
  [www.opensubtitles.org](http://www.opensubtitles.org/). Pierre Lison and Jörg Tiedemann, "OpenSubtitles2016: Extracting
  Large Parallel Corpora from Movie and TV Subtitles", LREC 2016.
- Changed: only how often each word turns up is kept, no subtitles.

### Tatoeba sentences

- File: `Keyboard/next-words.bin`: which word tends to follow which, counted from English and Spanish sentences.
- From [Tatoeba](https://tatoeba.org), under [CC BY 2.0 FR](https://creativecommons.org/licenses/by/2.0/fr/).
- Changed: only the counts of word pairs and triples are kept, not the sentences.

### Unicode emoji data

- Files: `Tools/emoji-test-16.0.txt`, unchanged, and `SpikeKit/Sources/SpikeKit/EmojiCatalog.swift`, made from it by
  `Tools/make-emoji-catalog.py`.
- © 2024 Unicode®, Inc., under the Unicode License v3: `Licenses/Unicode-License-v3.txt`.

### ios-keyboard-dictation

- File: `Keyboard/WebMicProbe.swift`. The web page it loads, which records the microphone for the keyboard, is adapted from
  [stephancill/ios-keyboard-dictation](https://github.com/stephancill/ios-keyboard-dictation).
- Copyright (c) 2026 Stephan Cilliers, under the MIT License: `Licenses/ios-keyboard-dictation-LICENSE.txt`.

## Fetched when you build, or by the app

- **Kirinki-110M** by Feanor Labs / Auri, built on NVIDIA's Parakeet-TDT-CTC-110M:
  [huggingface.co/FeanorLabs/Kirinki-110M](https://huggingface.co/FeanorLabs/Kirinki-110M), under
  [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). `Tools/get-kirinki.sh` fetches it. Its last layer is
  repackaged by `Tools/kirinki-joint.py`: the same numbers in another file format.
- **Parakeet Ultra**, moondream's version of NVIDIA's parakeet-tdt-0.6b-v3, converted for Apple devices by FluidInference:
  [huggingface.co/FluidInference/parakeet-ultra-coreml](https://huggingface.co/FluidInference/parakeet-ultra-coreml),
  under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The app downloads it when you ask for it.
- **FluidAudio** by FluidInference: [github.com/FluidInference/FluidAudio](https://github.com/FluidInference/FluidAudio),
  under the Apache License 2.0.
- **ExecuTorch**, from the PyTorch project: [github.com/pytorch/executorch](https://github.com/pytorch/executorch), under a
  BSD licence. Its prebuilt libraries come from the address ExecuTorch's own package lists.
