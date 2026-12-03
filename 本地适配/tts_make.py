"""把一段英文文本用 edge-tts 合成为「一个音频 + 逐句字幕」。

- 音频：整篇一次合成，语气连贯，听感比分句拼接自然
- 字幕：按句切分，每句一条 cue，时间轴取自 edge-tts 的 WordBoundary 事件
  （拿不到足够边界时，退化为按字符数比例分配时长）
- 输出：<out-media>.mp3 + <out-srt>.srt（UTF-8，无 BOM）

用法见 文本转素材.ps1，一般不用直接调用。
"""
import argparse
import asyncio
import io
import re
import sys

import edge_tts

SENT_RE = re.compile(r'[^.!?]*[.!?]+["”’\')]*|[^.!?]+$')
WORD_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9'’\-]*")


def split_sentences(text):
    text = re.sub(r'\s+', ' ', text.strip())
    out = []
    for m in SENT_RE.finditer(text):
        s = m.group(0).strip()
        if s:
            out.append(s)
    return out


def fmt_ts(seconds):
    if seconds < 0:
        seconds = 0
    ms = int(round(seconds * 1000))
    h, ms = divmod(ms, 3600000)
    m, ms = divmod(ms, 60000)
    s, ms = divmod(ms, 1000)
    return f"{h:02d}:{m:02d}:{s:02d},{ms:03d}"


def build_srt(sentences, sent_bounds, word_bounds, total_seconds):
    """返回 srt 文本。

    优先用服务端返回的 SentenceBoundary（每句一条，时间轴最准）；
    拿不到就退到 WordBoundary 按词数分组；再不行按字符比例分配。
    """
    cues = []

    if sent_bounds:
        # 服务端逐句边界最可信：用它自己的句文本和时间
        for b in sent_bounds:
            s = re.sub(r'\s+', ' ', (b.get('text') or '')).strip()
            # 引号对朗读没有意义，却会让字幕看起来零碎，去掉
            s = re.sub(r'["“”]', '', s)
            # 去掉引号后会留下 “..., 大写开头” 的残迹，改成句号更顺眼
            s = re.sub(r'\b(said|asked|replied|answered)\s+([A-Z][a-z]+),\s*(?=[A-Z])',
                       r'\1 \2. ', s)
            # 反过来：Tim said, There was ...
            s = re.sub(r'\b([A-Z][a-z]+)\s+(said|asked|replied|answered),\s*(?=[A-Z])',
                       r'\1 \2. ', s)
            s = re.sub(r'\s+', ' ', s).strip()
            if not s:
                s = sentences[0] if sentences else ''
            cues.append((b['offset'] / 1e7, (b['offset'] + b['duration']) / 1e7, s))
    elif word_bounds:
        counts = [len(WORD_RE.findall(s)) for s in sentences]
        if word_bounds and sum(counts) == len(word_bounds):
            idx = 0
            for s, n in zip(sentences, counts):
                if n == 0:
                    continue
                first = word_bounds[idx]
                last = word_bounds[idx + n - 1]
                cues.append((first['offset'] / 1e7,
                             (last['offset'] + last['duration']) / 1e7, s))
                idx += n
        else:
            total_chars = sum(len(s) for s in sentences) or 1
            t = 0.0
            for s in sentences:
                dur = total_seconds * len(s) / total_chars
                cues.append((t, t + dur, s))
                t += dur

    # 收尾：修掉重叠/空隙，末尾对齐总时长
    fixed = []
    for i, (a, b, s) in enumerate(cues):
        if i + 1 < len(cues):
            b = min(b, cues[i + 1][0])
        if b <= a:
            b = a + 0.4
        fixed.append((a, b, s))
    if fixed and total_seconds > 0:
        a, b, s = fixed[-1]
        fixed[-1] = (a, max(b, min(total_seconds, a + 3.0)), s)

    lines = []
    for i, (a, b, s) in enumerate(fixed, 1):
        lines.append(str(i))
        lines.append(f"{fmt_ts(a)} --> {fmt_ts(b)}")
        lines.append(s)
        lines.append("")
    return "\n".join(lines)


async def synth(text, voice, rate, volume, pitch):
    communicate = edge_tts.Communicate(text, voice, rate=rate, volume=volume, pitch=pitch)
    audio = bytearray()
    sentences = []   # SentenceBoundary：服务端按句给的时间轴，最准
    words = []
    async for chunk in communicate.stream():
        t = chunk["type"]
        if t == "audio":
            audio.extend(chunk["data"])
        elif t == "SentenceBoundary":
            sentences.append(chunk)
        elif t == "WordBoundary":
            words.append(chunk)
    return bytes(audio), sentences, words


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--text-file', required=True)
    ap.add_argument('--voice', default='en-US-AriaNeural')
    ap.add_argument('--rate', default='-5%')
    ap.add_argument('--volume', default='+0%')
    ap.add_argument('--pitch', default='+0Hz')
    ap.add_argument('--out-media', required=True)
    ap.add_argument('--out-srt', required=True)
    ap.add_argument('--max-chars', type=int, default=5000)
    args = ap.parse_args()

    with io.open(args.text_file, encoding='utf-8-sig') as f:
        raw = f.read()

    sentences = split_sentences(raw)
    if not sentences:
        print('文本为空，没什么可合成的。', file=sys.stderr)
        return 2

    full = ' '.join(sentences)
    if len(full) > args.max_chars:
        print(f'文本过长（{len(full)} 字符），单次上限 {args.max_chars}，请拆分文件。', file=sys.stderr)
        return 3

    audio, sent_bounds, word_bounds = asyncio.run(
        synth(full, args.voice, args.rate, args.volume, args.pitch)
    )
    if not audio:
        print('没有拿到音频数据，检查网络或音色名。', file=sys.stderr)
        return 4

    with open(args.out_media, 'wb') as f:
        f.write(audio)

    total = 0.0
    tail = sent_bounds if sent_bounds else word_bounds
    if tail:
        last = tail[-1]
        total = (last['offset'] + last['duration']) / 1e7
    with io.open(args.out_srt, 'w', encoding='utf-8', newline='\n') as f:
        f.write(build_srt(sentences, sent_bounds, word_bounds, total))

    print(f'OK sentences={len(sentences)} sent_bounds={len(sent_bounds)} '
          f'word_bounds={len(word_bounds)} duration={total:.1f}s audio_bytes={len(audio)}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
