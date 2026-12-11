#!/usr/bin/env python3
"""Copies notes out of Craft into an Emerson notes folder. It only reads Craft.

Needs a Craft API link: in Craft, open the Imagine tab, create an API connection
for the whole space, and put its address in the environment (never on the
command line, where it stays in your shell history):

    export CRAFT_API_URL='https://connect.craft.do/links/.../api/v1'

    craft_import.py probe                          # shapes only, no note text
    craft_import.py import --out DIR [--only Church] [--limit 20]
    craft_import.py import --out DIR --skip "Personal/Archived Apple Notes"   # leave a folder for later
    craft_import.py import --out DIR --update      # run again; replaces notes it made

The fetched notes are kept in DIR.cache (raw Craft JSON), so converting again
costs no requests. DIR.report.txt lists what did not convert. Note text is never
printed. DIR must be new or empty unless --update is given.
"""
import argparse, collections, datetime, json, os, pathlib, re, sys, time, urllib.parse, urllib.request, urllib.error

UA = 'EmersonImporter/1.0'  # Craft's front door turns away Python's default name
DATE = re.compile(r'\d{4}-\d{2}-\d{2}')


# ---------------------------------------------------------------- Craft's API

class API:
    """Reads from Craft's REST API, slowly enough to stay under its limits."""

    def __init__(self, base):
        self.base = base.rstrip('/')
        self.stamps = collections.deque()

    def _pace(self):
        now = time.time()
        while self.stamps and now - self.stamps[0] > 60:
            self.stamps.popleft()
        if len(self.stamps) >= 90:  # the space allows 100 a minute
            time.sleep(max(0.0, 61 - (now - self.stamps[0])))
        self.stamps.append(time.time())

    def request(self, path, params=None, accept='application/json'):
        url = self.base + path + ('?' + urllib.parse.urlencode(params) if params else '')
        for attempt in range(6):
            self._pace()
            req = urllib.request.Request(url, headers={'Accept': accept, 'User-Agent': UA})
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    return r.read()
            except urllib.error.HTTPError as e:
                if e.code == 429 or e.code >= 500:
                    time.sleep(float(e.headers.get('Retry-After') or 2 ** attempt))
                    continue
                raise
        raise RuntimeError('Craft kept refusing (rate limit)')

    def json(self, path, params=None):
        return json.loads(self.request(path, params))

    def download(self, url):
        req = urllib.request.Request(url, headers={'User-Agent': UA})
        with urllib.request.urlopen(req, timeout=120) as r:
            return r.read()


def dicts_with_id(obj):
    """The first list of objects having an "id", wherever the API put it."""
    if isinstance(obj, list):
        if obj and all(isinstance(x, dict) for x in obj) and any('id' in x for x in obj):
            return obj
        for x in obj:
            found = dicts_with_id(x)
            if found:
                return found
    elif isinstance(obj, dict):
        for v in obj.values():
            found = dicts_with_id(v)
            if found:
                return found
    return []


def plain(name):
    """A title Craft stored with bold marks (**Name**) without them."""
    t = re.sub(r'^>\s*', '', name.strip())
    m = re.fullmatch(r'(\*\*|__)(.+?)\1', t)
    return m.group(2).strip() if m else t or name


def name_of(d):
    for k in ('name', 'title'):
        if isinstance(d.get(k), str):
            return plain(d[k])
    t = d.get('title')
    return plain(t.get('text') or t.get('markdown') or '') if isinstance(t, dict) else plain(str(d.get('markdown', '')))


def folder_tree(raw):
    """[(id, name, children)] from /folders, however it nests them."""
    def build(items):
        out = []
        for f in items:
            kids = []
            for k in ('folders', 'subfolders', 'children'):
                if isinstance(f.get(k), list):
                    kids = build(f[k])
            out.append({'id': f['id'], 'name': name_of(f), 'children': kids})
        return out
    top = raw
    if isinstance(raw, dict):
        for k in ('folders', 'items', 'data'):
            if isinstance(raw.get(k), list):
                top = raw[k]
                break
    return build([f for f in top if isinstance(f, dict) and 'id' in f])


# -------------------------------------------------------------------- helpers

def safe(title):
    t = title.replace('/', '-').replace(':', '-').strip().strip('.')
    t = re.sub(r'[\s\-]+$', '', t)
    return t or 'Untitled'


