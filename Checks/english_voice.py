"""Prepare a pinned, offline English companion voice and pronunciation table."""
import hashlib
import shutil
import tarfile
from pathlib import Path

ARCHIVE = 'vits-piper-en_US-libritts_r-medium.tar.bz2'
REV = '74790861f652b15e4ac49015a90074ad62a27690'
CMU = 'https://raw.githubusercontent.com/cmusphinx/cmudict/' + REV + '/'
ASSETS = [
    ('https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/' + ARCHIVE,
     ARCHIVE, '10dc268f3e371696d721486123e2705a9fc1faa113491979fde4d88dba1f1b1c'),
    (CMU + 'cmudict.dict', 'cmudict.dict', '81917843c7f44ce2b094ac63873c2c7a4cf802040792c455ba3ca406891c3d22'),
    (CMU + 'LICENSE', 'CMU-LICENSE.txt', 'bd4ce8e44170a5f9f481310ca85c51de3c4f851a65e679b40e603b143bd3542a')
]

# ARPAbet to the US English phonemes in this Piper model.
PHONES = dict(zip(
    'AA AE AH AO AW AY B CH D DH EH ER EY F G HH IH IY JH K L M N NG OW OY P R S SH T TH UH UW V W Y Z ZH'.split(),
    'ɑː æ ʌ ɔː aʊ aɪ b tʃ d ð ɛ ɜː eɪ f ɡ h ɪ iː dʒ k l m n ŋ oʊ ɔɪ p ɹ s ʃ t θ ʊ uː v w j z ʒ'.split()
))
EXCEPTIONS = {
    'a':'ˈeɪ', 'er':'ˈɜːɹ', 'z':'zˈiː', 'venmo':'vˈɛnmoʊ', 'uber':'ˈuːbɚ',
    'zelle':'zˈɛl', 'paypal':'pˈeɪpˌæl', 'starbucks':'stˈɑːɹbʌks',
    'doordash':'dˈɔːɹdæʃ', 'grubhub':'ɡɹˈʌbhʌb', 'walmart':'wˈɔːlmɑːɹt',
    'walgreens':'wˈɔːlɡɹiːnz', 'airpods':'ˈɛɹpɑːdz', 'ipad':'ˈaɪpæd',
    'iphone':'ˈaɪfoʊn', 'icloud':'ˈaɪklaʊd', 'imessage':'ˈaɪmɛsɪdʒ',
    'macbook':'mˈækbʊk', 'airbnb':'ˈɛɹbiːɛnbˈiː', 'fedex':'fˈɛdɛks',
    'youtube':'jˈuːtuːb', 'tiktok':'tˈɪktɑːk', 'whatsapp':'wˈʌtsæp',
    'instagram':'ˈɪnstəɡɹæm', 'wifi':'wˈaɪfaɪ', 'bluetooth':'blˈuːtuːθ',
    'lyft':'lˈɪft', 'yelp':'jˈɛlp', 'gel':'dʒˈɛl', 'shellac':'ʃəlˈæk',
    'pedicure':'pˈɛdɪkjʊɹ', 'polish':'pˈɑːlɪʃ', 'sephora':'səfˈɔːɹə',
    'chatgpt':'tʃˈætdʒiːpiːtˈiː', 'amazon':'ˈæməzˌɑːn', 'google':'ɡˈuːɡəl',
    'netflix':'nˈɛtflɪks', 'costco':'kˈɔstkoʊ', 'waze':'wˈeɪz',
    'nvidia':'ɛnvˈɪdiə', 'xfinity':'ɛksfˈɪnəti', 'whole':'hˈoʊl',
    'ulta':'ˈʌltə', 'airtag':'ˈɛɹtæɡ', 'airdrop':'ˈɛɹdɹɑːp', 'siri':'sˈɪɹi',
    'samsung':'sˈæmsʌŋ', 'safeway':'sˈeɪfweɪ', 'instacart':'ˈɪnstəkɑːɹt',
    'linkedin':'lˈɪŋktɪn', 'snapchat':'snˈæptʃæt', 'wechat':'wˈiːtʃæt'
}

def ipa(raw):
    stress = 'ˈ' if raw.endswith('1') else 'ˌ' if raw.endswith('2') else ''
    if raw == 'AH0':
        return 'ə'
    if raw.startswith('ER'):
        return stress + 'ɚ'
    return stress + PHONES[raw.rstrip('012')]

def prepare(cache: Path, out: Path, fetch):
    cache.mkdir(parents=True, exist_ok=True)
    out.mkdir(parents=True, exist_ok=True)
    for url, name, sha in ASSETS:
        fetch(url, cache / name, sha)
    with tarfile.open(cache / ARCHIVE, 'r|bz2') as bundle:
        for member in bundle:
            name = member.name.rsplit('/',1)[-1]
            if member.isfile() and name in ('en_US-libritts_r-medium.onnx','tokens.txt'):
                with bundle.extractfile(member) as src, (out / name).open('wb') as dest:
                    shutil.copyfileobj(src, dest)
    tokens = {line.split(' ')[0] for line in (out / 'tokens.txt').read_text('utf8').splitlines()}
    lex = {}
    for line in (cache / 'cmudict.dict').read_text('utf8').splitlines():
        word, *phones = line.partition('#')[0].split()
        if word.isascii() and word.isalpha() and phones:
            lex[word] = ''.join(ipa(p) for p in phones)
    lex.update(EXCEPTIONS)
    assert len(lex) > 110000 and set(''.join(lex.values())) <= tokens
    data = ''.join(word + ' || ' + ' '.join(lex[word]) + '\n' for word in sorted(lex))
    (out / 'names.txt').write_bytes(data.encode('utf8'))
    shutil.copyfile(cache / 'CMU-LICENSE.txt', out / 'CMU-LICENSE.txt')
    print('English name pronunciations',len(lex),'SHA256',hashlib.sha256(data.encode('utf8')).hexdigest())
