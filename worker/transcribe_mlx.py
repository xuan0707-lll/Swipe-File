"""Transcribe local 16 kHz mono WAV segments with the cached Whisper model."""
import json
import os
import re
import sys
import wave

import mlx_whisper
import mlx.core as mx
import numpy as np


def looping(text):
    # Re-decode a stuck window without previous tokens. Never delete repetitions
    # from speech just because the speaker might actually have repeated them.
    return re.search(r'(.{1,48}?)\1{7,}', ' '.join(text.split())) is not None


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


def language_spans(waveform, model, previous):
    # Whisper detects language on only its first 30 s. Group adjacent windows
    # of the same language to retain context without forcing later speakers
    # to use the original language. A short tail stays with the preceding voice.
    start = 0
    step = 30 * 16000
    language = identify(waveform[:step], model, previous)
    for offset in range(step, len(waveform) - 3 * 16000, step):
        current = identify(waveform[offset:offset + step], model, language)
        if current and current != language:
            yield waveform[start:offset], language
            start, language = offset, current
    yield waveform[start:], language


def decode(waveform, model, language, context):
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
    if looping(result['text']):
        # Break a feedback loop, never strip repeated words from the text.
        retry = mlx_whisper.transcribe(
            waveform, path_or_hf_repo=model, language=language, verbose=None,
            initial_prompt=prompt or None, condition_on_previous_text=False)
        if retry['text'].strip() and not looping(retry['text']):
            result = retry
    return transcript_cues(result)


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
        for span, language in language_spans(waveform, model, previous):
            previous = language
            cues.extend(decode(span, model, language, context))
    print(json.dumps(cues, ensure_ascii=False))


if __name__ == '__main__':
    main()
