"""Offline, synthetic speech test for the actual macOS worker.

Runs separately from process.py. No media path or fixture can come from a phone.
"""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import wave
from unittest.mock import patch
import engine
import note_format
import process


def main():
    args = argparse.ArgumentParser()
    args.add_argument('--output', type=Path, required=True, help='Use a new file outside the library.')
    output = args.parse_args().output
    result, duration, text = synthetic_run()
    markdown = result['markdown']
    with output.open('x', encoding='utf-8') as stream:
        stream.write(markdown)
    if output.read_text(encoding='utf-8') != markdown:
        raise ValueError('Markdown 回读内容不一致。')
    print(json.dumps({'seconds': duration, 'transcript': text, 'markdown': str(output)},
                     ensure_ascii=False))


def synthetic_run(request=None):
    sentence = '今天在地铁上看到一段有意思的采访，我把链接存进了灵感库。'
    url = 'https://www.bilibili.com/video/BV1xx411c7mD'
    if request is not None and request != {'url': url, 'note': ''}:
        raise ValueError('不接受任意外部链接。')
    with tempfile.TemporaryDirectory() as directory:
        media = Path(directory) / 'speech.wav'
        audio = Path(directory) / 'speech.aiff'
        subprocess.run(['/usr/bin/say', '-v', 'Tingting', '-o', str(audio), sentence],
                       check=True, timeout=30)
        ffmpeg = engine.executable('ffmpeg')
        if not ffmpeg:
            raise ValueError('缺少测试用的独立 ffmpeg。')
        subprocess.run([ffmpeg, '-v', 'error', '-nostdin', '-i', str(audio),
                        '-ar', '16000', '-ac', '1', str(media)], check=True, timeout=30)
        with wave.open(str(media)) as stream:
            duration = stream.getnframes() / stream.getframerate()
        if duration <= 0:
            raise ValueError('系统未合成测试语音。')
        metadata = {'title': '合成语音离线验证', 'duration': duration, 'webpage_url': url}
        transcribe = engine.audio_transcription
        # The sole fixture is where the media comes from. FFmpeg segmentation,
        # Whisper and the Markdown renderer are exercised without mocking them.
        with patch('engine.extract_metadata', return_value=metadata), \
             patch('engine.audio_transcription', side_effect=lambda info: transcribe(info, media)), \
             patch('socket.getaddrinfo', side_effect=AssertionError('No DNS in offline tests')):
            result = process.process(request or {'url': url, 'note': '这里是离线测试批注。'})
    markdown = result['markdown']
    text = markdown.split(note_format.heading('transcript') + '\n\n', 1)[1].split('\n\n## ', 1)[0]
    if '地铁' not in text or '采访' not in text or '灵感库' not in text or 'Whisper' not in markdown:
        raise ValueError('识别结果缺少预期信息。')
    return result, duration, text


if __name__ == '__main__':
    main()
