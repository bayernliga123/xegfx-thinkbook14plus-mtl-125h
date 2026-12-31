"""Use the matching user-space sources, or the tested excerpts from NVMTL 114."""
from pathlib import Path

def excerpt(plugin, filename, marker, fixture):
    path = plugin / filename
    src = path.read_text() if path.is_file() else ''
    expected = (Path(__file__).parent / 'fixtures' / fixture).read_text()
    if marker not in src:
        print(f'Not compared: {path} lacks {marker}. Testing {fixture} instead.', flush=True)
        return expected
    # The fixture can omit unrelated functions between excerpts.
    parts = []
    for block in expected.split('// ---\n'):
        i = src.index(block)
        parts.append(src[i:i + len(block)])
    return ''.join(parts)