def fix_bold_breaks(text):
    """Craft hands over "**Heading\n**body" for a bold first line followed by plain text
    (the closing marks sit at the start of the next line). Close the bold on its own line."""
    lines = text.split('\n')
    for i in range(len(lines) - 1):
        if lines[i].startswith('**') and lines[i].count('**') % 2 == 1 and lines[i + 1].startswith('**'):
            lines[i] += '**'
            lines[i + 1] = lines[i + 1][2:]
    return '\n'.join(lines)


def zulu(stamp):
    try:
        d = datetime.datetime.fromisoformat(stamp.replace('Z', '+00:00'))
        return d.astimezone(datetime.timezone.utc)
    except Exception:
        return None


def iso(d):
    return d.strftime('%Y-%m-%dT%H:%M:%SZ')


def quote(s):
    return urllib.parse.quote(s, safe='')


class Report:
    def __init__(self):
        self.counts = collections.Counter()
        self.lines = []

    def note(self, kind, detail=None):
        self.counts[kind] += 1
        if detail:
            self.lines.append(f'{kind}: {detail}')

    def text(self):
        out = ['Counts', '']
        out += [f'  {k}: {v}' for k, v in sorted(self.counts.items())]
        return '\n'.join(out + ['', 'Details', ''] + self.lines) + '\n'


# ------------------------------------------------------------------ importer

