<p align="center">
  <img src="AirTranslate/Assets.xcassets/AppIcon.appiconset/Eng2VietLive.png" width="112" height="112" alt="Eng2Viet Live app icon" />
</p>

<h1 align="center">Eng2Viet Live</h1>

<p align="center">
  <strong>Open research, reproducible benchmarks, and an offline-first iOS reference app for stable, real-time English-to-Vietnamese live speech translation.</strong>
</p>

<p align="center">
  <a href="https://github.com/Kite1219/Eng2Viet-Live/releases/download/v1.5/AirTranslate-1.5.ipa">Download v1.5 IPA (iPhone)</a> ·
  <a href="#why-this-repository-stands-out">Capabilities &amp; Research</a> ·
  <a href="ARCHITECTURE_RESEARCH.md">Architecture &amp; Benchmarks</a> ·
  <a href="Research/README.md">Voice Experiments</a> ·
  <a href="#install-on-iphone">Install on iPhone</a>
</p>

---

**Eng2Viet Live** *(formerly AirTranslate)* is built as a practical engineering benchmark and open reference resource for anyone researching or building **low-latency, continuous English-to-Vietnamese live speech translation** on mobile devices.

Designed for **iPhone (iOS 18 or later)** with AirPods or wired headphones, it captures nearby speech from the iPhone microphone while streaming translated audio privately into your ears — **completely offline by default**, with no account, API key, or cloud dependency after one-time setup. Optional OpenAI streaming engines are also supported for comparison.

## Why This Repository Stands Out

Most live-translation demos break down in real rooms: quiet speakers get dropped, proper nouns and brands get garbled, playback queues stall during long conversations, or audio cuts off when the screen locks. This repository documents every layer built to make **English → Vietnamese live interpretation** stable, reproducible, and honest about its tradeoffs:

- **Fully offline, overlapping pipeline (iOS 18+):** Runs audio cleanup (GTCRN + Silero VAD), streaming speech recognition (NVIDIA Nemotron / FastConformer via `sherpa-onnx` and ONNX Runtime), Apple on-device translation (`TranslationSession`), and neural TTS (Piper/VITS) concurrently — no cloud fallback in Offline mode.
- **High-accuracy streaming English ASR:** Uses NVIDIA Nemotron Speech Streaming 0.6B (560 ms chunk export) with adaptive gain control, a 75/25 original-to-denoised blend for room reflections, and a 640 ms VAD pre-roll to preserve weak word onsets.
- **Context-aware clause stability & anti-stall queues:** Emits immutable committed prefixes, protects multi-word phrases/digits/negations with marker verification, separates source and translated queues, and sheds stale backlog gracefully with nonfatal notices so long conversations stay live.
- **Mixed-language pronunciation for English names & initials (v1.5):** Instead of forcing Vietnamese TTS voices to spell out brands and names (like *Starbucks*, *Jennifer*, *iPhone*, *Amazon*, or *UPS*), the app splices short English spans synthesized with a pitch- and similarity-matched Piper LibriTTS-R speaker (backed by a 117,509-entry adapted CMUdict lexicon).
- **Reproducible research & baselines:** Includes runnable Python experiment scripts, scalar screening data across **904 English speaker candidates**, word-error-rate benchmarks across clean/quiet/reverberant/competing-voice conditions, and downloadable synthetic voice-comparison samples.
- **One-tap usability & safety guards:** Enforces private headphone routing, stops cleanly on audio interruptions or route loss, supports Action Button / Control Center Shortcuts launch, handles thermal throttling gracefully, and offers bilingual home-screen UI switching independently of the translation direction.
- **Two-way support & optional cloud baselines:** Supports Vietnamese → English offline translation as well as optional `gpt-realtime-translate` and `gpt-live-1.2` OpenAI streaming engines stored behind Keychain-protected user API keys.

## Research Snapshot

Key measurements recorded on Windows using native `sherpa-onnx` 2.0.4 models (pre-translation word errors, lower is better; see [ARCHITECTURE_RESEARCH.md](ARCHITECTURE_RESEARCH.md) for full methodology, caveats, and why physical iPhone validation is still required):

| Test set (English ASR) | 1.3 Balanced | 1.4 Nemotron default |
|---|---:|---:|
| Phone & general speech, original (243 words) | 31 / 243 | **19 / 243** |
| Phone & general speech, simulated room (243 words) | 75 / 243 | **34 / 243** |
| Audiobook, competing voices (177 words) | 65 / 177 | **55 / 177** |
| Salon requests, simulated room (138 words) | 10 / 138 | **2 / 138** |
| Salon requests, competing voices (138 words) | 33 / 138 | **1 / 138** |

