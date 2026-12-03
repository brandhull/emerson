#!/usr/bin/env python3
"""Checks craft_import.py against an invented Craft space (no network, no real notes)."""
import json, pathlib, sys, tempfile
sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import craft_import as ci

passed = failed = 0
def expect(ok, what):
    global passed, failed
    if ok: passed += 1
    else:
        failed += 1
        print('FAIL', what)

def T(id, md, **kw): return {'id': id, 'type': 'text', 'markdown': md, **kw}
def task(id, md, state='todo', **info): return T(id, md, listStyle='task', taskInfo={'state': state, **info})

DOCS = {
 'D-NOTES': {'id': 'D-NOTES', 'type': 'page', 'markdown': 'Trip Plans', 'styling': {'fontFamily': 'system'},
   'metadata': {'createdAt': '2026-07-04T09:26:43.000-07:00', 'lastModifiedAt': '2026-07-05T07:53:14.000-07:00'},
   'content': [
     {'id': 'L1', 'type': 'line', 'markdown': '****'},
     T('B1', 'See [Tasks](block://D-TASKS) and [a block](block://B-IN-TASKS), [gone](block://NOPE), [out](invalid:out_of_scope), [day](date://2026-11-24)'),
     T('B2', '#### Ideas'),
     T('B3', '- one', listStyle='bullet'),
     T('B4', '- nested', listStyle='bullet', indentationLevel=1),
     T('B5', '<callout>Careful here</callout>'),
     T('B6', 'A <highlight color="yellow">bright</highlight> word'),
     {'id': 'IMG', 'type': 'image', 'url': 'https://example.test/a/photo.png', 'altText': 'The view'},
     {'id': 'FILE', 'type': 'file', 'url': 'https://example.test/f/Packing List.pdf', 'fileName': 'Packing List.pdf'},
     {'id': 'SUB', 'type': 'page', 'markdown': 'Day 1: Arrive', 'content': [T('S1', 'Fly in'), {'id': 'SUB2', 'type': 'page', 'markdown': 'Hotel', 'content': [T('S2', 'Room 4')]}]},
     {'id': 'DR', 'type': 'drawing', 'url': 'https://example.test/d'},
   ]},
 'D-TASKS': {'id': 'D-TASKS', 'type': 'page', 'markdown': 'Trip Tasks',
   'metadata': {'createdAt': '2026-07-04T10:00:00.000-07:00', 'lastModifiedAt': '2026-07-04T10:00:00.000-07:00'},
   'content': [
     task('B-IN-TASKS', '- [ ] Book flights', scheduleDate='2026-12-01', deadlineDate='2026-12-05'),
     task('T2', '- [ ] Pack', scheduleDate='2026-12-02'),
     task('T3', '- [x] Renew passport', state='done', completedAt='2026-10-08T17:44:28.028Z', scheduleDate='2026-10-01'),
     task('T4', '- [ ] Plain'),
   ]},
 'D-DAY1': {'id': 'D-DAY1', 'type': 'page', 'markdown': '2026-11-24', 'metadata': {'createdAt': '2026-11-24T09:00:00.000-07:00', 'lastModifiedAt': '2026-11-24T09:00:00.000-07:00'}, 'content': [T('X1', 'Slow day')]},
 'D-DAY1B': {'id': 'D-DAY1B', 'type': 'page', 'markdown': '2026-11-24', 'metadata': {}, 'content': [T('X2', 'Second note, same day')]},
 'D-TPL': {'id': 'D-TPL', 'type': 'page', 'markdown': 'Week of ', 'metadata': {}, 'content': [T('Q', '#### Quick Notes')]},
}
FOLDERS = [{'id': 'F1', 'name': 'Personal', 'folders': [{'id': 'F2', 'name': 'Trips', 'folders': []}]}]
LISTS = {('folderId', 'F1'): ['D-TASKS', 'D-NOTES'], ('folderId', 'F2'): ['D-NOTES'], ('location', 'unsorted'): [],
         ('location', 'templates'): ['D-TPL'], ('location', 'daily_notes'): ['D-DAY1', 'D-DAY1B']}