class Importer:
    def __init__(self, source, out, cache, report, files=None):
        self.source, self.out, self.cache, self.report = source, pathlib.Path(out), pathlib.Path(cache), report
        self.paths = {}      # Craft block id -> (note's path, is a whole note)
        self.used = set()    # lowercase paths already given out
        self.notes = []      # (doc json, directory, parent path or None)
        self.daily = {}      # yyyy-mm-dd -> [doc json]
        self.existing = {}   # Emerson id -> path, for --update
        self.download = files
        self.attached = set()  # files this run made, so a second run replaces rather than adds

    # -- where notes go
    def free(self, directory, title):
        base = safe(title)
        n, name = 1, base
        while str(directory / f'{name}.md').lower() in self.used:
            n += 1
            name = f'{base} {n}'
        self.used.add(str(directory / f'{name}.md').lower())
        return name

    def place(self, block, directory, in_note=None):
        """Gives every note and sub-note in `block` a file, before any is written."""
        title = name_of(block) if block.get('type') == 'page' else block.get('markdown', '')
        name = self.free(directory, title or 'Untitled')
        path = directory / f'{name}.md'
        self.paths[block['id']] = (path, True)
        for child in self.walk(block.get('content') or []):
            if child.get('type') == 'page':
                self.place(child, directory / name)
            else:
                self.paths.setdefault(child.get('id'), (path, False))
        return path

    def walk(self, blocks):
        for b in blocks:
            if not isinstance(b, dict):
                continue
            yield b
            if b.get('type') != 'page':
                yield from self.walk(b.get('content') or [])

    # -- links
    def relative(self, source, target):
        rel = os.path.relpath(target, source.parent)
        return '/'.join(quote(p) for p in rel.split(os.sep))

    def links(self, text, source):
        def block(m):
            label, target = m.group(1), m.group(2)
            if target not in self.paths:
                self.report.note('link to a note not imported', label)
                return label
            path, whole = self.paths[target]
            if not whole:
                self.report.note('link to one block (went to its note)', label)
            return f'[{label}]({self.relative(source, path)})'

        def day(m):
            target = self.out / 'Daily' / f'{m.group(2)}.md'
            return f'[{m.group(1)}]({self.relative(source, target)})'

        text = re.sub(r'\[([^\]]*)\]\(block://([^)]+)\)', block, text)
        text = re.sub(r'\[([^\]]*)\]\(date://(\d{4}-\d{2}-\d{2})\)', day, text)
        text = re.sub(r'\[([^\]]*)\]\(invalid:out_of_scope\)', lambda m: (self.report.note('link outside the import', m.group(1)) or m.group(1)), text)
        return text

    # -- text of one block
    def inline(self, markdown):
        def callout(m):
            inner = m.group(1).strip('\n')
            self.report.note('callout')
            return '> [!note]\n' + '\n'.join('> ' + l if l else '>' for l in inner.split('\n'))

        markdown = re.sub(r'<callout>(.*?)</callout>', callout, markdown, flags=re.S)
        if re.search(r'</?(highlight|comment|caption)[ >]', markdown):
            self.report.note('highlight, comment or caption markup dropped')
        markdown = re.sub(r'</?(?:highlight|comment|caption)[^>]*>', '', markdown)
        return fix_bold_breaks(markdown)

    def attach(self, note, name, url):
        """Keeps a copy of an image or file beside its note, as Emerson does."""
        if not self.download:
            return None
        folder = note.parent / note.stem / '_files'
        folder.mkdir(parents=True, exist_ok=True)
        name = safe(name) or 'file'
        target = folder / name
        n = 1
        while target.exists() and target in self.attached:
            n += 1
            target = folder / f'{pathlib.Path(name).stem} {n}{pathlib.Path(name).suffix}'
        try:
            self.attached.add(target)
            target.write_bytes(self.download(url))
        except Exception as e:
            self.report.note('download failed', f'{note.name}: {name} ({type(e).__name__})')
            return None
        return f'{quote(note.stem)}/_files/{quote(target.name)}'

    def lines(self, blocks, note, level=0):
        """Markdown lines for a note's blocks; sub-notes become one-line rows."""
        out = []
        for b in blocks:
            kind = b.get('type')
            pad = '  ' * (b.get('indentationLevel') or level)
            md = b.get('markdown', '') or ''
            if kind == 'page':
                path, _ = self.paths[b['id']]
                out.append(f'[{name_of(b)}]({self.relative(note, path)})')
                continue
            if kind == 'text' or kind is None:
                text = self.inline(md)
                info = b.get('taskInfo') or {}
                if b.get('listStyle') == 'task':
                    state = info.get('state')
                    text = re.sub(r'^(\s*)- \[[ xX]\]', lambda m: m.group(1) + ('- [x]' if state in ('done', 'canceled', 'cancelled') else '- [ ]'), text)
                    if state in ('canceled', 'cancelled'):
                        self.report.note('cancelled task kept as done')
                    due = info.get('deadlineDate') or info.get('scheduleDate')
                    if due and state not in ('done', 'canceled', 'cancelled'):
                        text += f' <!-- due: {due} -->'
                    elif due:
                        self.report.note('date dropped from a finished task')
                    if info.get('deadlineDate') and info.get('scheduleDate') and info['deadlineDate'] != info['scheduleDate']:
                        self.report.note('task had both dates (deadline kept)')
                if b.get('indentationLevel') and not md.startswith(' '):
                    text = '\n'.join(pad + l if l else l for l in text.split('\n'))
                out.append(text)
            elif kind == 'line':
                out.append(md or '*****')
            elif kind == 'code':
                out.append(md or '```\n' + (b.get('rawCode') or '') + '\n```')
            elif kind == 'table':
                out.append(md)
                self.report.note('table')
            elif kind == 'image':
                alt = b.get('altText') or 'Picture'
                url = b.get('url')
                local = self.attach(note, pathlib.PurePosixPath(urllib.parse.urlparse(url or '').path).name or 'picture.png', url) if url else None
                if local:
                    out.append(f'![{alt}]({local})')
                    self.report.note('picture kept')
                elif url:
                    out.append(f'![{alt}]({url})')
                    self.report.note('picture left as a web address')
            elif kind == 'file':
                name = b.get('fileName') or 'file'
                url = b.get('url')
                local = self.attach(note, name, url) if url else None
                out.append(f'[{name}]({local})' if local else (f'[{name}]({url})' if url else name))
                self.report.note('file kept' if local else 'file left as a web address')
            elif kind == 'video':
                out.append(b.get('url') or md)
            elif kind == 'richUrl':
                out.append(f"[{b.get('title') or b.get('url')}]({b.get('url')})")
                self.report.note('link card made a plain link')
            else:
                self.report.note(f'not converted: {kind}', note.name)
            extra = set(b) - {'id', 'type', 'markdown', 'content', 'metadata', 'listStyle', 'taskInfo', 'textStyle',
                              'indentationLevel', 'textAlignment', 'lineStyle', 'url', 'altText', 'fileName', 'rawCode',
                              'language', 'title', 'styling', 'size', 'width', 'uploaded', 'fileSize', 'mimeType',
                              'aspectRatio', 'blockLayout', 'description', 'layout', 'decorations', 'font', 'cardLayout',
                              'previewImageWidth', 'isPreviewImageUploaded', 'separatorStyle'}
            for k in extra:
                self.report.note(f'unmapped field: {k}')
            if b.get('decorations'):
                self.report.note('colored or shaded text (color dropped)')
            if kind != 'page' and b.get('content'):
                out.extend(self.lines(b['content'], note, level + 1))
        return out

    LISTY = re.compile(r'^\s*(?:[-*+]|\d+\.) ')

    def join(self, lines):
        """List items sit on consecutive lines; everything else is a block of its own."""
        merged = []
        for line in lines:
            line = '\n'.join(l.rstrip() for l in line.split('\n'))
            if not line.strip():
                self.report.note('empty block dropped')
                continue
            if line.startswith('> [!note]') and merged and merged[-1].startswith('> [!note]'):
                # Shaded blocks that touch were one shaded area in Craft: one callout here.
                rest = line.split('\n', 1)[1] if '\n' in line else ''
                merged[-1] += '\n>' + ('\n' + rest if rest.strip('> \n') else '')
                continue
            merged.append(line)
        lines = [l for l in merged if l.strip('> []!note\n') != '' or not l.startswith('> [!note]')]
        out = ''
        previous = None
        for line in lines:
            if previous is not None:
                tight = self.LISTY.match(previous) and self.LISTY.match(line)
                out += '\n' if tight else '\n\n'
            out += line
            previous = line.split('\n')[-1]
        return out

    # -- one note
    def write(self, doc, path):
        meta = doc.get('metadata') or {}
        made = zulu(meta.get('createdAt', '')) or datetime.datetime(2026, 1, 1, tzinfo=datetime.timezone.utc)
        edited = zulu(meta.get('lastModifiedAt', '')) or made
        title = name_of(doc) or path.stem
        body = self.join(self.lines(doc.get('content') or [], path))
        body = self.links(body, path).strip('\n')
        head = ['---', f"id: {str(doc['id']).upper()}", f'title: {json.dumps(title, ensure_ascii=False)}', f'created: {iso(made)}']
        if (doc.get('styling') or {}).get('fontFamily') in ('serif', 'newYork', 'newyork'):
            head.append('font: serif')
        old = self.existing.get(str(doc['id']).upper())
        if old and old != path and old.exists():
            old.unlink()
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text('\n'.join(head + ['---', '', body, '']), encoding='utf-8')
        os.utime(path, (edited.timestamp(), edited.timestamp()))
        self.report.note('notes written')
        for sub in self.subpages(doc):
            self.write(sub, self.paths[sub['id']][0])

    def subpages(self, block):
        for b in block.get('content') or []:
            if isinstance(b, dict):
                if b.get('type') == 'page':
                    yield b
                else:
                    yield from self.subpages(b)


