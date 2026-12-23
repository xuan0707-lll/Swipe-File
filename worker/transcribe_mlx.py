"""Transcribe local 16 kHz mono WAV segments with the cached Whisper model."""
import json
import os
import re
import sys
import wave

import mlx_whisper
import mlx.core as mx
import numpy as np


PUNCT_RE = re.compile(r'[。！？；，,.!?;]')
# Use ASCII comma in the Chinese prompt: Whisper large-v3-turbo occasionally
# drifts multi-byte fullwidth punctuation (EF BC 8C) into fullwidth V/3 or U+FFFD.
ZH_PROMPT = '以下是普通话的句子,请使用简体中文和标点符号。'
DRIFT_FW_RE = re.compile(r'(?<=[\u3400-\u9fffA-Za-z0-9])[Ｖｖ３](?=[\u3400-\u9fffA-Za-z0-9])')


def looping(text):
    # Re-decode a stuck window without previous tokens. Never delete repetitions
    # from speech just because the speaker might actually have repeated them.
    return re.search(r'(.{1,48}?)\1{7,}', ' '.join(text.split())) is not None


def drift_count(text):
    return len(DRIFT_FW_RE.findall(text))


def unpunctuated_runs(text, window=240, min_punct=2):
    # Catch segments where the first minutes look fine and later minutes drop
    # all punctuation after Whisper copies a single unpunctuated window forward.
    compact = re.sub(r'\s+', '', text)
    if len(compact) < window:
        return 0
    runs = 0
    for start in range(0, len(compact) - window + 1, window // 2):
        chunk = compact[start:start + window]
        if len(re.findall(r'[\u3400-\u9fff]', chunk)) >= window // 2:
            if len(PUNCT_RE.findall(chunk)) < min_punct:
                runs += 1
    return runs


def transcript_quality(result):
    text = result['text'].strip()
    # Rank punctuation coverage and absence of V/3 byte drift ahead of stray
    # U+FFFD chars, because repair_replacement_chars() fixes isolated U+FFFD
    # segments right after the best punctuated decode is selected.
    return (
        bool(text),
        -unpunctuated_runs(text),
        -drift_count(text),
        -text.count('\ufffd'),
        len(PUNCT_RE.findall(text)),
    )


def needs_retry(result, language):
    text = result['text'].strip()
    if not text:
        return False
    if '\ufffd' in text or drift_count(text) > 0:
        return True
    if language == 'zh':
        if unpunctuated_runs(text) > 0:
            return True
        if len(text) >= 300 and len(PUNCT_RE.findall(text)) * 100 < len(text):
            return True
    return False


def repair_replacement_chars(waveform, result, model, language, prompt):
    # Large-v3-turbo occasionally splits a multi-byte UTF-8 Chinese token and
    # emits U+FFFD. Re-decode only the affected short slice without context.
    segments = result.get('segments') or []
    sample_rate = 16000
    total_samples = len(waveform) if hasattr(waveform, '__len__') else 0
    if not segments or total_samples == 0:
        return result
    repaired = []
    changed = False
    for segment in segments:
        seg_text = (segment.get('text') or '').strip()
        start = segment.get('start')
        end = segment.get('end')
        if ('\ufffd' not in seg_text
                or not isinstance(start, (int, float))
                or not isinstance(end, (int, float))
                or end <= start):
            repaired.append(segment)
            continue
        first = max(0, int((start - 0.4) * sample_rate))
        last = min(total_samples, int((end + 0.4) * sample_rate))
        if last - first < sample_rate // 2:
            repaired.append(segment)
            continue
        clip = waveform[first:last]
        best_text = seg_text
        best_bad = seg_text.count('\ufffd')
        orig_len = max(1, len(seg_text.replace('\ufffd', '')))
        for temp in (0.0, 0.2):
            try:
                candidate = mlx_whisper.transcribe(
                    clip,
                    path_or_hf_repo=model,
                    language=language,
                    initial_prompt=prompt or None,
                    condition_on_previous_text=False,
                    temperature=temp,
                    verbose=None,
                )
            except Exception:
                continue
            cand_text = (candidate.get('text') or '').strip()
            cand_bad = cand_text.count('\ufffd')
            if (cand_text
                    and not looping(cand_text)
                    and cand_bad < best_bad
                    and len(cand_text) >= orig_len * 0.45
                    and len(cand_text) <= orig_len * 2.2):
                best_text = cand_text
                best_bad = cand_bad
                if best_bad == 0:
                    break
        if best_text != seg_text:
            repaired.append({**segment, 'text': best_text})
            changed = True
        else:
            repaired.append(segment)
    if not changed:
        return result
    return {**result, 'text': ''.join(s.get('text', '') for s in repaired), 'segments': repaired}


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


def decode_chunked(waveform, model, language, prompt):
    sample_rate = 16000
    step = 28 * sample_rate
    total = len(waveform) if hasattr(waveform, '__len__') else 0
    if total <= step:
        return None
    segments = []
    texts = []
    for offset in range(0, total, step):
        part = mlx_whisper.transcribe(
            waveform[offset:offset + step],
            path_or_hf_repo=model,
            language=language,
            initial_prompt=prompt or None,
            condition_on_previous_text=False,
            verbose=None,
        )
        part_text = (part.get('text') or '').strip()
        if part_text:
            texts.append(part_text)
        base = offset / sample_rate
        for seg in part.get('segments') or []:
            seg_copy = dict(seg)
            if isinstance(seg_copy.get('start'), (int, float)):
                seg_copy['start'] += base
            if isinstance(seg_copy.get('end'), (int, float)):
                seg_copy['end'] += base
            segments.append(seg_copy)
    return {'text': ''.join(texts), 'segments': segments}


def decode(waveform, model, language, context):
    prompt = ZH_PROMPT if language == 'zh' else ''
    result = mlx_whisper.transcribe(waveform, path_or_hf_repo=model, language=language,
                                    initial_prompt=prompt or None, verbose=None)
    text = result['text'].strip()
    quality = transcript_quality(result)
    if needs_retry(result, language):
        candidates = []
        if context and prompt:
            # First try clean condition_on_previous_text=False with the safe ASCII-comma prompt.
            candidates.append(mlx_whisper.transcribe(
                waveform,
                path_or_hf_repo=model,
                language=language,
                initial_prompt=prompt,
                condition_on_previous_text=False,
                verbose=None,
            ))
        else:
            candidates.append(mlx_whisper.transcribe(
                waveform,
                path_or_hf_repo=model,
                language=language,
                initial_prompt=prompt or None,
                condition_on_previous_text=False,
                verbose=None,
            ))
        for fallback in candidates:
            fallback_text = fallback['text'].strip()
            if len(fallback_text) >= len(text) * 0.7 and transcript_quality(fallback) > quality:
                result = fallback
                text = fallback_text
                quality = transcript_quality(result)
        # If long Chinese audio still collapsed mid-segment, decode 28s windows so every window gets the prompt.
        if language == 'zh' and unpunctuated_runs(text) > 0:
            chunked = decode_chunked(waveform, model, language, prompt)
            if (chunked is not None
                    and len(chunked['text'].strip()) >= len(text) * 0.7
                    and transcript_quality(chunked) > quality):
                result = chunked
    if looping(result['text']):
        # Break a feedback loop, never strip repeated words from the text.
        retry = mlx_whisper.transcribe(
            waveform, path_or_hf_repo=model, language=language, verbose=None,
            initial_prompt=prompt or None, condition_on_previous_text=False)
        if retry['text'].strip() and not looping(retry['text']):
            result = retry
    if '\ufffd' in result.get('text', ''):
        result = repair_replacement_chars(waveform, result, model, language, prompt)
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
