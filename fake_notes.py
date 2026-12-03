#!/usr/bin/env python3
"""Writes a folder of invented notes for the mockup. Everything here is made up.

usage: fake_notes.py [output-folder]   (replaces the folder; default ./Notes)
"""
import datetime, json, os, pathlib, re, shutil, sys, uuid, zlib
from urllib.parse import quote

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).parent / 'Notes')


def safe(title):
    return title.replace('/', '-').replace(':', '-')


def dates(path, title):
    """Invented, steady dates for when a note was made and last edited."""
    seed = zlib.crc32(str(path.relative_to(ROOT)).encode())
    last = datetime.datetime(2026, 11, 30, 17, 0, tzinfo=datetime.timezone.utc)
    dated = re.search(r'\d{4}-\d{2}-\d{2}', str(path.relative_to(ROOT)))
    if dated:
        made = datetime.datetime.fromisoformat(dated.group() + 'T15:00:00+00:00')
    else:
        made = last - datetime.timedelta(days=5 + seed % 200, hours=seed % 7)
    made = min(made, last)
    edited = made + (last - made) * ((seed >> 8) % 101 / 100)
    return made, edited


def page(folder, title, body='', starred=False, subs=()):
    """One page file; `subs` become files in a folder of the same name."""
    name = safe(title)
    folder.mkdir(parents=True, exist_ok=True)
    links = []
    for sub in subs:
        sub_name = page(folder / name, *sub)
        links.append(f'[{sub[0]}]({quote(name)}/{quote(sub_name)}.md)')
    body = body.strip('\n')
    if '{subpages}' in body:
        body = body.replace('{subpages}', '\n\n'.join(links))
    elif links:
        body = '\n\n'.join(filter(None, [body, '\n\n'.join(links)]))
    front = ['---', f'id: {str(uuid.uuid4()).upper()}', f'title: {json.dumps(title, ensure_ascii=False)}']
    file = folder / f'{name}.md'
    made, edited = dates(file, title)
    front.insert(2, 'created: ' + made.strftime('%Y-%m-%dT%H:%M:%SZ'))
    if starred:
        front.append('starred: true')
    file.write_text('\n'.join(front + ['---', '', body, '']), encoding='utf-8')
    os.utime(file, (edited.timestamp(), edited.timestamp()))
    return name


WEEK_BODY = '''
*First week of the month? Plan the all-hands topic.*

*Last week of the month? Send the monthly summary.*

*****

#### Tasks

{tasks}

*****

{subpages}

*****

#### Quick Notes

{notes}
'''


def completed(*tasks):
    """The section finished tasks move to, noting the heading each came from."""
    lines = [f'- [x] {text} <!-- from: {origin} -->' for text, origin in tasks]
    return '\n\n#### Completed\n\n' + '\n'.join(lines)


def week(date, tasks, notes, one_on_ones, calls, done=()):
    subs = [
        ('Priorities', '- Ship the onboarding checklist\n- Draft the Q1 budget\n- Hire a second designer' if tasks else ''),
        ('SLT/ELT',),
        ('Issues',),
        ('Departmental Meetings', '', False, [
            ('Marketing Sync', '### Campaign review\n\n- Newsletter open rate held steady\n- Landing page test starts next week'
             + ('\n\n- [ ] Plan the landing page test\n  - [ ] Draft two headlines\n  - [ ] Pick the audience' if tasks else '')),
            ('Engineering Sync',),
        ]),
        ('1:1s', one_on_ones),
        ('BOMs',),
        ('Notes to Self',),
        ('Notes from Slack',),
        ('One-off Calls', calls),
    ]
    body = WEEK_BODY.replace('{tasks}', tasks).replace('{notes}', notes)
    if done:
        body = body.rstrip('\n') + completed(*done)
    page(ROOT / 'Work' / 'Weekly', f'Week of {date}', body, False, subs)


