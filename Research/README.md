# Offline voice experiments for Eng2Viet Live 1.5

[Listen to all six pairs](https://github.com/Kite1219/Eng2Viet-Live/releases/download/v1.5/Eng2Viet-Live-1.5-Voice-Samples.zip) · [Design and recognition measurements from earlier versions](../ARCHITECTURE_RESEARCH.md) · [Model sources and credits](../AirTranslate/ThirdPartyNotices.txt)

The question for 1.5 was how to make names easier to recognize without changing the voice for ordinary Vietnamese. The switch affects only playback in offline English-to-Vietnamese sessions. Both modes keep the same caption and name recovery logic.

## Reproduce the experiments

These Python tools run separately from the iPhone app. They require Python 3.11 or later, curl and an internet connection for the initial model downloads. We ran them with Python 3.12 on Windows. From the repository root in PowerShell run the following commands.

~~~powershell
python -m venv build/voice-env
$python = ".\build\voice-env\Scripts\python.exe"
& $python -m pip install -r Research/requirements.txt
& $python Research/voices.py
~~~

Look in **build/voice-lab/samples** for twelve WAV files at 24 kHz. Each voice reads four prepared sentences twice. Files ending in **on** use short English insertions. Files ending in **off** use Vietnamese alone, spelling unfamiliar short words as the downloaded Vietnamese voices do. These samples approximate the app's rendering with fixed boundaries and a short pause between sentences. The iPhone also supports Apple voices which are absent from this experiment.

> Tôi sẽ gặp bạn ở Starbucks vào lúc ba giờ chiều.

> Jennifer đã thanh toán bằng Venmo.

> Tôi đã mua iPhone Pro Max trên Amazon.

> UPS sẽ giao hàng vào thứ sáu.

For the optional speech recognition check and full voice comparison, run each command separately. The recognition check adds a 464 MB download and uses the same English model as Accuracy first. The comparison uses a separate speaker model and an English lexicon for the original ranking phrase.

~~~powershell
& $python Research/voices.py --recognize
& $python Research/compare.py
~~~

[assets.py](assets.py) verifies the archives and prepares only the required files under the ignored build folder. It reuses the project's [English pronunciation builder](../Checks/english_voice.py), [Vietnamese files](../AirTranslate/OfflineAssets.json) and [English model manifest](../AirTranslate/EnglishAssets.json). Run the scripts from a clean checkout to refresh the downloads. Compare the newly generated recognition.txt, references.csv and scores.csv in build/voice-lab with the committed [baseline](baseline/). Synthesis varies across runs and hardware. Expect small timing differences and changes in rank.

## How the pairs were chosen

1. In the [initial trial](baseline/phoneme-trial.txt), we supplied English phonemes to Vietnamese models. An English recognizer missed many names. A bilingual replacement would also change everyday Vietnamese speech.
2. For the [voice comparison](compare.py), each Vietnamese speaker said “chào bạn tôi muốn đặt một cuộc hẹn vào thứ hai tuần sau”. Each of 904 English speakers said “starbucks and amazon in seattle”. The English screening lexicon is the original sherpa-onnx export. Runtime uses the adapted CMU dictionary with custom pronunciations.
3. Estimate pitch by autocorrelation of voiced frames. Score the normalized WeSpeaker similarity after subtracting penalties for pitch, loudness and duration differences. The weights are 0.57, 0.10 and 0.10 on absolute log ratios, with a duration target of 1.95 seconds. Blank cells indicate samples outside the pitch, volume or length bounds. 747 passed the initial screen. These are engineering heuristics.
4. Compare the [top two candidates per voice](baseline/shortlist.txt) on names and initials. The shipped choices are listed below. Four use the highest score and two use the runner-up. The scores measure similarity and cannot establish pronunciation quality.

| Vietnamese option | Model speaker ID | English speaker ID | Initial score |
|---|---:|---:|---:|
| Ngọc Lan | 0 | 560 | 0.242 |
| Minh Anh | 1 | 355 | 0.270 |
| Quang Huy | 2 | 508 | 0.297 |
| Thu Hà | 3 | 150 | 0.243 |
| Yến Nhi | 4 | 656 | 0.402 |
| VAIS | 0 in the separate compact model | 283 | 0.107 |

See the [reference measurements](baseline/references.csv) and [all 904 candidate scores](baseline/scores.csv). Only scalar measurements are archived. Speaker vectors stay in memory during a rerun.

## What to check next

The original [18 English phrase checks](baseline/recognition.txt) recovered Jennifer, iPhone, Amazon, UPS and Walmart across all six voices. The recognizer returned both Venmo and PayPal together exactly for Thu Hà only. This is an indirect test using generated English speech. A recognition error can come from either model. The test does not run Apple translation or measure naturalness, audio routing, battery use or latency on iPhone.

For changes to [name detection](../AirTranslate/SpokenNames.swift), extend [the Swift checks](../Checks/main.swift) with real ambiguity cases such as Apple Pay versus an apple, AI versus Vietnamese “ai”, prices and initials. When changing [voice IDs](../AirTranslate/NameVoice.swift) update PARTNERS in [voices.py](voices.py). Keep these reference data intact for comparison.

On iPhone, try the four sentences in English with AirPods and airplane mode, with Bluetooth enabled. Test both settings after stopping and restarting. Compare the same captured names in the captions, the first English word after a cold start, fast back-to-back names and steady playback during ordinary speech. Check the saved choice after relaunching and starting via the shortcut. New speaker recordings are unnecessary for the synthetic benchmarks.
