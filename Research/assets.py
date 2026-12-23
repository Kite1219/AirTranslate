"""Rebuild the voice experiment from checked downloads, without Xcode."""
import hashlib
import json
from pathlib import Path
import shutil
import sys
import tarfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Checks"))
from prepare import BUILD, english_voice, fetch

LAB = BUILD / "voice-lab"
CACHE = LAB / "cache"
EN = LAB / "NameVoice"
BASE = "https://github.com/k2-fsa/sherpa-onnx/releases/download/"


def verified(path, expected):
    with path.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
            raise ValueError(f"Wrong checksum for {path.name}")


def install(manifest, folder, prefix):
    folder.mkdir(exist_ok=True)
    for pack in json.loads((ROOT / "AirTranslate" / manifest).read_text("utf8")):
        if not pack["path"].startswith(prefix):
            continue
        archive = CACHE / Path(pack["path"]).name
        fetch(BASE + pack["path"], archive, pack["sha256"])
        files = {entry["member"]: entry for entry in pack["files"]}
        if "" in files:
            shutil.copyfile(archive, folder / files[""]["name"])
        else:
            with tarfile.open(archive, "r|bz2") as tar:
                for item in tar:
                    entry = files.get(Path(item.name).name)
                    if item.isfile() and entry and item.size == entry["bytes"]:
                        with tar.extractfile(item) as src, (folder / entry["name"]).open("wb") as dst:
                            shutil.copyfileobj(src, dst)
        for entry in files.values():
            verified(folder / entry["name"], entry["sha256"])


def prepare(rank=False, recognize=False):
    CACHE.mkdir(parents=True, exist_ok=True)
    english_voice.prepare(BUILD / "vendor" / "names", EN, fetch)
    install("OfflineAssets.json", LAB / "vi", "tts-models/")
    # Match ExtraAssets.swift, including the 131 bytes of ONNX metadata.
    raw = CACHE / "cake.onnx"
    fetch("https://huggingface.co/CakeByVPBank/piper-pgl-v4-vi_VN-version39_epoch39/"
          "resolve/8ea50134bea762f6a1faac671e1a33c41871289c/vi_VN-csa-voice-piper-v3-medium.onnx",
          raw, "99424831c88afec929eba3aef83a1b3d92f261b0bdc771bc2458f7f1ba63b6d2")
    model = LAB / "regional.onnx"
    shutil.copyfile(raw, model)
    with model.open("ab") as stream:
        for key, value in [("model_type", "vits"), ("comment", "piper"), ("language", "Vietnamese"),
                           ("voice", "vi"), ("has_espeak", "1"), ("n_speakers", "5"), ("sample_rate", "22050")]:
            entry = bytes([10, len(key)]) + key.encode() + bytes([18, len(value)]) + value.encode()
            stream.write(bytes([114, len(entry)]) + entry)
    verified(model, "9f9a5e43541c9504bb15eda2c74986618cb19885a661e6cb306de4b3e9da21c2")
    if rank:
        fetch(BASE + "speaker-recongition-models/wespeaker_en_voxceleb_resnet34_LM.onnx",
              CACHE / "speaker.onnx", "ce2c5db3fb2c438f1d58de35577c951bc27ea0d41ef74968de4a480a1a59e39b")
        fetch(BASE + "tts-models/lexicon-en-us.txt", CACHE / "lexicon-en-us.txt",
              "8b67ae549a465eee78f92ecb74644ad90c3c58ce65f19c68baf85878a10ef73a")
    if recognize:
        install("EnglishAssets.json", LAB / "asr", "asr-models/")
