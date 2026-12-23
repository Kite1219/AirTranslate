# AirTranslate

[Download AirTranslate 1.5 for iPhone](https://github.com/Kite1219/AirTranslate/releases/download/v1.5/AirTranslate-1.5.ipa) · [Installation](#install-on-the-iphone) · [Voice comparisons and research](Research/README.md)

One-tap, one-way interpretation for **iPhone with iOS 18 or later**. Set the phone on the table with its microphones unobstructed. The app uses the iPhone microphone while you hear translation in AirPods or wired headphones.

**Offline** is the default for new installations. It needs no account, API key or paid minutes. It downloads speech models and Apple’s language resources during setup. After setup it processes speech on the phone and never switches to an online engine. Existing installations may retain their previous engine selection.

## Set up once for your parents

1. Connect to Wi-Fi. While stopped, **hold the gear for 1.5 seconds**. Choose **Offline** and **Translate into → Tiếng Việt** for English speech. Choose English for Vietnamese speech.
2. Tap **Set up offline**. Keep Settings open while the app verifies its speech files (about 620 MB total download for English input). Accept Apple’s separate language download if asked. Wait for the installation checkmarks.
3. Use the defaults for English input. Accuracy first gives the translator more time to consider the whole sentence. Speed sets playback to 0.82×, 1.00× or 1.22×. Keep catch-up off for a steady voice. Home screen text changes only the main screen labels.
4. In iPhone Accessibility settings, make sure English (US) and Vietnamese voices are installed. Choose enhanced voices if available. The app selects an installed voice at Start for the translated language. If no Vietnamese system voice is installed it uses the downloaded Piper voice instead. If Apple’s translation resources are missing, download English and Vietnamese in Apple Translate and return to Settings.
5. Tap **Done**. Connect AirPods, tap **Start Translating**, allow microphone access and wait for **Translating**. Tap **Stop** when finished. Calls or a lost headphone route stop the session. Reconnect and tap Start again.

## Upgrading to 1.5

Sign the new IPA with the same Apple account and app ID. Keep the existing installation. The 1.5 trial and this release share the same downloads. If upgrading from 1.3, on Wi-Fi hold the gear for 1.5 seconds, choose **Offline → Tiếng Việt** and tap **Download high-accuracy English** (464 MB download, 662 MB installed). If the standard pack is missing, **Set up offline** installs both. Wait for **High-accuracy English installed**, then tap **Done**.

## Offline names in 1.5

While stopped, hold the gear for 1.5 seconds. Choose **Offline** and **Tiếng Việt**, then scroll to **Use an English voice for English words** (*Dùng giọng tiếng Anh để đọc từ tiếng Anh*).

- **On by default** — The app uses an English voice for retained English words like Jennifer and Starbucks. UPS stays written as UPS while the voice reads its letters. You may hear the voice change.
- **Off** — The selected Vietnamese voice reads the whole sentence. It may spell unfamiliar names or pronounce them with a Vietnamese accent.

The choice is saved on this iPhone and applies the next time translation starts, including from the shortcut. Both settings use the same translation and captions. No extra download is needed for this switch. [Compare the voices](https://github.com/Kite1219/AirTranslate/releases/download/v1.5/AirTranslate-1.5-Voice-Samples.zip).

## Listening

English recognition starts in **Automatic** with **Accuracy first** pacing. After setup, this uses NVIDIA Nemotron. Without the new download, Automatic selects installed Apple English when available on iOS 26+, otherwise Standard. Accuracy first uses Apple’s high-fidelity translation when available. Leave the phone on the table away from vibrating tools and fans. People can take turns speaking without needing to reset the session.

**Vietnamese voice** changes the voice you hear. Try Yến Nhi (South) or Ngọc Lan (North) after downloading the additional five voices (77 MB). The base pack, English upgrade, voice pack and speaker filter can be managed independently. Apple manages its own language assets.

Under **Advanced settings** you can compare Standard or Apple English, enter up to 15 recognition hints for those two, or try shorter waits. Selecting Apple English prepares its assets on supported devices. Instant uses Standard in Automatic. Upgrading resets English recognition and timing to Automatic and Accuracy first and turns off first-speaker filtering. The optional filter adds delay and can miss replies. Keep it off for ordinary conversations.

The app saves settings and custom terms locally. No recordings or caption history are saved by the app. Ask the speaker for permission before listening.

## Start from the Action button or Control Center

Set up the downloads and microphone permission first. Open Shortcuts, find **AirTranslate → Start Offline Translation** and add that action to a shortcut. Assign it to the [Action button](https://support.apple.com/guide/shortcuts/apdfea15680b/ios) or add the [Shortcut control](https://support.apple.com/guide/shortcuts/apd06a9201d4/ios) to Control Center and choose that shortcut.

This action opens AirTranslate, selects Offline and starts with the saved language and speed. Use it with Settings closed. iOS may require unlocking. Wait for **Translating**, then press the side button to lock. Keep the app running. On iOS 26 or later translation runs independently of the visible screen. Earlier versions use a SwiftUI translation task. Disconnecting headphones or an audio interruption stops the session.

## Build your own unsigned IPA from Windows

1. Open [Build unsigned IPA](https://github.com/Kite1219/AirTranslate/actions/workflows/build-ipa.yml). Select a successful run on `main` or use **Run workflow** if you own the repo. The default is `macos-latest`. If Mac capacity is limited, you can select `macos-26-intel` for a manual run. Both produce an arm64 iPhone app.
2. Sign in to GitHub and download **AirTranslate** under **Artifacts**. Extract the ZIP once to get **AirTranslate.ipa**. Leave the IPA intact.
3. For your own build, fork this repo, enable Actions in the fork, then use **Run workflow**. To push a local copy to a new empty repo, run the following in its project folder. Replace YOUR-USERNAME with your GitHub login.

```powershell
git init -b main
git add .github .gitignore AirTranslate Checks Research project.yml README.md ARCHITECTURE_RESEARCH.md
git commit -m "Build AirTranslate for iPhone"
git push -u https://github.com/YOUR-USERNAME/AirTranslate.git main
```

A push to `main` uses a standard macOS runner to verify pinned native libraries, generate the Xcode project, check streaming logic and package an unsigned Release. Manual builds skip the simulator unless requested. Pushes to main run the simulator tests, downloading model fixtures separately. The IPA includes the English pronunciation model and no credentials. See [research and measurements](ARCHITECTURE_RESEARCH.md) and [component notices](AirTranslate/ThirdPartyNotices.txt). This is a personal build. The [Vietnamese recognizer](https://huggingface.co/hynt/Zipformer-30M-RNNT-6000h) has noncommercial restrictions.

## Install on the iPhone

1. Install [Sideloadly for Windows](https://sideloadly.io/) and its listed desktop iTunes and iCloud prerequisites. Connect your unlocked iPhone via USB and trust the computer.
2. Select the phone, drag **AirTranslate-1.5.ipa** or your own built IPA into Sideloadly, enter your Apple Account there and click **Start**. Complete authentication. Sideloadly signs the unsigned app for that phone.
3. If prompted, trust the developer under **Settings → General → VPN & Device Management** and enable [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) under **Privacy & Security**. Restart and confirm if asked.
4. [Free personal signing expires after seven days](https://developer.apple.com/help/account/basics/about-your-developer-account). Use Sideloadly’s refresh feature or re-sign with the same account and app ID before expiry.

## Optional online engines

Only select an OpenAI engine if you want to stream audio to OpenAI and [pay API charges](https://developers.openai.com/api/docs/pricing). Hold the gear, select the engine, enter your own [API key](https://platform.openai.com/api-keys) and tap **Done**. The key is stored in this iPhone’s Keychain. Never distribute a shared key or include one in a build.

- [gpt-realtime-translate](https://developers.openai.com/api/docs/guides/realtime-translation) detects the source language automatically and streams interpreted audio and captions.
- [gpt-live-1.2](https://developers.openai.com/api/docs/guides/voice-websockets?api=live) is prompted to interpret. Speed and eagerness influence delivery. A conversational model may respond to speech or sometimes wait for a pause.

## Check on a real iPhone

After setup, turn on Airplane Mode with Wi-Fi off and Bluetooth on. Confirm **Offline** is visible. Start without headphones to check the warning. Connect AirPods and have someone speak continuously, including names, times and prices. Check that later phrases are heard while the first translations are playing. Repeat with the other language. Try locking the screen and removing an AirPod pair during speech. Confirm the phone stays quiet and the microphone indicator clears on disconnection.

Translation follows the speaker with some delay. Overlapping voices, rapid speech and noise can cause errors. To stay live, the app can combine clauses or skip older queued speech with an on-screen notice. Quality settings stay active when the phone is warm or Low Power Mode is enabled. Critical temperatures stop the session until the phone cools and you restart. [iOS can still reduce performance](https://support.apple.com/en-us/118431). Check timing, missed phrases, heat and battery over a 30-minute conversation on your own phone.