# Invented daily notes, one file per day.
DAILY = {
    '2026-11-30': 'A clear morning. Start the week with the vendor proposal.\n\n- [ ] Walk at lunch <!-- due: 2026-11-30 -->',
    '2026-11-27': '### Reflection\n\nA slow Friday was a good chance to tidy up loose ends.',
    '2026-11-24': '- Finished the portfolio rubric\n- Called an old friend',
    '2026-11-18': 'The offsite agenda finally fits on one page.',
    '2026-11-05': '> Write down what surprised you.\n\nHow quickly the team settled into the new schedule.',
}


def media_note():
    """A note showing a video, a file kept with it and a link in a sentence."""
    folder = ROOT / 'School' / 'Video and files' / '_files'
    if (ROOT / 'School' / 'Video and files.md').exists():
        return
    folder.mkdir(parents=True, exist_ok=True)
    (folder / 'Pilot outline.txt').write_text('Pilot outline\n\n1. Cold open\n2. One story\n3. A question to take away\n', encoding='utf-8')
    page(ROOT / 'School', 'Video and files',
         'A link on its own line becomes a player.\n\nhttps://www.youtube.com/watch?v=aqz-KE-bpKQ\n\n'
         'One [inside a sentence](https://www.youtube.com/watch?v=aqz-KE-bpKQ) stays a link.\n\n'
         '[Pilot outline.txt](Video%20and%20files/_files/Pilot%20outline.txt)')


