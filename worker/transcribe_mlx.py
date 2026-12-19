"""Transcribe local 16 kHz mono WAV segments with the cached Whisper model."""
import json
import os
import re
import sys
import wave

import mlx_whisper
import mlx.core as mx
import numpy as np


def transcript_quality(result):
    text = result['text'].strip()
    return bool(text), -text.count('\ufffd'), len(re.findall(r'[。！？；，,.!?;]', text))


def transcript_cues(result):
    full = result['text'].strip()
    segments = [segment['text'].strip() for segment in result['segments'] if segment['text'].strip()]
    return [full] if ''.join(segments).count('\ufffd') > full.count('\ufffd') else segments


def identify(waveform, model, previous):
    # Use the same cached weights as transcribe(). A Chinese post title
    # does not establish the language spoken in a video.
    try:
        from mlx_whisper.transcribe import ModelHolder
        recognizer = ModelHolder.get_model(model, mx.float16)
        audio = mlx_whisper.audio
        sample = audio.pad_or_trim(mx.array(waveform[:audio.N_SAMPLES]))
        mel = audio.log_mel_spectrogram(sample, n_mels=recognizer.dims.n_mels)
        _, probabilities = recognizer.detect_language(mel.astype(mx.float16))
        lang = max(probabilities, key=probabilities.get)
        return previous if previous and probabilities[lang] < 0.5 else lang
    except (ImportError, AttributeError, ValueError, TypeError, RuntimeError):
        # On a different MLX release defer detection to the public API.
        return None


def main():
    model, context, *files = sys.argv[1:]
    cues = []
    previous = None
    for index, path in enumerate(files, 1):
        if os.getenv('INSPIRATION_PROGRESS') == '1':
            print(f'step:whisper:{index}:{len(files)}', file=sys.stderr, flush=True)
        with wave.open(path) as audio:
            samples = np.frombuffer(audio.readframes(audio.getnframes()), dtype='<i2')
        waveform = samples.astype(np.float32) / 32768
        language = identify(waveform, model, previous)
        previous = language
        prompt = '以下是简体中文口播，请保留标点。' if language == 'zh' else ''
        result = mlx_whisper.transcribe(waveform, path_or_hf_repo=model, language=language,
                                        initial_prompt=prompt + context if prompt else None, verbose=None)
        text = result['text'].strip()
        quality = transcript_quality(result)
        if prompt and context and (quality[1] < 0 or (len(text) >= 300 and quality[2] * 100 < len(text))):
            fallback = mlx_whisper.transcribe(waveform, path_or_hf_repo=model, language=language,
                                              initial_prompt=prompt, verbose=None)
            if len(fallback['text'].strip()) >= len(text) * 0.7 and transcript_quality(fallback) > quality:
                result = fallback
        cues.extend(transcript_cues(result))
    print(json.dumps(cues, ensure_ascii=False))


if __name__ == '__main__':
    main()