def load_doc(source, cache, doc_id):
    cached = cache / f'{doc_id}.json'
    if cached.exists():
        return json.loads(cached.read_text())
    raw = source.json('/blocks', {'id': doc_id, 'maxDepth': -1, 'fetchMetadata': 'true'})
    data = raw.get('data', raw) if isinstance(raw, dict) else raw
    doc = data[0] if isinstance(data, list) else data
    cache.mkdir(parents=True, exist_ok=True)
    cached.write_text(json.dumps(doc))
    return doc


def under(parts, path):
    """Whether a note's folder path is `path` ("Personal/Archived Apple Notes") or inside it."""
    want = [safe(x).lower() for x in path.split('/') if x.strip()]
    return [x.lower() for x in parts[:len(want)]] == want


def collect(source, only=None, limit=None, skip=()):
    """`only` is one folder path to bring over; `skip` lists folder paths to leave out."""
    """[(folder path parts, doc id)] for the notes to bring over; daily notes use ('Daily',)."""
    found = []
    seen = set()

    def docs(**params):
        return dicts_with_id(source.json('/documents', params))

    def visit(folders, parts):
        for f in folders:
            here = parts + [safe(f['name'])]
            mine = {d['id'] for d in docs(folderId=f['id'])}
            below = set()
            for k in f['children']:
                below |= {d['id'] for d in docs(folderId=k['id'])}
            for d in docs(folderId=f['id']):
                if d['id'] in mine - below and d['id'] not in seen:
                    seen.add(d['id'])
                    found.append((here, d['id'], d))
            visit(f['children'], here)

    tree = folder_tree(source.json('/folders'))
    real = [f for f in tree if f['name'].lower() not in ('unsorted', 'trash', 'templates', 'daily notes', 'daily_notes', 'recently deleted')]
    top = only.split('/')[0].strip().lower() if only else None
    visit([f for f in real if not top or f['name'].lower() == top], [])
    for d in ([] if only else docs(location='unsorted')):
        if d['id'] not in seen:
            seen.add(d['id'])
            found.append((['Unsorted'], d['id'], d))
    for d in ([] if only else docs(location='templates')):
        found.append((['Templates'], d['id'], d))
    for d in ([] if only else docs(location='daily_notes', fetchMetadata='true')):
        found.append((['Daily'], d['id'], d))
    if only:
        found = [x for x in found if under(x[0], only)]
    found = [x for x in found if not any(under(x[0], k) for k in skip)]
    return found[:limit] if limit else found


