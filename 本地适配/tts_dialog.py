"""把带角色标签的对话脚本合成为「一个音频 + 逐句字幕」。

区别于 tts_make.py：
- 按行识别说话人，W 用女声、M 用男声、Q 用旁白音色（无标签的短文用旁白）
- 每个说话人的每一行单独合成，再按实际时长首尾相接拼成一个 mp3
- 字幕保留 "7. M: ..." 这样的题号与角色标签，但与朗读文本分离（标签不会被念出来）

输入格式（每行一句或一段，可带题号）：
    7. M: This camera looks nice.
    W: It was 700 dollars last week.
    Q: How much is the camera now?

用法：
    python tts_dialog.py --text-file in.txt --out-media out.mp3 --out-srt out.srt \
        --rate=-10% --voice-w en-US-AriaNeural --voice-m en-US-GuyNeural --voice-q en-US-JennyNeural
"""
import argparse
import asyncio
import io
import re
import sys

import edge_tts

SENT_RE = re.compile(r'[^.!?]*[.!?]+["”’\')]*|[^.!?]+$')
LINE_RE = re.compile(r'^(?:(\d+)\.\s*)?(?:(W|M|Q)\s*[:：]\s*)?(.*)$')

# ---------- mp3 时长 ----------
BITRATES_V1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]
BITRATES_V2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0]
RATES_V1 = [44100, 48000, 32000, 0]
RATES_V2 = [22050, 24000, 16000, 0]
RATES_V25 = [11025, 12000, 8000, 0]


def _skip_id3(data):
    if len(data) > 10 and data[:3] == b'ID3':
        size = ((data[6] & 0x7F) << 21) | ((data[7] & 0x7F) << 14) | \
               ((data[8] & 0x7F) << 7) | (data[9] & 0x7F)
        return 10 + size
    return 0


