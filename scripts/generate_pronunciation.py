import re
import struct
import sys
from pathlib import Path


phones = dict(zip(
    'AA AE AH AO AW AY B CH D DH EH ER EY F G HH IH IY JH K L M N NG OW OY P R S SH T TH UH UW V W Y Z ZH'.split(),
    'ɑ æ ʌ ɔ aʊ aɪ b tʃ d ð ɛ ɝ eɪ f ɡ h ɪ i dʒ k l m n ŋ oʊ ɔɪ p ɹ s ʃ t θ ʊ u v w j z ʒ'.split(),
    strict=True,
))
weak = {'AH0': 'ə', 'ER0': 'ɚ'}
onsets = set('bl pɹ pl tɹ dɹ kɹ kl ɡɹ ɡl fɹ fl θɹ ʃɹ sp st sk sm sn sl sw tw kw dw ɡw spl spɹ stɹ skɹ skw bɹ'.split())


def ipa(sequence):
    parts = []
    consonants = []
    stressed = sum(p[-1].isdigit() for p in sequence) > 1
    for phone in sequence:
        if not phone[-1].isdigit():
            consonants.append(phones[phone])
            continue
        if parts:
            while len(consonants) > 1 and ''.join(consonants) not in onsets:
                parts.append(consonants.pop(0))
            if consonants == ['ŋ']:
                parts.append(consonants.pop())
        if stressed and phone[-1] != '0':
            parts.append('ˈ' if phone[-1] == '1' else 'ˌ')
        parts.extend(consonants)
        consonants.clear()
        parts.append(weak.get(phone, phones[phone[:-1]]))
    return '/' + ''.join(parts + consonants) + '/'


def write_table(name, entries):
    destination = Path('assets/pronunciation') / (name + '.bin')
    destination.parent.mkdir(parents=True, exist_ok=True)
    offsets = bytearray()
    records = bytearray()
    index_bytes = (len(entries) + 1) * 4
    for key, pronunciation in sorted(entries.items()):
        offsets.extend(struct.pack('<I', index_bytes + len(records)))
        records.extend(f'{key}\0{pronunciation}'.encode('utf-8'))
    offsets.extend(struct.pack('<I', index_bytes + len(records)))
    destination.write_bytes(offsets + records)
    print(name, len(entries))


def main(unihan, cmu):
    mandarin = {}
    for line in Path(unihan).read_text(encoding='utf-8').splitlines():
        if '\tkMandarin\t' not in line:
            continue
        code, _, readings = line.split('\t')
        mandarin[chr(int(code[2:], 16))] = readings.split()[0]
    english = {}
    for line in Path(cmu).read_text(encoding='utf-8').splitlines():
        word, *sequence = line.partition('#')[0].split()
        if re.fullmatch("[a-z]+(?:'[a-z]+)*", word):
            english.setdefault(word, ipa(sequence))
    write_table('mandarin', mandarin)
    write_table('english', english)


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(
            '用法：python3 scripts/generate_pronunciation.py Unihan_Readings.txt cmudict.dict\n'
            '需要 Python 3.10 以上，在仓库根目录运行，输出到 assets/pronunciation。\n'
            '数据来源：Unicode 17.0 Unihan 的 kMandarin，CMU 发音词典。'
        )
    main(*sys.argv[1:])