def daily_date(item, doc):
    """The date of a daily note, wherever Craft says it."""
    for k in ('dailyNoteDate', 'date'):
        if isinstance(item.get(k), str) and DATE.fullmatch(item[k][:10]):
            return item[k][:10]
    for s in (name_of(item), name_of(doc)):
        m = DATE.search(s)
        if m:
            return m.group()
    return None


def run_import(source, out, update=False, only=None, limit=None, files=None, skip=()):
    out = pathlib.Path(out)
    cache = pathlib.Path(str(out) + '.cache')
    report = Report()
    if out.exists() and any(out.iterdir()) and not update:
        sys.exit(f'{out} is not empty. Use a new folder, or --update to replace notes this import made.')
    out.mkdir(parents=True, exist_ok=True)
    imp = Importer(source, out, cache, report, files)
    if update:
        for f in out.rglob('*.md'):
            m = re.search(r'^id: (\S+)', f.read_text(encoding='utf-8', errors='ignore')[:400], re.M)
            if m:
                imp.existing[m.group(1).upper()] = f
    work = []
    for parts, doc_id, item in collect(source, only, limit, skip):
        doc = load_doc(source, cache, doc_id)
        directory = out.joinpath(*parts)
        if parts == ['Daily']:
            date = daily_date(item, doc)
            if not date:
                report.note('daily note without a date, skipped', doc_id)
                continue
            doc['title'] = date
            if date in imp.daily:
                imp.daily[date].append(doc)
                report.note('two daily notes for one date (joined)', date)
                continue
            imp.daily[date] = [doc]
            path = directory / f'{date}.md'
            imp.used.add(str(path).lower())
            imp.paths[doc['id']] = (path, True)
            for child in imp.walk(doc.get('content') or []):
                if child.get('type') == 'page':
                    imp.place(child, directory / date)
                else:
                    imp.paths.setdefault(child.get('id'), (path, False))
            work.append((doc, path))
        else:
            work.append((doc, imp.place(doc, directory)))
    for date, docs in imp.daily.items():
        for extra in docs[1:]:
            docs[0]['content'] = (docs[0].get('content') or []) + [{'type': 'line', 'markdown': '*****'}] + (extra.get('content') or [])
    for doc, path in work:
        imp.write(doc, path)
    pathlib.Path(str(out) + '.report.txt').write_text(report.text(), encoding='utf-8')
    return report


def probe(source):
    """Prints the shape of what Craft returns: names and kinds, never values."""
    def shape(x, depth=0):
        if isinstance(x, dict):
            return {k: shape(v, depth + 1) for k, v in list(x.items())[:20]} if depth < 4 else 'object'
        if isinstance(x, list):
            return [shape(x[0], depth + 1)] if x else []
        return type(x).__name__
    print('folders:', json.dumps(shape(source.json('/folders')), indent=1)[:1500])
    docs = source.json('/documents', {'location': 'unsorted', 'fetchMetadata': 'true'})
    print('documents:', json.dumps(shape(docs), indent=1)[:1500])
    items = dicts_with_id(docs)
    if items:
        doc = source.json('/blocks', {'id': items[0]['id'], 'maxDepth': 1})
        print('blocks:', json.dumps(shape(doc), indent=1)[:2500])


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    sub.add_parser('probe')
    p = sub.add_parser('import')
    p.add_argument('--out', required=True)
    p.add_argument('--update', action='store_true')
    p.add_argument('--only', help='one Craft folder path, such as Church or "Personal/Archived Apple Notes"')
    p.add_argument('--skip', action='append', default=[], help='a Craft folder path to leave out (repeat for more)')
    p.add_argument('--limit', type=int)
    a = ap.parse_args()
    url = os.environ.get('CRAFT_API_URL')
    if not url:
        sys.exit('Set CRAFT_API_URL to your Craft API link (see --help).')
    api = API(url)
    if a.cmd == 'probe':
        return probe(api)
    r = run_import(api, a.out, a.update, a.only, a.limit, api.download, tuple(a.skip))
    print(r.text().split('Details')[0].rstrip())
    print(f'Report: {a.out}.report.txt')


if __name__ == '__main__':
    main()
