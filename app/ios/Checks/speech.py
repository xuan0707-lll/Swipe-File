"""Local-only test fixture, intentionally excluded from application bundles."""
import json
from pathlib import Path
import os
import sys

worker = Path(__file__).resolve().parents[3] / 'worker'
sys.path.insert(0, str(worker))
# Prefer the packaged extraction and transcription code when testing a build.
if os.environ.get('CHECK_BUNDLED_WORKER'):
    sys.path.insert(0, os.environ['CHECK_BUNDLED_WORKER'])
from verify_audio import synthetic_run

if __name__ == '__main__':
    item = json.loads(sys.stdin.buffer.read(65536))
    result, _, _ = synthetic_run(item)
    sys.stdout.buffer.write(json.dumps(result, ensure_ascii=False).encode('utf-8'))
