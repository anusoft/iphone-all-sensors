"""Validate every localized listing and all framed iPhone/iPad PNGs before delivery."""
import json
from pathlib import Path
import struct
import sys
from build_manifest import CAPS, LOCALES, REPO, SCREENS, SIZE


def validate(root):
    errors = []
    for locale in LOCALES:
        folder = Path(REPO, 'docs/appstore/metadata', locale)
        for field, limit in dict(name=30, subtitle=30, description=4000, keywords=100,
                                 promotional_text=170, release_notes=4000).items():
            value = (folder / f'{field}.txt').read_text().strip()
            length = len(value.encode()) if field == 'keywords' else len(value)
            if not 0 < length <= limit:
                errors.append(f'{locale}/{field}: {length} (limit {limit})')
        captions = json.loads(Path(CAPS, f'{locale}.json').read_text())
        expected = set()
        for width, height, slot, _ in SIZE.values():
            for i, (screen, _, _) in enumerate(SCREENS, 1):
                caption = captions[screen]
                if caption['accent'] not in caption['title'] or not caption['sub']:
                    errors.append(f'{locale}/{screen}: check accent and subtitle')
                path = root / locale / f'{slot}-{i:02d}-{screen}.png'
                expected.add(path)
                if not path.exists():
                    errors.append(f'Missing {path}')
                    continue
                with path.open('rb') as image:
                    header = image.read(26)
                    image.seek(-12, 2)
                    end = image.read()
                if (header[:8] != b'\x89PNG\r\n\x1a\n' or
                        header[16:26] != struct.pack('>IIBB', width, height, 8, 2) or
                        end[4:8] != b'IEND'):
                    errors.append(f'{path}: expected complete {width}x{height} RGB PNG')
        errors.extend(f'Unexpected {p}' for p in (root / locale).glob('*.png') if p not in expected)
    if len(SCREENS) > 10:
        errors.append(f'{len(SCREENS)} screens: the App Store takes at most 10 per size')
    if errors:
        raise SystemExit('\n'.join(errors))
    print(f'Checked {len(LOCALES)} listings and {len(LOCALES)*len(SIZE)*len(SCREENS)} screenshot headers and endings')


if __name__ == '__main__':
    validate(Path(sys.argv[1]) if len(sys.argv) > 1 else Path(REPO, 'fastlane/screenshots'))
