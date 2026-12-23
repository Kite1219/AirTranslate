"""Compare 904 synthetic voices. Save scalar measurements only."""
import csv
import numpy as np
import sherpa_onnx as s

from assets import CACHE, LAB, prepare
from voices import VOICES, generate, synthesizers


def measure(x, extractor):
    audio = np.interp(np.arange(0, len(x), 22050 / 16000), np.arange(len(x)), x).astype(np.float32)
    stream = extractor.create_stream()
    stream.accept_waveform(16000, audio)
    stream.input_finished()
    vector = np.asarray(extractor.compute(stream))
    vector /= np.linalg.norm(vector)
    pitch = []
    for i in range(0, len(audio) - 720, 300):
        frame = audio[i:i + 720]
        frame = frame - frame.mean()
        if np.mean(frame * frame) < 0.00015:
            continue
        corr = np.correlate(frame, frame, "full")[len(frame) - 1:]
        lag = int(corr[46:205].argmax() + 46)
        if corr[lag] / corr[0] > 0.4:
            pitch.append(16000 / lag)
    return (round(float(np.median(pitch) if pitch else 0), 2),
            round(float(np.sqrt(np.mean(audio * audio))), 5), round(len(audio) / 16000, 3), vector)


def score(reference, candidate):
    pitch, rms, _, vector = reference
    f, level, seconds, other = candidate
    if not (110 <= f <= 290 and 0.04 <= level <= 0.19 and 1.25 <= seconds <= 2.65):
        return ""
    result = (np.dot(vector, other) - 0.57 * abs(np.log(f / pitch))
              - 0.1 * abs(np.log(level / rms)) - 0.1 * abs(np.log(seconds / 1.95)))
    return round(float(result), 3)


def export(folder, targets, candidates):
    with (folder / "references.csv").open("w", newline="", encoding="utf8") as file:
        writer = csv.writer(file, lineterminator="\n")
        writer.writerow(["voice", "pitch_hz", "rms", "seconds"])
        for name, target in zip(VOICES, targets, strict=True):
            writer.writerow([name, *target[:3]])
    with (folder / "scores.csv").open("w", newline="", encoding="utf8") as file:
        writer = csv.writer(file, lineterminator="\n")
        writer.writerow(["english_id", "pitch_hz", "rms", "seconds", *VOICES])
        for sid, candidate in candidates:
            writer.writerow([sid, *candidate[:3], *(score(target, candidate) for target in targets)])


if __name__ == "__main__":
    prepare(rank=True)
    extractor = s.SpeakerEmbeddingExtractor(s.SpeakerEmbeddingExtractorConfig(
        model=str(CACHE / "speaker.onnx"), num_threads=2))
    vi, en = synthesizers(rank=True)
    targets = [measure(generate(vi[i == 5], i % 5, "chào bạn tôi muốn đặt một cuộc hẹn vào thứ hai tuần sau",
                                1 / 1.2 if 1 <= i <= 3 else 1), extractor) for i in range(6)]

    def candidates():
        if en.num_speakers != 904:
            raise ValueError("Expected the pinned LibriTTS-R export")
        for index in range(904):
            sid = index * 83 % 904
            if index % 50 == 0:
                print(index, "of 904", flush=True)
            yield sid, measure(generate(en, sid, "starbucks and amazon in seattle"), extractor)

    export(LAB, targets, candidates())
