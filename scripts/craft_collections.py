#!/usr/bin/env python3
"""Writes each Craft collection to a CSV file, for a database or spreadsheet app. Only reads Craft.

    export CRAFT_API_URL='https://connect.craft.do/links/.../api/v1'
    craft_collections.py OUT_DIR

One CSV per collection (first column is the item's title), plus "Fields.txt"
listing each column's Craft type and, for selects, its options, so the fields in
the database can be made to match before importing. Item text is never printed.
"""
import csv, os, pathlib, sys
sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import craft_import as ci


def cell(value):
    if value is None:
        return ''
    if isinstance(value, list):
        return ', '.join(cell(v) for v in value)
    if isinstance(value, dict):
        return str(value.get('title') or value.get('name') or value.get('value') or value)
    if isinstance(value, bool):
        return 'true' if value else 'false'
    return str(value)


def body(blocks):
    """The text written inside an item, if it has any."""
    return '\n'.join(b.get('markdown', '') for b in blocks or [] if isinstance(b, dict) and b.get('markdown'))


def main():
    if len(sys.argv) != 2 or not os.environ.get('CRAFT_API_URL'):
        sys.exit(__doc__)
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    api = ci.API(os.environ['CRAFT_API_URL'])
    notes = []
    for coll in api.json('/collections')['items']:
        schema = api.json(f"/collections/{coll['id']}/schema", {'format': 'schema'})
        props = schema['properties']
        items = api.json(f"/collections/{coll['id']}/items", {'maxDepth': -1})['items']
        has_body = any(body(i.get('content')) for i in items)
        columns = ['Name'] + [p['name'] for p in props] + (['Body'] if has_body else [])
        name = ci.safe(coll['name'])
        with open(out / f'{name}.csv', 'w', newline='', encoding='utf-8') as f:
            w = csv.writer(f)
            w.writerow(columns)
            for item in items:
                values = item.get('properties') or {}
                row = [item.get('title') or item.get('name') or ''] + [cell(values.get(p['key'], False if p['type'] == 'boolean' else None)) for p in props]
                if has_body:
                    row.append(body(item.get('content')))
                w.writerow(row)
        notes.append(f"{coll['name']}: {len(items)} items (Craft says {coll['itemCount']})")
        notes.append('  Name: text (the item title)')
        for p in props:
            line = f"  {p['name']}: {p['type']}"
            if p.get('options'):
                line += ' — options: ' + ', '.join(o['name'] for o in p['options'])
            notes.append(line)
        if has_body:
            notes.append('  Body: long text (what is written inside each item)')
        notes.append('')
        print(f'{name}.csv: {len(items)} rows')
    (out / 'Fields.txt').write_text('\n'.join(notes), encoding='utf-8')


if __name__ == '__main__':
    main()