def main():
    if ROOT.exists():
        shutil.rmtree(ROOT)

    week('2026-11-22',
         '- [ ] Review the vendor proposal <!-- due: 2026-11-30 -->\n- [ ] Send Jordan the updated roadmap <!-- due: 2026-12-02 -->',
         '### Roadmap thoughts\n\nThe plan holds up if we move the reporting work into January. '
         'That frees two weeks for onboarding, which is where most of the friction is.\n\n'
         'Worth confirming the dates with the whole team before announcing anything.',
         '### Jordan, November 23\n\n- Onboarding checklist is nearly done\n- Wants feedback on the welcome email\n'
         '- Blocked on access to the analytics dashboard, which should be sorted by Friday once the new permissions are in place\n\n'
         'Follow up next week.\n\n- [ ] Send Jordan notes on the welcome email\n\n*****\n\n### Sam, November 25\n\n#### Hiring\n\nTwo strong designer candidates. '
         'Portfolio reviews are scheduled.\n\n#### Tooling\n\nProposed moving the design files into one shared library.\n\n- [ ] Share the portfolio rubric with Sam',
         '### Vendor intro call\n\n- Pricing is per seat\n- Trial available for 30 days\n- Ask about data export\n\n- [ ] Ask the vendor about data export',
         [('Post agenda for Tuesday', 'Tasks')])
    week('2026-11-15',
         '',
         '### Offsite\n\nKeep the agenda short and leave the afternoon open.',
         '### Jordan, November 16\n\n- First draft of the checklist reviewed\n- Agreed to cut it from 22 steps to 10',
         '### Partner check-in\n\n- Renewal is on track',
         [('Close out the October numbers', 'Tasks'), ('Book the offsite room', 'Tasks')])
    week('2026-11-08', '', 'Quiet week.',
         '### Sam, November 11\n\n- Portfolio template shared', '')

    page(ROOT / 'Work', 'Work Tasks',
         '- [ ] Update the team handbook <!-- due: 2026-11-24 -->\n- [ ] Review open roles' + completed(('Renew the domain', '')), True)
    page(ROOT / 'Work', 'Quick Captures', '- Idea: a one-page onboarding map\n- Article to read on async meetings')

    page(ROOT / 'Church', 'Church Tasks', '- [ ] Confirm Sunday’s speakers <!-- due: 2026-12-04 -->\n- [ ] Print the activity sign-up', True)
    page(ROOT / 'Church' / 'Meetings', 'Council 2026-11-22',
         '### Agenda\n\n- Welcome\n- Upcoming service project\n- Assignments\n\n- [ ] Gather tools for the service project <!-- due: 2026-12-05 -->')
    page(ROOT / 'Church' / 'Meetings', 'Council 2026-11-08', '- Reviewed the winter calendar')
    page(ROOT / 'Church' / 'Talks', 'Talk draft: Gratitude',
         '## Opening\n\nStart with a small, ordinary moment.\n\n> [!note]\n> **Before speaking**\n>\n> A few reminders that run long enough to wrap onto a second line in a narrow window, so the shading can be judged.\n>\n> - Slow down\n> - Look up\n\n> Gratitude changes what we notice.\n\n## Closing\n\nOne invitation, simply stated.')

    page(ROOT / 'School', 'School Tasks', '- [ ] Grade week 10 projects <!-- due: 2026-12-01 -->\n- [ ] Post office hours <!-- due: 2026-11-30 -->', True)
    page(ROOT / 'School', 'Course Ideas', '', False, [
        ('Podcasting 101', '- Record a 3-minute pilot\n- Peer review in pairs'),
        ('Guest Speakers', '- A local producer\n- An alumni panel\n\n- [ ] Invite the alumni panel'),
    ])

    family = ROOT / 'Family'
    page(family, 'Family Tasks', '- [ ] Book the dentist for the kids <!-- due: 2026-12-04 -->\n- [ ] Buy a card for Grandma' + completed(('Sign the permission slip', '')), True)
    page(family, 'Holiday plans', '### Dinner\n\n- Host at our place\n- Everyone brings a side\n\n- [ ] Send the invitations <!-- due: 2026-12-06 -->')
    page(family / 'Trips', 'Winter trip', '- Leave Friday morning\n- Cabin has no wifi\n\n- [ ] Pack the snow gear')
    page(family, 'Gift ideas', '- A board game for game night\n- A framed photo for Grandma')

    personal = ROOT / 'Personal'
    page(personal, 'Personal Tasks', '- [ ] Schedule the car service <!-- due: 2026-12-03 -->' + completed(('Order printer ink', '')), True)
    page(personal, 'Links', 'See [Work Tasks](../Work/Work%20Tasks.md) and [Course Ideas](../School/Course%20Ideas.md).')
    page(personal / 'Apps', 'App ideas', '- A tiny habit tracker\n- A recipe card keeper\n\n- [ ] Sketch the habit tracker')
    page(personal / 'Blog' / '01 Draft', 'Learning to see', 'A first draft about paying attention.')
    page(personal / 'Blog' / '02 Ready', 'The long walk', 'Some problems get smaller around the second mile.')
    (personal / 'Blog' / '03 Published').mkdir(parents=True, exist_ok=True)
    for title in ['Garden notes', 'Gift list', 'Packing list', 'Paint colors', 'Books to borrow']:
        page(personal / 'Archived Apple Notes', title, f'An old note: {title.lower()}.')

    log = '\n\n'.join(f'### Week {n}\n\n- Read for twenty minutes\n- Walked after lunch\n- Planned the next day'
                      for n in range(1, 13))
    page(personal, 'Habit log', log + '\n\n### Week 13\n\n- Finally repaired the bicycle chain\n- Planned the next day')

    for day, text in DAILY.items():
        page(ROOT / 'Daily', day, text)

    media_note()

    page(ROOT / 'Recordings', 'Recording 2026-11-27',
         '### Summary\n\nTry a shorter Monday meeting and see whether anyone misses the extra half hour.')

    empty = [(t,) for t in ['Priorities', 'SLT/ELT', 'Issues', 'Departmental Meetings', '1:1s', 'BOMs',
                            'Notes to Self', 'Notes from Slack', 'One-off Calls']]
    body = WEEK_BODY.replace('{tasks}', '- [ ] Review last week’s open items').replace('{notes}', '')
    page(ROOT / 'Templates', 'Weekly Template', body, False, empty)

    print('wrote', sum(1 for _ in ROOT.rglob('*.md')), 'invented pages to', ROOT)


if __name__ == '__main__':
    main()
