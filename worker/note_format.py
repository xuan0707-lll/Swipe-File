"""Section names and order shared with the Dart apps (see note_format.json)."""
import json
from pathlib import Path

SPEC = json.loads((Path(__file__).resolve().parent / 'note_format.json').read_text(encoding='utf-8'))
NAMES = {item['id']: item['name'] for item in SPEC['sections']}
COVER = SPEC['cover']


def heading(key):
    return '## ' + NAMES[key]


def compose(blocks):
    """Emit blocks in the defined order. 'cover' is an image without a heading."""
    lines = []
    for key in SPEC['order']:
        body = blocks.get(key)
        if not body:
            continue
        if key != 'cover':
            lines += [heading(key), '']
        lines += body
    return lines
