"""Pin native iOS binaries, the bundled name voice and optional test fixtures."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tarfile
import zipfile
import english_voice
import customer_voice

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
FIXTURES = BUILD / "OfflineFixtures"
VENDOR = BUILD / "vendor"
LIBRARIES = [
    ("https://github.com/k2-fsa/sherpa-onnx/releases/download/xcframework/"
     "sherpa-onnx-v2.0.4-ios-static.xcframework.zip",
     "4a4e58ea56acfb240003cb2fcf15c88117b3afbc75e779ab7fa12c7a005c8979"),
    ("https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2/"
     "onnxruntime-ios-static-xcframework-1.28.2.xcframework.zip",
     "2c2299acbb461d26d4bac4bc85985d40e7c7177ed6072703ae0846d88b0b4599"),
]


def fetch(url, dest, digest):
    if not dest.exists():
        subprocess.run(["curl", "-fsSL", "--retry", "3", "--proto", "=https",
                        "-o", str(dest), url], check=True)
    sha = hashlib.sha256()
    with dest.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            sha.update(chunk)
    if sha.hexdigest() != digest:
        raise ValueError(f"Bad checksum for {dest.name}")
    print("Verified", dest.name, flush=True)


def fixtures():
    manifest = json.loads((ROOT / "AirTranslate/OfflineAssets.json").read_text())
    for pack in manifest:
        path = pack["path"]
        dest = FIXTURES / Path(path).name
        fetch("https://github.com/k2-fsa/sherpa-onnx/releases/download/" + path, dest, pack["sha256"])
        if "transducer-en-" in path or "zipformer-vi-" in path:
            language = "en" if "transducer-en-" in path else "vi"
            with tarfile.open(dest, "r|bz2") as archive:
                for member in archive:
                    if member.name.endswith("/test_wavs/0.wav"):
                        with archive.extractfile(member) as sample:
                            (FIXTURES / f"{language}.wav").write_bytes(sample.read())
                        break
                else:
                    raise ValueError(f"Missing speech sample in {dest.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--fixtures", action="store_true")
    FIXTURES.mkdir(parents=True, exist_ok=True)
    if parser.parse_args().fixtures:
        fixtures()
    else:
        VENDOR.mkdir(parents=True, exist_ok=True)
        customer_voice.prepare(BUILD / "SpeakerV2", fetch)
        english_voice.prepare(VENDOR / "names", BUILD / "NameVoice", fetch)
        for url, digest in LIBRARIES:
            dest = VENDOR / Path(url).name
            fetch(url, dest, digest)
            with zipfile.ZipFile(dest) as z:
                z.extractall(VENDOR)
