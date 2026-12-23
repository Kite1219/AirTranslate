"""Generate synthetic Vietnamese listening pairs and optional English ASR checks."""
import argparse
import re
import string

import numpy as np
import sherpa_onnx as s

from assets import CACHE, EN, LAB, prepare

# Order matches VietnameseSpeaker.id, with VAIS last.
VOICES = ("Ngoc-Lan", "Minh-Anh", "Quang-Huy", "Thu-Ha", "Yen-Nhi", "VAIS")
PARTNERS = (560, 355, 508, 150, 656, 283)
SENTENCES = [
    [(False, "Tôi sẽ gặp bạn ở"), (True, "Starbucks"), (False, "vào lúc ba giờ chiều.")],
    [(True, "Jennifer"), (False, "đã thanh toán bằng"), (True, "Venmo.")],
    [(False, "Tôi đã mua"), (True, "iPhone Pro Max"), (False, "trên"), (True, "Amazon.")],
    [(True, "UPS"), (False, "sẽ giao hàng vào thứ sáu.")],
]
LETTERS = dict(zip(string.ascii_lowercase, [
    "a", "bê", "xê", "dê", "e", "ép", "giê", "hát", "i", "giây", "ca", "lờ", "mờ",
    "nờ", "ô", "pê", "quy", "rờ", "ét", "tê", "u", "vê", "vê kép", "ích", "i dài", "dét"
], strict=True))


def synthesizers(rank=False):
    def tts(model, tokens, lexicon, rules=""):
        config = s.OfflineTtsVitsModelConfig(model=str(model), tokens=str(tokens), lexicon=str(lexicon))
        return s.OfflineTts(s.OfflineTtsConfig(model=s.OfflineTtsModelConfig(vits=config, num_threads=2),
                                              rule_fsts=str(rules), max_num_sentences=1))
    folder = LAB / "vi"
    vi = [tts(path, folder / "voice-tokens.txt", folder / "lexicon-vi.txt", folder / "vietnamese_tn.fst")
          for path in (LAB / "regional.onnx", folder / "voice.onnx")]
    en = tts(EN / "en_US-libritts_r-medium.onnx", EN / "tokens.txt",
             CACHE / "lexicon-en-us.txt" if rank else EN / "names.txt")
    return vi, en


def generate(model, speaker, text, speed=1):
    cfg = s.GenerationConfig()
    cfg.sid, cfg.speed, cfg.silence_scale = speaker, speed, 0.2
    result = model.generate(text.lower(), cfg)
    x = np.asarray(result.samples, dtype=np.float32)
    if result.sample_rate != 22050 or len(x) < 50 or not np.isfinite(x).all() or max(abs(x)) < 0.002:
        raise ValueError(f"Invalid audio for {text}")
    return x


def resample(x, rate):
    positions = np.arange(round(len(x) * rate / 22050)) * 22050 / rate
    return np.interp(positions, np.arange(len(x)), x).astype(np.float32)


def pronounce(text, vocabulary):
    def expand(match):
        word = match[0]
        if word not in vocabulary and len(word) <= 12 and all(c in LETTERS for c in word):
            return " ".join(LETTERS[c] for c in word)
        return word
    return re.sub(r"[^\W\d_]+", expand, text.lower())


def preview(vi, en, index, enabled, vocabulary):
    # Boundaries are fixed to isolate the pronunciation difference.
    audio = []
    for sentence in SENTENCES:
        if not enabled:
            sentence = [(False, " ".join(text for _, text in sentence))]
        level, pause = 0.085, 0
        for english, text in sentence:
            if english:
                words = " ".join(re.findall("[a-z]+", text.replace("UPS", "U P S").lower()))
                x = generate(en, PARTNERS[index], words)
            else:
                x = generate(vi[index == 5], index % 5, pronounce(text, vocabulary),
                             1 / 1.2 if 1 <= index <= 3 else 1)
            clip = resample(x, 24000)
            if enabled:
                heard = np.flatnonzero(np.abs(clip) > 0.002)
                clip = clip[max(0, heard[0] - 432):heard[-1] + 481].copy()
                rms = np.sqrt(np.mean(clip * clip))
                if english:
                    clip *= min(0.96 / np.max(np.abs(clip)), max(0.5, min(1.35, level / rms)))
                else:
                    level = rms
                fade = min(144, len(clip) // 2)
                clip[:fade] *= np.arange(fade) / fade
                clip[-fade:] *= np.arange(fade)[::-1] / fade
            audio.extend([np.zeros(pause, dtype=np.float32), clip])
            pause = 3960 if text[-1] in ".?!" else 2160 if text[-1] in ",:;" else 360
        audio.append(np.zeros(6000, dtype=np.float32))
    return np.concatenate(audio)


def recognize(en):
    folder = LAB / "asr"
    model = s.OnlineRecognizer.from_transducer(
        encoder=str(folder / "en-encoder.onnx"), decoder=str(folder / "en-decoder.onnx"),
        joiner=str(folder / "en-joiner.onnx"), tokens=str(folder / "en-tokens.txt"), num_threads=4)
    with (LAB / "recognition.txt").open("w", encoding="utf8") as log:
        for voice, sid in zip(VOICES, PARTNERS, strict=True):
            for phrase in ["you can pay with venmo or paypal at starbucks",
                           "jennifer ordered an iphone from amazon",
                           "u p s will deliver it to walmart on friday"]:
                audio = resample(generate(en, sid, phrase), 16000)
                stream = model.create_stream()
                stream.accept_waveform(16000, np.pad(audio, (4000, 16000)))
                stream.input_finished()
                while model.is_ready(stream):
                    model.decode_stream(stream)
                print(voice, phrase, "->", model.get_result(stream), file=log)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--recognize", action="store_true", help="Also run the English-only speech check")
    args = parser.parse_args()
    prepare(recognize=args.recognize)
    vi, en = synthesizers()
    vocabulary = {row.split(" ")[0] for row in (LAB / "vi/lexicon-vi.txt").read_text("utf8").splitlines()}
    output = LAB / "samples"
    output.mkdir(exist_ok=True)
    for index, name in enumerate(VOICES):
        for enabled in (True, False):
            samples = preview(vi, en, index, enabled, vocabulary)
            path = output / f"{name}-{'on' if enabled else 'off'}.wav"
            if np.max(np.abs(samples)) > 1.0001:
                raise ValueError(f"Clipping in {path}")
            s.write_wave(str(path), samples, 24000)
            print(path.name, round(len(samples) / 24000, 2), "seconds", flush=True)
    if args.recognize:
        recognize(en)
