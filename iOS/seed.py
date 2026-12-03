#!/usr/bin/env python3
"""Writes the invented notes packed into the iPhone and iPad mockup: the Mac's
(fake_notes.py) plus a few dated around today, so Daily and Tasks have something
to show. Everything here is made up.

usage: seed.py <output-folder>   (replaces the folder)
"""
import datetime, pathlib, sys

if len(sys.argv) != 2:
    sys.exit(__doc__)
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
sys.dont_write_bytecode = True
import fake_notes  # noqa: E402  (reads the folder from the arguments)


def day(ahead):
    return (datetime.date.today() + datetime.timedelta(days=ahead)).isoformat()


fake_notes.main()
root = fake_notes.ROOT
daily = {
    day(0): 'Cold and bright. Keep the afternoon free for grading.\n\n'
            '- Coffee with Sam at ten\n- Draft the December note to the team\n\n'
            f'- [ ] Call the pharmacy <!-- due: {day(0)} -->\n'
            f'- [ ] Reply to the venue <!-- due: {day(1)} -->',
    day(2): '### Planning block\n\nTwo quiet hours for the course outline.',
}
for date, text in daily.items():
    if not (root / 'Daily' / f'{date}.md').exists():
        fake_notes.page(root / 'Daily', date, text)