def mp3_duration(data):
    """按 MPEG 帧计算时长（秒）。解析失败则返回 0。"""
    pos = _skip_id3(data)
    n = len(data)
    total = 0.0
    frames = 0
    while pos + 4 <= n:
        if data[pos] != 0xFF or (data[pos + 1] & 0xE0) != 0xE0:
            pos += 1
            continue
        h = data[pos:pos + 4]
        ver_bits = (h[1] >> 3) & 0x03      # 0=2.5, 1=保留, 2=MPEG2, 3=MPEG1
        layer_bits = (h[1] >> 1) & 0x03
        if ver_bits == 1 or layer_bits == 0:
            pos += 1
            continue
        br_idx = (h[2] >> 4) & 0x0F
        sr_idx = (h[2] >> 2) & 0x03
        padding = (h[2] >> 1) & 0x01
        if br_idx == 0 or br_idx == 15 or sr_idx == 3:
            pos += 1
            continue
        mpeg1 = (ver_bits == 3)
        bitrate = (BITRATES_V1 if mpeg1 else BITRATES_V2)[br_idx] * 1000
        if mpeg1:
            samplerate = RATES_V1[sr_idx]
            spf = 1152
        elif ver_bits == 2:
            samplerate = RATES_V2[sr_idx]
            spf = 576
        else:
            samplerate = RATES_V25[sr_idx]
            spf = 576
        if layer_bits == 3:      # Layer I
            frame_len = (12 * bitrate // samplerate + padding) * 4
            spf = 384
        elif layer_bits == 2:    # Layer II
            frame_len = 144 * bitrate // samplerate + padding
        else:                    # Layer III
            frame_len = (144 if mpeg1 else 72) * bitrate // samplerate + padding
        if frame_len <= 0:
            pos += 1
            continue
        total += spf / samplerate
        frames += 1
        pos += frame_len
    return total if frames else 0.0


# ---------- 文本 ----------
def split_sentences(text):
    text = re.sub(r'\s+', ' ', text.strip())
    out = []
    for m in SENT_RE.finditer(text):
        s = m.group(0).strip()
        if s:
            out.append(s)
    return out


def parse_lines(raw):
    turns = []
    for ln in raw.splitlines():
        line = ln.strip()
        if not line:
            continue
        m = LINE_RE.match(line)
        number = m.group(1)
        speaker = m.group(2)
        body = m.group(3).strip()
        if not body:
            continue
        turns.append({'number': number, 'speaker': speaker, 'text': body})
    return turns


async def synth(text, voice, rate):
    communicate = edge_tts.Communicate(text, voice, rate=rate)
    audio = bytearray()
    sents = []
    async for chunk in communicate.stream():
        if chunk['type'] == 'audio':
            audio.extend(chunk['data'])
        elif chunk['type'] == 'SentenceBoundary':
            sents.append(chunk)
    return bytes(audio), sents


def fmt_ts(seconds):
    seconds = max(0.0, seconds)
    ms = int(round(seconds * 1000))
    h, ms = divmod(ms, 3600000)
    m, ms = divmod(ms, 60000)
    s, ms = divmod(ms, 1000)
    return f"{h:02d}:{m:02d}:{s:02d},{ms:03d}"


async def run(args):
    with io.open(args.text_file, encoding='utf-8-sig') as f:
        raw = f.read()

    turns = parse_lines(raw)
    if not turns:
        print('文本为空。', file=sys.stderr)
        return 2

    voice_of = {
        'W': args.voice_w,
        'M': args.voice_m,
        'Q': args.voice_q,
        None: args.voice_n,
    }

    audio_parts = []
    cues = []            # (start, end, text)
    cursor = 0.0
    last_number = object()

    for t in turns:
        voice = voice_of.get(t['speaker'], args.voice_n)
        text = t['text']
        sentences = split_sentences(text)
        if not sentences:
            continue
        speak = ' '.join(sentences)
        data, sents = await synth(speak, voice, args.rate)
        if not data:
            print(f"合成失败：{text[:40]}", file=sys.stderr)
            return 4

        seg_dur = mp3_duration(data)
        if seg_dur <= 0:
            seg_dur = max(1.0, len(speak) / 13.0)

        prefix = ''
        if t['number'] and t['number'] != last_number:
            prefix = t['number'] + '. '
        if t['speaker']:
            prefix += t['speaker'] + ': '
        last_number = t['number']

        # 服务端逐句边界（相对本段）；句数与本地切分一致才用，否则按字符比例分配
        bounds = []
        if sents:
            for b in sents:
                s = re.sub(r'\s+', ' ', (b.get('text') or '')).strip()
                s = re.sub(r'["“”]', '', s).strip()
                if s:
                    bounds.append((b['offset'] / 1e7, (b['offset'] + b['duration']) / 1e7))
        if bounds and len(bounds) == len(sentences):
            for i, (a, b) in enumerate(bounds):
                head = prefix if i == 0 else (t['speaker'] + ': ' if t['speaker'] else '')
                cues.append((cursor + a, cursor + b, head + sentences[i]))
        else:
            cues.extend(_proportional(sentences, cursor, seg_dur, prefix, t['speaker']))

        audio_parts.append(data)
        cursor += seg_dur

    # 收尾：修正重叠
    fixed = []
    for i, (a, b, s) in enumerate(cues):
        if i + 1 < len(cues):
            b = min(b, cues[i + 1][0])
        if b <= a:
            b = a + 0.5
        fixed.append((a, b, s))
    if fixed:
        a, b, s = fixed[-1]
        fixed[-1] = (a, max(b, a + 1.5), s)

    with open(args.out_media, 'wb') as f:
        f.write(b''.join(audio_parts))

    lines = []
    for i, (a, b, s) in enumerate(fixed, 1):
        lines.append(str(i))
        lines.append(f"{fmt_ts(a)} --> {fmt_ts(b)}")
        lines.append(s)
        lines.append('')
    with io.open(args.out_srt, 'w', encoding='utf-8', newline='\n') as f:
        f.write('\n'.join(lines))

    print(f'OK turns={len(turns)} cues={len(fixed)} duration={cursor:.1f}s '
          f'audio_bytes={sum(len(x) for x in audio_parts)}')
    return 0


def _proportional(sentences, start, dur, prefix, speaker):
    total_chars = sum(len(s) for s in sentences) or 1
    out = []
    t = start
    for i, s in enumerate(sentences):
        d = dur * len(s) / total_chars
        head = prefix if i == 0 else (speaker + ': ' if speaker else '')
        out.append((t, t + d, head + s))
        t += d
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--text-file', required=True)
    ap.add_argument('--out-media', required=True)
    ap.add_argument('--out-srt', required=True)
    ap.add_argument('--rate', default='-10%')
    ap.add_argument('--voice-w', default='en-US-AriaNeural')
    ap.add_argument('--voice-m', default='en-US-GuyNeural')
    ap.add_argument('--voice-q', default='en-US-JennyNeural')
    ap.add_argument('--voice-n', default='en-US-AriaNeural')
    args = ap.parse_args()
    sys.exit(asyncio.run(run(args)))


if __name__ == '__main__':
    main()
