"""Prepare pinned VoxLock 1.2.0 and WeSpeaker assets for offline use."""
BASE = 'https://github.com/arbazsiddiqui/voxlock/releases/download/sherpa-onnx-models-v2/'
MODELS = {
    'enroll.onnx': '850ed19ec52ff80421e4746b0028647f36ffba4997ab776b5180c49bd948f41e',
    'chunk_int8.onnx': '2d1716a0df324188ec43e134ec72ba22d8ae13a7f2ce3a976a81113db844a65a',
}


def prepare(out, fetch):
    out.mkdir(parents=True, exist_ok=True)
    fetch('https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/'
          'wespeaker_en_voxceleb_resnet34_LM.onnx', out / 'speaker.onnx',
          'ce2c5db3fb2c438f1d58de35577c951bc27ea0d41ef74968de4a480a1a59e39b')
    for name, digest in MODELS.items():
        fetch(BASE + 'voxlock_' + name, out / name, digest)
