# Offline interpretation decisions

Research and local model trials, December 2026. The priority is listening to one English speaker through an iPhone and hearing Vietnamese in headphones. We need overlapping capture, recognition, translation and playback. A translation may trail the speaker because later words can change the meaning of earlier ones.

## English names in Vietnamese speech, 1.5

Build 7 adds a saved choice for offline Vietnamese output. The default preserves the mixed speech from trial build 6. Turning it off skips English voice selection and speech splitting. The caption, name recovery and Vietnamese translation still follow the same path. See the [reproducible voice experiments, data and limitations](Research/README.md).

The [regional voice model](https://huggingface.co/CakeByVPBank/piper-pgl-v4-vi_VN-version39_epoch39) is trained for Vietnamese. Injecting English phonemes gave poor name recognition locally. A multilingual replacement such as [VieNeu-TTS](https://github.com/vttrungeco/vieneu-tts) would change the selected voice for entire sentences. Instead the app uses [Piper LibriTTS-R](https://huggingface.co/rhasspy/piper-voices/blob/main/en/en_US/libritts_r/medium/MODEL_CARD) through the existing [sherpa-onnx runtime](https://k2-fsa.github.io/sherpa/onnx/tts/pretrained_models/vits.html) for short English spans. Build-time conversion of [CMUdict](https://github.com/cmusphinx/cmudict) and custom pronunciations supplies 117,509 entries. The bundled files add about 82 MB unpacked. The English model loads on first use, which can delay that clause.

Only words seen in the English input qualify. Recognized brands can pass through alone. If one disappears and the queue has room, one extra translation can protect it using markers. Reject missing or duplicated markers, changed digits and unchanged input. Names outside this set depend on the recognizer and translator retaining them. Capitalization and the Vietnamese vocabulary help disambiguate words but do not prove that a word is a name.

We compared 904 English samples by pitch and speaker similarity to six Vietnamese options on Windows. The selected pairs are approximate. A local English recognizer recovered Jennifer, iPhone, Amazon and UPS across the six phrase tests. Venmo and PayPal varied. These synthetic examples measure intelligibility only indirectly. They do not measure iPhone latency, recognition in a noisy room or Apple translation quality. Mixed clauses use bounded 24 kHz audio with trimmed edges, short fades and English volume adjustment before scheduling. All-Vietnamese speech bypasses joining.

## Original offline pipeline

The table below documents the starting point. The 1.4 recognition and 1.5 pronunciation sections describe the defaults used today.

|Stage|Implementation and source|Size and scheduling|
|---|---|---|
|Audio|[AVAudioSession A2DP](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/allowbluetootha2dp), preferred built-in mic, verified input and output, private route required|16 kHz mono offline, 512 samples per packet (32 ms). The existing network path stays at 24 kHz.|
|Cleanup|[GTCRN](https://github.com/Xiaobin-Rong/gtcrn/tree/main/stream) and [Silero](https://github.com/snakers4/silero-vad) via [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/tree/v2.0.4), CPU ONNX Runtime 1.28.2|0.54 + 0.64 MB. Streaming denoiser, speech gate with pre-roll and a short silence tail.|
|English recognition|[NVIDIA FastConformer streaming transducer](https://huggingface.co/nvidia/stt_en_fastconformer_hybrid_large_streaming_multi) INT8, 480 ms lookahead. Balanced uses three paths with vocabulary hints. Instant uses greedy decoding.|137 MB of weights and vocabulary, two threads.|
|Vietnamese recognition|[hynt Zipformer 30M RNNT](https://huggingface.co/hynt/Zipformer-30M-RNNT-6000h) INT8, short overlapping recognition windows|33.9 MB. Load only the recognizer for the current direction. Personal, noncommercial use. Review the upstream terms before distributing or commercializing models.|
|Stable clauses|Two consecutive partial hypotheses, trailing word held back, earlier commits immutable. Punctuation, conjunctions, pauses, age and length bound the wait.|Small in-memory state. No unbounded conversation history.|
|Text translation|[Apple TranslationSession](https://developer.apple.com/documentation/translation/translationsession) using installed languages directly on iOS 26+, SwiftUI lifetime on iOS 18, explicit source and target, [installed language pair check](https://developer.apple.com/documentation/translation/languageavailability/status) before starting.|System-managed size and memory vary. Prepare during setup with user approval. Check both directions. No cloud fallback.|
|Speech|[VAIS-1000 medium Piper/VITS](https://huggingface.co/rhasspy/piper-voices/blob/main/vi/vi_VN/vais1000/medium/MODEL_CARD) INT8 with [Vietnamese lexicon and normalization FST](https://k2-fsa.github.io/sherpa/onnx/tts/pretrained_models/vits.html). Prefer a single installed Apple voice per session. Use the downloaded neural voice if no Vietnamese voice is installed.|18.6 MB model plus 3.38 MB lexicon, tokens and rules. Generate short phrases off the main thread and play through one private audio graph.|

The app downloads selected [ASR](https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models), [denoising](https://github.com/k2-fsa/sherpa-onnx/releases/tag/speech-enhancement-models) and [speech](https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models) assets separately from Apple’s shared language pack. Verify both compressed and installed files. Extract only the expected files. No audio uploads or remote inference in Offline.

## Evidence and limits

Local Windows tests used the 2.0.4 native sherpa runtime, two recognition threads and the public model archives’ example WAV files. A real-time factor of 0.2 means one second of audio took 0.2 seconds of compute. These are short, warm decode trials excluding model load.

|Candidate|Measured on this Windows host|Decision|
|---|---|---|
|FastConformer 80 ms vs 480 ms|0.506–0.549 vs 0.200–0.221 on 3 English clips, including 8 kHz. Both recovered the example wording with small spelling differences.|Use 480 ms. Extra compute headroom matters for concurrent speech generation.|
|PengChengStarling streaming multilingual|338.9 MB, 0.25–0.35 on six clips. Returned just one word on the narrowband English example.|Avoid this higher memory cost and observed failure.|
|Vietnamese 30M|0.051–0.055 on three Vietnamese samples. It decoded a separate VITS sample containing a price as “giá của nó là hai mươi đô la”.|Repeated inference on short windows is feasible. Retain a little left context at hard boundaries.|
|VITS voice|0.95–1.38 s to generate 1.47–2.32 s of Vietnamese at 22,050 Hz on three short phrases.|Synthesize concurrently with recognition. Validate names, numbers, tones and naturalness with a native listener.|

Planning estimates for a recent iPhone, **unmeasured**. Allow roughly 300–650 MB for runtime, model loads, intermediate tensors and queues in the heavier direction, plus OS services. Expect roughly 2–5 seconds from the beginning of a typical short clause to first sound after warmup, longer at cold start or when grammar requires context. Measure physical iPhone peak memory, speech-end to playback, underruns, battery, and thermal state over 30 minutes. Simulator checks alone cannot establish Bluetooth routing, real translation, or lock-screen behavior.

## Research synthesis

- [WhisperStreaming](https://github.com/ufal/whisper_streaming), [SimulStreaming](https://github.com/ufal/SimulStreaming) and [WhisperLiveKit](https://github.com/QuentinFuxa/WhisperLiveKit) motivate stable-prefix agreement, keeping right-edge uncertainty and separating recognition from presentation. AlignAtt needs model attention. Our transducer exposes hypotheses instead, so compare complete words and preserve committed positions.
- [Google long-form retranslation](https://research.google/pubs/re-translation-strategies-for-long-form-simultaneous-spoken-language-translation/) and [prefix-to-prefix translation](https://aclanthology.org/P19-1289/) motivate variable lookahead. Speech is irreversible. Keep an unfinished clause as context and do not replay a revised prefix. Trial 1.3 tests explicit span boundaries for new speech.
- [Realtime Translator](https://github.com/baijunjie/realtime-translator), [LiveSub](https://github.com/R-Dilipkumar/LiveSub-Offline-Translator) and [VoicePing](https://github.com/voiceping-ai/ios-android-offline-speech-translation) inform device-local packs, VAD, latency modes and separation of caption and audio stages. No Android, web or server code is included.
- [WhisperKit and TTSKit](https://github.com/argmaxinc/argmax-oss-swift), [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and Core ML are useful for Apple acceleration. Repeated multilingual decoding and additional voice downloads would compete with live synthesis. No assumed ANE or Metal acceleration for these ONNX exports.
- [Apple SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/) targets iOS 26+. [SFSpeechRecognizer](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition) depends on local language support. The selected models make recognition reproducible across iOS 18+ without server recognition. [Apple’s translation workflow](https://developer.apple.com/videos/play/wwdc2024/10117/) fits the iOS-only app. [Google ML Kit](https://developers.google.com/ml-kit/language/translation/ios) also supports [Vietnamese](https://developers.google.com/ml-kit/language/translation/translation-language-support) but adds another SDK and [attribution requirements](https://developers.google.com/ml-kit/language/translation/translation-terms).

## 1.2 trial — distance, long sessions and steady playback

The reported message mapped to three overload exits in 1.1. The sixth queued translation, a burst of untranslated clauses or 192 undrained speech callbacks could end the session. These limits concerned local work, even with a connected audio route. The screenshot cannot identify which queue filled.

- Source and translated text have separate ordered queues. Merge short phrases. Retire old waiting speech when new speech arrives and a queue would exceed 10 seconds, 12 entries or 2 KB. Show a nonfatal notice. Frame iOS speech callbacks in 100 ms units. Reset recognition after a gap in microphone packets. Preserve headphone and interruption protection.
- Stick to one installed voice for the session, preferring higher quality. Piper can spell unfamiliar short Latin names when no Vietnamese system voice is available. Apply the selected speed once via [AVAudioUnitTimePitch](https://developer.apple.com/documentation/avfaudio/avaudiounittimepitch/rate). Optional catch-up operates only at phrase boundaries. It enters at four waiting phrases and leaves at one. No modulation every 100 ms.
- The old thermal flag remained set until Stop. Serious heat still temporarily reduces processing. After 12 cool observations (roughly 12 seconds) reset the denoiser and restore full processing. Critical heat still stops the session.
- For screen lock, keep [playAndRecord and background audio](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playandrecord). On iOS 26 and later use [TranslationSession with installed languages](https://developer.apple.com/documentation/translation/translationsession/init(installedsource:target:)) without a SwiftUI lifetime. Test on a real phone with the intended voice installed.

### Recognition experiment

The English front end estimates the quiet floor outside speech, removes low rumble, limits boosts to 12× and keeps sample peaks below 0.89 full scale. A ramp across each block reduces steps. These choices draw on [adaptive gain control](https://webrtc.googlesource.com/src.git/%2B/d9dd939d66573926eb4c7dc9c30949fd76a1b7eb/modules/audio_processing/agc2/adaptive_digital_gain_controller.cc) principles. We use no WebRTC library. Preserve original signal alongside denoised audio to reduce [speech enhancement artifacts](https://arxiv.org/abs/2201.06685). The speech gate uses 0.42 instead of 0.49 and holds 640 ms of leading audio to recover [weak onsets](https://github.com/snakers4/silero-vad/issues/798). A fixed directional microphone would require a known phone orientation, which this app does not assume.

Windows test with [LibriSpeech excerpts](https://huggingface.co/datasets/hf-internal-testing/librispeech_asr_dummy), real sherpa-onnx 2.0.4 models and a Python reproduction of the signal processing. Used 14 clips to tune, then a separate 18 clips with 177 reference words for the table. Test clips were the first 18 examples starting at index 26 with 4–16 words. Used Normal denoising and a 430 ms pause. Scored final recognition by lowercased word edit distance with apostrophes removed. No translation or voice quality score is implied.

|Input|1.1 word errors|1.2 trial word errors|
|---|---:|---:|
|Original recordings|12 / 177|11 / 177|
|Very quiet audio (0.00075 RMS, light noise)|176 / 177|16 / 177|
|Quiet audio with simulated reflections, hum and white noise (0.004 RMS)|86 / 177|24 / 177|
|Noise only, 18 trials|0 words emitted|0 words emitted|

In the room simulation the impulse response used a direct path, two reflections at samples 290 and 505, and a 5,000-sample exponential tail. Added 60 Hz interference and Gaussian noise, each scaled by 0.23 of speech RMS. This small, controlled test does not establish a usable distance, generalize to other speakers, or measure the iPhone microphone, Bluetooth, thermal behavior or Vietnamese quality.

A separate accelerated run on this Windows host processed 1,827.75 seconds of a quiet repeated English clip with added noise. All 270 expected occurrences of one keyword were detected across 60 forced recognition window changes. Some boundary words were still split. Part of this run overlapped 192.6 seconds of generated Vietnamese audio using Piper. The run took 233.7 seconds of wall time and did not exercise Apple's translation or voice services.

## 1.3 trial — general English to Vietnamese

### Decisions

- Balanced follows up to three candidate paths with [sherpa-onnx hotwords](https://github.com/k2-fsa/sherpa-onnx/blob/v2.0.4/sherpa-onnx/csrc/utils.cc). Encode phrases with the installed word pieces. The score of 0.55 keeps hints weak. At 1.3, clear salon errors increased from one to three. Use greedy decoding for Instant or if the phone starts in Low Power Mode or serious heat. [Apple SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/) is an opt-in alternative on supported iOS 26+ devices. Its installed English transcriber gets the same hints. No parallel recognizer runs.
- Protect multiword names for services, amounts, negations and common pairs. Hold short qualifications with the preceding instruction until an endpoint or deadline. Track the last committed words through nearby insertions and deletions. Preserve proper case where supplied. Restrict the observed “penni cure” correction to phrases with other nail-care terms.
- Inspired by [retranslation research](https://research.google/pubs/re-translation-versus-streaming-for-simultaneous-translation/), Balanced can include up to 22 earlier and five following English words around a marked new span. Only speak the isolated span if the markers survive exactly once in order and its digits match. Otherwise translate the new phrase alone. After two extraction failures, skip context for 12 requests. Clear history on a packet gap, a new run or a pause over nine seconds. These checks cannot guarantee correct alignment or meaning. The app saves user hints locally and never saves the conversation.
- On iOS 26.4+ request [high fidelity](https://developer.apple.com/documentation/translation/translationsession/strategy/highfidelity) for installed resources in Balanced when there is time. Apple chooses the available model. Skip the extra work on a growing queue, under heat or Low Power Mode, or for 12 seconds after a translation takes over 850 ms. Measure actual translation latency and marker survival on a device before assuming a benefit.
- Optional [rear cardioid input](https://developer.apple.com/library/archive/qa/qa1799/) requires aiming the rear camera at the speaker. Wind adds a second high-pass filter. An early test with simulated low rumble went from 50 to 34 errors in 177 words. Stronger processing damaged some cleaner clips, so Normal stays the default. Extra attenuation of reverberation tails was also rejected.
- Optional [WeSpeaker ResNet34_LM](https://github.com/wenet-e2e/wespeaker/blob/master/docs/pretrained.md) uses 26.5 MB of weights, a transient normalized 256-value reference and approximately two-second windows. A small four-voice check gave cosine similarities 0.349–0.788 for matching voices and −0.026–0.333 for others. Reject below 0.21. Short or uncertain replies pass. This can select the wrong speaker and cannot unmix voices. [Core ML](https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html) requests CPU and Neural Engine for this model. Actual partitioning and speed require device measurements.
- Optional [five-speaker Piper model](https://huggingface.co/CakeByVPBank/piper-pgl-v4-vi_VN-version39_epoch39) uses 77.1 MB and reuses the Vietnamese lexicon. Verify the pinned download and installed bytes after adding 131 bytes of ONNX metadata. Keep one speaker per session. Apply the model card's per-speaker timing, expand unambiguous units in speech and split long neural utterances on punctuation. Adapt queued audio from 0.65 to 2.6 seconds based on synthesis startup time without holding back the first sound. This changes buffering independently of the chosen speed.

### Recognition measurements

Windows, native sherpa-onnx models and a Python reproduction of the audio stages. Same 18 general clips as the 1.2 test above. Salon set is nine requests synthesized with two English Windows voices (18 clips). Examples include a request to shorten nails without cutting the sides, a gel manicure and pedicure, and a Friday appointment at three thirty. Room and competing speech are simulations. Count word substitutions, omissions and insertions against the English reference, before any correction or translation.

|Input|1.2 word errors|1.3 Balanced trial word errors|
|---|---:|---:|
|General, clear|11 / 177|11 / 177|
|General, very quiet|16 / 177|15 / 177|
|General, simulated room|24 / 177|22 / 177|
|Noise only, 18 clips|0 words|0 words|
|Salon, clear|4 / 138|1 / 138|
|Salon, simulated room|12 / 138|10 / 138|
|Salon, competing voices|35 / 138|33 / 138|

These small sets do not establish performance in a salon. Speaker focus was off. An accelerated run processed 1,827.75 seconds of repeated English in 255 seconds, with 270/270 expected keyword detections across 60 window changes. Some boundary words still split. Vietnamese synthesis ran concurrently for part of that run and generated 824.7 seconds of speech. No Apple translation, physical iPhone microphone, AirPods, locked-screen session, thermal soak or human Vietnamese quality score was involved.

## 1.4 trial — English accuracy with a stationary or moving phone

The English default uses [NVIDIA Nemotron Speech Streaming 0.6B](https://huggingface.co/nvidia/nemotron-speech-streaming-en-0.6b) with the [sherpa-onnx 560 ms export](https://k2-fsa.github.io/sherpa/onnx/nemo/nemotron-streaming.html), four CPU threads, greedy streaming decoding and one active recognizer. The chunk size is the model input cadence. End-to-end playback takes longer. The verified download is 463,945,051 bytes, expanding to 661,919,416 bytes. We chose it on observed recognition and throughput. FastConformer remains available under Standard. Apple English uses [SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/) on supported devices. We cannot rank Apple's recognizer on this Windows system.

Accuracy first waits up to 4.5 seconds before seeking a forced cut on continuous speech and allows 14 words per clause. Endpoints, complete sentences and safe breaks can trigger earlier. Guard dates, units, negation, corrections and exceptions. Keep [high-fidelity translation](https://developer.apple.com/documentation/translation/translationsession/strategy/highfidelity) selected when installed on iOS 26.4+, including when processing falls behind. Suppress extra context work on sustained backlog. Do not change recognition, denoising or translation quality based on Low Power Mode or warmth. Keep [critical temperature protection](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.enum/critical).

The phone uses its built-in array without forcing the rear microphone. No first-speaker filter is active by default. For Nemotron Normal mode we tested a blend of 75% original signal and 25% aligned GTCRN output. With the old 35/65 blend Nemotron made 35 errors in the 177-word reflective-room trial and 66 with interfering voices. The lighter blend reduced these to 26 and 55. It cost two words on the separate 243-word noisy trial. Use the same blend across topics.

### Windows recognition checks

The new 24-clip set contains eight US and eight UK phone requests from [MINDS-14](https://huggingface.co/datasets/PolyAI/minds14) and eight general English passages from [FLEURS](https://huggingface.co/datasets/google/fleurs). Sample every eleventh entry, retaining the first eight per split with 6–15 words, no digits and at most nine seconds. Upsample 8 kHz phone audio to 16 kHz. Use the same simulated room and word error scoring as before. The other two sets reuse the 1.3 fixtures. Compare the final recognized English before text translation.

| Input | 1.3 | 1.4 |
|---|---:|---:|
| Phone and general, original | 31 / 243 | 19 / 243 |
| Phone and general, room | 75 / 243 | 34 / 243 |
| Audiobook, original | 11 / 177 | 11 / 177 |
| Audiobook, room | 22 / 177 | 26 / 177 |
| Audiobook, competing voices | 65 / 177 | 55 / 177 |
| Salon, clear | 1 / 138 | 1 / 138 |
| Salon, room | 10 / 138 | 2 / 138 |
| Salon, competing voices | 33 / 138 | 1 / 138 |

The new model was weaker on the reverberant audiobook. Synthetic mixtures do not predict a crowded room with speakers at equal volume. Parakeet Unified 560 ms and multilingual Nemotron 3.5 were also tried in a first pass. Neither beat English Nemotron on the salon room set. Running two recognizers together was not justified by this comparison. These development tests reuse clips during tuning and cannot establish translation quality, iPhone speed, maximum distance, energy use or long-session stability. The Apple language model and playback route still require a physical iPhone test.