Explore the research materials:
- **[ARCHITECTURE_RESEARCH.md](ARCHITECTURE_RESEARCH.md)** — Full pipeline design across versions 1.0–1.5, adaptive gain control, queue stability, speaker focus experiments, and recognition measurements.
- **[Research/README.md](Research/README.md)** — Reproducible scripts (`voices.py`, `compare.py`, `assets.py`) to compare all 904 English voice candidates against 6 Vietnamese Piper voices and regenerate the v1.5 name-pronunciation samples.
- **[Research/baseline/](Research/baseline/)** — Archived CSV scores, reference acoustic measurements, shortlist notes, and recognition outputs.
- **[v1.5 Research Archive (.zip)](https://github.com/Kite1219/Eng2Viet-Live/releases/download/v1.5/AirTranslate-1.5-Research.zip)** & **[v1.5 Voice Samples (.zip)](https://github.com/Kite1219/Eng2Viet-Live/releases/download/v1.5/AirTranslate-1.5-Voice-Samples.zip)** — Pre-generated artifacts from the v1.5 release.

> **Research caveat:** The committed recognition and voice-similarity benchmarks were run on Windows using public/synthetic clips and do **not** measure physical iPhone microphone acoustics, Bluetooth latency, Apple translation quality, battery life, or thermal behavior.

## Quick Start & Setup

1. Connect your iPhone to Wi-Fi. While stopped, **press and hold the gear icon for 1.5 seconds**. Select **Offline** and **Translate into → Vietnamese** for English speech (or **English** for Vietnamese speech).
2. Tap **Set up offline**. Keep Settings open while the app verifies and installs speech models (~620 MB total download for English input). Accept Apple’s language-resource prompt if shown and wait for the checkmarks.
3. Keep the defaults for English input: **Automatic** recognition with **Accuracy first** pacing. Adjust **Speed** (`0.82×`, `1.00×`, `1.22×`), keep **Adaptive catch-up** off for a steady pace, and pick your preferred **Home screen text** language.
4. In iPhone **Accessibility** settings, install English (US) and Vietnamese system voices (enhanced voices if available). If no Vietnamese system voice is installed, the app falls back to the downloaded Piper voice. If Apple translation resources are missing, download English and Vietnamese inside Apple Translate and return to Settings.
5. Tap **Done**, connect AirPods or wired headphones, tap **Start Translating**, grant microphone access, and wait for **Translating**. Tap **Stop** when finished. Calls or a lost headphone route automatically stop the session.

### Offline English Names & Brands (v1.5)

Hold the gear for 1.5 seconds while stopped, choose **Offline → Vietnamese**, and scroll to **Use an English voice for English words**:

- **On (default):** A matched English voice reads retained English words such as *Jennifer*, *Starbucks*, and *UPS* (spelled out letter by letter while remaining written as `UPS`).
- **Off:** The selected Vietnamese voice reads the entire sentence. Unfamiliar English words may be spelled out or spoken with a Vietnamese accent.

The preference persists on-device and applies on the next session start, including via Shortcuts. Translation, captions, and model downloads are identical either way. [Download the 6-pair voice sample pack](https://github.com/Kite1219/Eng2Viet-Live/releases/download/v1.5/AirTranslate-1.5-Voice-Samples.zip).

### Listening, Voices & Advanced Controls

- **Placement:** Set the phone flat on a table with its microphones unobstructed, away from vibrating tools or fans. Multiple people can take turns speaking without resetting the session.
- **Regional Vietnamese voices:** Download the optional 5-voice regional pack (77 MB, Southern and Northern accents) from Settings to switch between speakers. The base pack, English accuracy upgrade, regional voice pack, and optional speaker-focus model (27 MB) are managed independently.
- **Advanced settings:** Compare **Standard** (FastConformer) or **Apple English** (`SpeechAnalyzer` on iOS 26+), add up to 15 custom recognition hints for those two engines, adjust pacing/noise suppression, or test the optional first-speaker filter (adds latency and is off by default).
- **Privacy:** Settings and custom hints are stored locally on the iPhone. In Offline mode, the app never uploads audio, saves recordings, or persists caption history. Always obtain speaker permission before listening.

### Start from the Action Button or Control Center

After completing setup and granting microphone permission, open **Shortcuts**, add **Eng2Viet Live → Start Offline Translation** (appears under the app name in Shortcuts), and assign it to the [Action button](https://support.apple.com/guide/shortcuts/apdfea15680b/ios) or a [Control Center shortcut control](https://support.apple.com/guide/shortcuts/apd06a9201d4/ios).

The shortcut opens the app, selects Offline mode, and starts using your saved language and speed. Wait for **Translating**, then lock the screen if desired while keeping the app running. On iOS 26+, translation runs independently of the visible screen; earlier versions use a SwiftUI translation task.

## Upgrading from Earlier Releases (AirTranslate 1.3–1.5)

Re-sign the new IPA using the **same Apple Account and app ID** (`com.kiet.airtranslate`) and keep the existing installation intact so downloaded models and preferences are preserved.

If upgrading from 1.3, open Settings on Wi-Fi, choose **Offline → Vietnamese**, and tap **Download high-accuracy English** (464 MB download, 662 MB installed). If the base pack is missing, **Set up offline** installs both.

## Build Your Own Unsigned IPA (No Mac Required)

1. Open the [Build unsigned IPA](https://github.com/Kite1219/Eng2Viet-Live/actions/workflows/build-ipa.yml) workflow. Pick a successful run on `main`, or trigger **Run workflow** in your own fork/repo. Default runner is `macos-latest`; `macos-26-intel` is available for manual runs if Apple silicon capacity is queued. Both produce an `arm64` iPhone app.
2. Download the build artifact under **Artifacts** (currently uploaded as `AirTranslate` containing `AirTranslate.ipa`) and extract the ZIP once to get the unsigned `.ipa`.
3. To build from a fork, enable GitHub Actions in your fork and click **Run workflow**.

Pushes to `main` verify pinned native libraries, generate the Xcode project via XcodeGen, run stream-contract checks, package an unsigned Release IPA (including the bundled English pronunciation model and zero credentials), and run simulator tests with separately fetched fixtures. Manual workflow dispatches skip simulator tests unless requested.

## Install on iPhone

1. Install [Sideloadly for Windows](https://sideloadly.io/) along with its listed iTunes and iCloud prerequisites. Connect your unlocked iPhone over USB and trust the computer.
2. Drag [AirTranslate-1.5.ipa](https://github.com/Kite1219/Eng2Viet-Live/releases/download/v1.5/AirTranslate-1.5.ipa) (or your freshly built unsigned IPA) into Sideloadly, enter your Apple Account, and click **Start**.
3. On iPhone, trust the developer profile under **Settings → General → VPN & Device Management**, and enable [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) under **Privacy & Security** if prompted.
4. [Free personal signing expires every seven days](https://developer.apple.com/help/account/basics/about-your-developer-account). Refresh via Sideloadly or re-sign with the same account and app ID before expiration.

## Optional Online Engines

To benchmark cloud translation or use streaming API models, hold the gear icon, select an OpenAI engine, enter your own [OpenAI API key](https://platform.openai.com/api-keys) (stored in the iPhone Keychain; [API charges apply](https://developers.openai.com/api/docs/pricing)), and tap **Done**:

- [`gpt-realtime-translate`](https://developers.openai.com/api/docs/guides/realtime-translation) — Automatic source-language detection with streamed interpreted audio and captions.
- [`gpt-live-1.2`](https://developers.openai.com/api/docs/guides/voice-websockets?api=live) — Prompt-guided interpretation with configurable speed and eagerness.

## Verify on a Physical iPhone

After setup, enable **Airplane Mode** (Wi-Fi off, Bluetooth on) and confirm **Offline** is active:
1. Tap **Start Translating** without headphones to verify the AirPods warning appears.
2. Connect AirPods and have someone speak continuously with names, times, and prices. Confirm later phrases play while earlier translations finish.
3. Repeat in the reverse direction (Vietnamese → English).
4. Lock the screen during speech, and test removing headphones mid-sentence to verify audio stays private and the microphone indicator clears.
5. Check latency, missed phrases, device heat, and battery drain across a 30-minute conversation. Critical device temperatures stop the session until the phone cools; [iOS may still throttle performance](https://support.apple.com/en-us/118431) under sustained load.

## Repository Layout & Backwards Compatibility

| Path | Purpose |
|---|---|
| `AirTranslate/` | Native SwiftUI iOS app source, localization catalogs, assets, manifests, and `ThirdPartyNotices.txt`. |
| `Checks/` | Stream-contract checks, model/UI test targets, runtime fetcher (`prepare.py`), and CMUdict builder (`english_voice.py`). |
| `Research/` | Reproducible Python voice-matching scripts and archived `baseline/` benchmark outputs. |
| `ARCHITECTURE_RESEARCH.md` | Detailed architectural rationale, version notes, and measurement logs. |
| `.github/workflows/build-ipa.yml` | Unsigned IPA CI build and simulator verification workflow. |
| `project.yml` | XcodeGen specification for building the app and test targets. |

*Note for contributors:* Internal Xcode target/source folder names (`AirTranslate/`), bundle identifier (`com.kiet.airtranslate`), Keychain service key, and existing `v1.5` release asset filenames intentionally retain their original identifiers so existing iPhone installs upgrade cleanly and CI workflows remain unbroken.

## Licensing & Usage Notices

This project is shared for **personal listening and research**. Third-party runtimes and models have separate licenses — review [AirTranslate/ThirdPartyNotices.txt](AirTranslate/ThirdPartyNotices.txt) before redistributing or modifying builds. In particular, the offline [Vietnamese recognizer (`hynt/Zipformer-30M-RNNT-6000h`)](https://huggingface.co/hynt/Zipformer-30M-RNNT-6000h) is licensed under **CC BY-NC-ND 4.0 (noncommercial, no derivatives)**.
