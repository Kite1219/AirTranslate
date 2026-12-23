# Offline interpretation decisions

Research and local model trials, December 2026. The priority is listening to one English speaker through an iPhone and hearing Vietnamese in headphones. We need overlapping capture, recognition, translation and playback. A translation may trail the speaker because later words can change the meaning of earlier ones.

## Chosen pipeline

|Stage|Implementation and source|Size and scheduling|
|---|---|---|
|Audio|[AVAudioSession A2DP](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/allowbluetootha2dp), preferred built-in mic, verified input and output, private route required|16 kHz mono offline, 512 samples per packet (32 ms). The existing network path stays at 24 kHz.|
|Cleanup|[GTCRN](https://github.com/Xiaobin-Rong/gtcrn/tree/main/stream) and [Silero](https://github.com/snakers4/silero-vad) via [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/tree/v2.0.4), CPU ONNX Runtime 1.28.2|0.54 + 0.64 MB. Streaming denoiser, speech gate with pre-roll and a short silence tail.|
|English recognition|[NVIDIA FastConformer streaming transducer](https://huggingface.co/nvidia/stt_en_fastconformer_hybrid_large_streaming_multi) INT8, 480 ms lookahead, greedy partial decoding|137 MB of weights and vocabulary, two threads.|
|Vietnamese recognition|[hynt Zipformer 30M RNNT](https://huggingface.co/hynt/Zipformer-30M-RNNT-6000h) INT8, short overlapping recognition windows|33.9 MB. Load only the recognizer for the current direction. Personal, noncommercial use. Review the upstream terms before distributing or commercializing models.|
|Stable clauses|Two consecutive partial hypotheses, trailing word held back, earlier commits immutable. Punctuation, conjunctions, pauses, age and length bound the wait.|Small in-memory state. No unbounded conversation history.|
|Text translation|[Apple TranslationSession](https://developer.apple.com/documentation/translation/translationsession) in its SwiftUI task, explicit source and target, [installed language pair check](https://developer.apple.com/documentation/translation/languageavailability/status) before starting.|System-managed size and memory vary. Prepare during setup with user approval. Check both directions. No cloud fallback.|
|Speech|[VAIS-1000 medium Piper/VITS](https://huggingface.co/rhasspy/piper-voices/blob/main/vi/vi_VN/vais1000/medium/MODEL_CARD) INT8 with [Vietnamese lexicon and normalization FST](https://k2-fsa.github.io/sherpa/onnx/tts/pretrained_models/vits.html). Installed Apple voices for English and Vietnamese backup.|18.6 MB model plus 3.38 MB lexicon, tokens and rules. Generate short phrases off the main thread and play through one private audio graph.|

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
- [Google long-form retranslation](https://research.google/pubs/re-translation-strategies-for-long-form-simultaneous-spoken-language-translation/) and [prefix-to-prefix translation](https://aclanthology.org/P19-1289/) motivate variable lookahead. Speech is irreversible. Keep an unfinished clause as context and do not replay a revised prefix. Apple exposes no general translation prompt. Avoid prepending a previous spoken sentence and guessing where to cut the target.
- [Realtime Translator](https://github.com/baijunjie/realtime-translator), [LiveSub](https://github.com/R-Dilipkumar/LiveSub-Offline-Translator) and [VoicePing](https://github.com/voiceping-ai/ios-android-offline-speech-translation) inform device-local packs, VAD, latency modes and separation of caption and audio stages. No Android, web or server code is included.
- [WhisperKit and TTSKit](https://github.com/argmaxinc/argmax-oss-swift), [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and Core ML are useful for Apple acceleration. Repeated multilingual decoding and additional voice downloads would compete with live synthesis. No assumed ANE or Metal acceleration for these ONNX exports.
- [Apple SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/) targets iOS 26+. [SFSpeechRecognizer](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition) depends on local language support. The selected models make recognition reproducible across iOS 18+ without server recognition. [Apple’s translation workflow](https://developer.apple.com/videos/play/wwdc2024/10117/) fits the iOS-only app. [Google ML Kit](https://developers.google.com/ml-kit/language/translation/ios) also supports [Vietnamese](https://developers.google.com/ml-kit/language/translation/translation-language-support) but adds another SDK and [attribution requirements](https://developers.google.com/ml-kit/language/translation/translation-terms).

## App-specific controls

Measure spoken backlog in seconds as well as clause count. Coalesce pending short clauses, smooth pitch-preserving rate changes and cap acceleration at 1.25×. Bound input, pending text and output. Surface overload instead of silently playing stale audio or claiming lossless interpretation at arbitrary speeds. Reduce optional denoising and repeated decoding during heat stress. Stop on unsafe routes, interruptions, severe resource pressure or loss of an essential model. Discard late callbacks from stopped sessions.