class Fake:
    def json(self, path, params=None):
        params = params or {}
        if path == '/folders': return {'folders': FOLDERS}
        if path == '/documents':
            key = next(((k, v) for k, v in params.items() if k in ('folderId', 'location')))
            return {'items': [{'id': i, 'title': DOCS[i]['markdown']} for i in LISTS[key]]}
        if path == '/blocks': return {'data': [DOCS[params['id']]]}
        raise KeyError(path)

def fetch(url): return b'bytes of ' + url.encode()

with tempfile.TemporaryDirectory() as tmp:
    out = pathlib.Path(tmp) / 'Notes'
    r = ci.run_import(Fake(), out, files=fetch)
    rel = sorted(str(p.relative_to(out)) for p in out.rglob('*') if p.is_file())
    for want in ['Personal/Trips/Trip Plans.md', 'Personal/Trip Tasks.md', 'Personal/Trips/Trip Plans/Day 1- Arrive.md',
                 'Personal/Trips/Trip Plans/Day 1- Arrive/Hotel.md', 'Daily/2026-11-24.md', 'Templates/Week of.md']:
        expect(want in rel, f'file {want} in {rel}')
    expect(any(p.endswith('photo.png') for p in rel) and any(p.endswith('Packing List.pdf') for p in rel), 'attachments kept')
    plans = (out / 'Personal/Trips/Trip Plans.md').read_text()
    expect(plans.startswith('---\nid: D-NOTES\ntitle: "Trip Plans"\ncreated: 2026-07-04T16:26:43Z\n---\n'), 'header: ' + plans[:90])
    expect('[Tasks](../Trip%20Tasks.md)' in plans, 'link to a note')
    expect('[a block](../Trip%20Tasks.md)' in plans, 'block link goes to its note')
    expect('[gone](' not in plans and 'gone' in plans, 'missing link becomes text')
    expect('[day](../../Daily/2026-11-24.md)' in plans, 'date link')
    expect('> [!note]\n> Careful here' in plans, 'callout')
    expect('A bright word' in plans, 'highlight tags dropped')
    expect('- one\n  - nested' in plans, 'list items stay together and indent')
    expect('![The view](Trip%20Plans/_files/photo.png)' in plans, 'picture link')
    expect('[Packing List.pdf](Trip%20Plans/_files/Packing%20List.pdf)' in plans, 'file link')
    expect('[Day 1: Arrive](Trip%20Plans/Day%201-%20Arrive.md)' in plans, 'sub-note row')
    tasks = (out / 'Personal/Trip Tasks.md').read_text()
    expect('- [ ] Book flights <!-- due: 2026-12-05 -->' in tasks, 'deadline wins')
    expect('- [ ] Book flights <!-- due: 2026-12-05 -->\n- [ ] Pack <!-- due: 2026-12-02 -->' in tasks, 'schedule becomes due')
    expect('- [x] Renew passport\n' in tasks, 'done task, no date')
    expect('- [ ] Plain\n' in tasks, 'plain task')
    day = (out / 'Daily/2026-11-24.md').read_text()
    expect('Slow day' in day and 'Second note, same day' in day, 'doubled daily note joined')
    expect(r.counts['not converted: drawing'] == 1, 'drawing reported')
    expect(r.counts['notes written'] == 6, f"notes written {r.counts['notes written']}")
    before = plans
    import os, time
    ci.run_import(Fake(), out, update=True, files=fetch)
    expect((out / 'Personal/Trips/Trip Plans.md').read_text() == before, 'update gives the same file')
    try:
        ci.run_import(Fake(), out, files=fetch); expect(False, 'refuses a used folder')
    except SystemExit: expect(True, 'refuses a used folder')
with tempfile.TemporaryDirectory() as tmp:
    out = pathlib.Path(tmp) / 'Notes'
    ci.run_import(Fake(), out, files=fetch, skip=('Personal/Trips',))
    files = sorted(str(p.relative_to(out)) for p in out.rglob('*.md'))
    expect(not any('Trips' in f for f in files) and 'Personal/Trip Tasks.md' in files, f'skip leaves a folder out: {files}')
    ci.run_import(Fake(), out, update=True, only='Personal/Trips', files=fetch)
    expect((out / 'Personal/Trips/Trip Plans.md').exists() and (out / 'Personal/Trip Tasks.md').exists(), 'a later run adds the skipped folder')
print(f'{passed} checks, {failed} failures')
sys.exit(1 if failed else 0)
