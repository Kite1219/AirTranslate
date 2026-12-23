# AirTranslate

One-tap, one-way interpretation for **iPhone with iOS 18 or later**. Place the phone near the speaker. The app uses the iPhone microphone while you hear translated speech in AirPods or wired headphones.

**Offline** is the default for new installations. It needs no account, API key or paid minutes. It downloads speech models and Apple’s language resources during setup. After setup it processes speech on the phone and never switches to an online engine. Existing installations may retain their previous engine selection.

## Set up once for your parents

1. Connect to Wi-Fi. While stopped, **hold the gear for 1.5 seconds**. Choose **Offline** and scroll to **Set up offline**. Keep Settings open while the app downloads and verifies the speech files (156 MB download, 194 MB installed). Accept Apple's separate language download if asked. Wait for both installation checkmarks.
2. For English speakers, choose **Translate into → Tiếng Việt**. For Vietnamese speakers choose **English**. Offline expects one speaker using the opposite language. **Home screen text** changes only the main screen labels and prompts. Settings follows the phone’s language.
3. Start with **Balanced**, **Normal** speed and noise suppression, **Adaptive catch-up** on. **Instant** speaks shorter fragments sooner. Longer phrases usually give the translator more context. Captions can be switched off.
4. In iPhone Accessibility settings, make sure English (US) and Vietnamese voices are installed for English speech and unfamiliar Vietnamese names. Choose enhanced voices if available. If Apple’s translation resources are missing, download English and Vietnamese in Apple Translate and return to Settings.
5. Tap **Done**. Connect AirPods, tap **Start Translating**, allow microphone access and wait for **Translating**. Tap **Stop** when finished. Calls or a lost headphone route stop the session. Reconnect and tap Start again.

Use **Delete speech models** followed by **Set up offline** to repair damaged speech files. Apple manages its shared language packs separately. No recordings or caption history are saved by the app. Ask the speaker for permission before listening.

## Get the unsigned IPA from Windows

1. Open [Build unsigned IPA](https://github.com/Kite1219/AirTranslate/actions/workflows/build-ipa.yml). Select a successful run on `main` or use **Run workflow** if you own the repo. The default is `macos-latest`. If Mac capacity is limited, you can select `macos-26-intel` for a manual run. Both produce an arm64 iPhone app.
2. Sign in to GitHub and download **AirTranslate** under **Artifacts**. Extract the ZIP once to get **AirTranslate.ipa**. Leave the IPA intact.
3. For your own build, fork this repo, enable Actions in the fork, then use **Run workflow**. To push a local copy to a new empty repo, run the following in its project folder. Replace YOUR-USERNAME with your GitHub login.

```powershell
git init -b main
git add .github .gitignore AirTranslate Checks project.yml README.md ARCHITECTURE_RESEARCH.md
git commit -m "Build AirTranslate for iPhone"
git push -u https://github.com/YOUR-USERNAME/AirTranslate.git main
```

A push to `main` uses a standard macOS runner to verify pinned native libraries, generate the Xcode project, check streaming logic and package an unsigned Release. The simulator tests download model fixtures separately. The IPA contains no model weights or credentials. See [research and measurements](ARCHITECTURE_RESEARCH.md) and [component notices](AirTranslate/ThirdPartyNotices.txt). This is a personal build. The [Vietnamese recognizer](https://huggingface.co/hynt/Zipformer-30M-RNNT-6000h) has noncommercial restrictions.

## Install on the iPhone

1. Install [Sideloadly for Windows](https://sideloadly.io/) and its listed desktop iTunes and iCloud prerequisites. Connect your unlocked iPhone via USB and trust the computer.
2. Select the phone, drag **AirTranslate.ipa** into Sideloadly, enter your Apple Account there and click **Start**. Complete authentication. Sideloadly signs the unsigned app for that phone.
3. If prompted, trust the developer under **Settings → General → VPN & Device Management** and enable [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) under **Privacy & Security**. Restart and confirm if asked.
4. [Free personal signing expires after seven days](https://developer.apple.com/help/account/basics/about-your-developer-account). Use Sideloadly’s refresh feature or re-sign with the same account and app ID before expiry.

## Optional online engines

Only select an OpenAI engine if you want to stream audio to OpenAI and [pay API charges](https://developers.openai.com/api/docs/pricing). Hold the gear, select the engine, enter your own [API key](https://platform.openai.com/api-keys) and tap **Done**. The key is stored in this iPhone’s Keychain. Never distribute a shared key or include one in a build.

- [gpt-realtime-translate](https://developers.openai.com/api/docs/guides/realtime-translation) detects the source language automatically and streams interpreted audio and captions.
- [gpt-live-1.2](https://developers.openai.com/api/docs/guides/voice-websockets?api=live) is prompted to interpret. Speed and eagerness influence delivery. A conversational model may respond to speech or sometimes wait for a pause.

## Check on a real iPhone

After setup, turn on Airplane Mode with Wi-Fi off and Bluetooth on. Confirm **Offline** is visible. Start without headphones to check the warning. Connect AirPods and have someone speak continuously, including names, times and prices. Check that later phrases are heard while the first translations are playing. Repeat with the other language. Try locking the screen and removing an AirPod pair during speech. Confirm the phone stays quiet and the microphone indicator clears on disconnection.

Translation follows the speaker with some delay. Noise, overlapping voices, rapid speech and incomplete clauses can cause mistakes. If queues fill or the phone gets too hot the app stops with a message. Check timing, missed phrases, battery use and heating over a 30-minute conversation on your own phone.
