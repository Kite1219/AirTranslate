# AirTranslate

One-tap, one-way interpretation for iPhone with iOS 17 or later. Place the phone near the speaker and listen through AirPods or wired headphones. The iPhone mic stays on while the translation plays.

## Get the unsigned IPA from Windows

1. Open [Build unsigned IPA](https://github.com/Kite1219/AirTranslate/actions/workflows/build-ipa.yml). Select a successful run on `main` or use **Run workflow** if you own the repo. The default is `macos-latest`. If Mac capacity is limited, you can select `macos-26-intel` for a manual run. Both produce an arm64 iPhone app.
2. Sign in to GitHub and download **AirTranslate** under **Artifacts**. Extract the ZIP once to get **AirTranslate.ipa**. Leave the IPA intact.
3. For your own build, fork this repo, enable Actions in the fork, then use **Run workflow**. To push a local copy to a new empty repo, run the following in its project folder. Replace YOUR-USERNAME with your GitHub login.

```powershell
git init -b main
git add .github .gitignore AirTranslate Checks project.yml README.md
git commit -m "Build AirTranslate for iPhone"
git push -u https://github.com/YOUR-USERNAME/AirTranslate.git main
```

A push to `main` runs XcodeGen, the stream checks and an unsigned Release build with the iPhone SDK. No signing certificates or OpenAI key are needed for the build. The project uses Swift 5 language mode with a Swift 5.9 or newer compiler.

## Install on the iPhone

1. Install [Sideloadly for Windows](https://sideloadly.io/) and its listed desktop iTunes and iCloud prerequisites. Connect your unlocked iPhone via USB and trust the computer.
2. Select the phone, drag **AirTranslate.ipa** into Sideloadly, enter your Apple Account there and click **Start**. Complete authentication. Sideloadly signs the unsigned app for that phone.
3. If prompted, trust the developer under **Settings → General → VPN & Device Management** and enable [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) under **Privacy & Security**. Restart and confirm if asked.
4. [Free personal signing expires after seven days](https://developer.apple.com/help/account/basics/about-your-developer-account). Use Sideloadly’s refresh feature or re-sign with the same account and app ID before expiry.

## Set up once

Hold the gear for **1.5 seconds** while stopped. Enter a dedicated [OpenAI API key](https://platform.openai.com/api-keys), choose your preferences, and tap **Done**. The key is stored in this device’s Keychain. Never paste a key into this repository, a workflow or a support screenshot. An API account with billing and model access is required.

- **Home screen text** changes the buttons, labels and prompts on the main screen. It follows the iPhone language until you choose **Tiếng Việt (VN)** or **English (EN)**. Your choice is saved. Settings stays in the iPhone language.
- **Translate into** separately controls the speech you hear and the translated captions you read.

- [gpt-realtime-translate](https://developers.openai.com/api/docs/guides/realtime-translation) is recommended. It detects the source language and streams translation and captions while speech continues. Both [Vietnamese and English](https://developers.openai.com/cookbook/examples/voice_solutions/realtime_translation_guide) are supported.
- [gpt-live-1.2](https://developers.openai.com/api/docs/guides/voice-websockets?api=live) is a full-duplex conversational model prompted to interpret. Speed is a spoken pace instruction. [Eagerness](https://developers.openai.com/api/docs/guides/live-conversations) affects when it replies during pauses. It may wait longer or occasionally respond conversationally.

Connect headphones, tap **Start Translating**, allow microphone access and wait for **Translating**. Tap **Stop** when finished, including after locking the screen. Audio continues while locked. Disconnection or a call stops the session. Reconnect headphones and tap Start again. Network drops retry automatically. Audio spoken during a drop is lost.

Get consent before streaming nearby speech. The app sends microphone audio, including quiet intervals, to OpenAI while connected. It saves no local recordings or caption history. [API usage costs money](https://developers.openai.com/api/docs/pricing). This personal build uses your own key directly on-device. [OpenAI recommends server-side key handling](https://help.openai.com/en/articles/5112595-best-practices-for-api-key-safety) for distributed apps. Never distribute a shared key.

## Check on a real phone

Start without headphones and confirm the prompt. With AirPods, have someone speak English continuously, including numbers and names, while Vietnamese audio plays. Check that later sentences are translated without pausing the speaker. Lock the screen, briefly disconnect the network, reconnect, then remove the AirPods during speech. Confirm playback stops, the phone stays quiet and the mic indicator clears. Repeat with English output and the other engine. Bluetooth latency, room noise, overlapping voices and network quality affect results.
