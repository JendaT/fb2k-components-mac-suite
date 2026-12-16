#!/usr/bin/env python3
"""Turn a component CHANGELOG.md into the site's release timeline HTML.

Usage: changelog_html.py <changelog.md> <tag-prefix> <tags-file> [--open N]
Only versions with a release tag are shown. "### Technical" groups are left out
(developer notes). The newest N releases are open, older ones fold into <details>.
"""
import html, re, sys
from datetime import date

def inline(s):
    s = html.escape(s, quote=False)
    s = re.sub(r'`([^`]+)`', r'<code>\1</code>', s)
    s = re.sub(r'\*\*(.+?)\*\*', r'<b>\1</b>', s)
    s = re.sub(r'\[([^\]]+)\]\((https?://[^)\s]+)\)', r'<a href="\2">\1</a>', s)
    s = re.sub(r'(?<![\w/])@([A-Za-z0-9-]{2,39})\b', r'<a href="https://github.com/\1">@\1</a>', s)
    return s

def nice(d):
    try:
        y, m, dd = map(int, d.split('-'))
        return f"{dd} {date(y, m, dd):%b} {y}"
    except ValueError:
        return d

def parse(text):
    rels, cur, grp = [], None, None
    for line in text.splitlines():
        m = re.match(r'^## \[([^\]]+)\]\s*-\s*(\S+)', line)
        if m:
            cur = {'v': m.group(1), 'd': m.group(2), 'intro': [], 'groups': []}
            rels.append(cur); grp = None; continue
        if cur is None:
            continue
        m = re.match(r'^### (.+)', line)
        if m:
            grp = {'name': m.group(1).strip(), 'items': []}
            cur['groups'].append(grp); continue
        if not line.strip():
            continue
        m = re.match(r'^(\s*)- (.*)', line)
        if m and grp is not None:
            depth = 1 if len(m.group(1)) >= 2 else 0
            grp['items'].append(('li', depth, m.group(2)))
            continue
        m = re.match(r'^\*\*([^*]+)\*\*\s*$', line.strip())
        if m and grp is not None:
            grp['items'].append(('sub', 0, m.group(1))); continue
        if grp is None:
            cur['intro'].append(line.strip())
        else:
            grp['items'].append(('p', 0, line.strip()))
    return rels

def items_html(items):
    out, open_ul, open_sub = [], False, False
    for kind, depth, text in items:
        if kind == 'li':
            if depth == 1 and out and out[-1].endswith('</li>'):
                out[-1] = out[-1][:-5]
                out.append(f'<ul><li>{inline(text)}</li></ul></li>')
                continue
            if depth == 1 and out and out[-1].endswith('</ul></li>'):
                out[-1] = out[-1][:-10] + f'<li>{inline(text)}</li></ul></li>'
                continue
            if not open_ul:
                out.append('<ul>'); open_ul = True
            out.append(f'<li>{inline(text)}</li>')
        else:
            if open_ul:
                out.append('</ul>'); open_ul = False
            tag = 'h5' if kind == 'sub' else 'p'
            out.append(f'<{tag}>{inline(text)}</{tag}>')
    if open_ul:
        out.append('</ul>')
    return ''.join(out)

def main():
    path, prefix, tagsfile = sys.argv[1:4]
    n_open = int(sys.argv[sys.argv.index('--open') + 1]) if '--open' in sys.argv else 1
    tags = set(open(tagsfile).read().split())
    rels = [r for r in parse(open(path, encoding='utf-8').read()) if f'{prefix}{r["v"]}' in tags]
    out = []
    for i, r in enumerate(rels):
        body = ''.join(f'<p>{inline(p)}</p>' for p in r['intro'])
        for g in r['groups']:
            if g['name'].lower().startswith('technical'):
                continue
            body += f'<h4>{html.escape(g["name"])}</h4>' + items_html(g['items'])
        inner = body if i < n_open else f'<details><summary>Show changes</summary>{body}</details>'
        out.append(f'<div class="rel" id="v{html.escape(r["v"])}"><div><div class="v x">{html.escape(r["v"])}</div>'
                   f'<div class="dt">{nice(r["d"])}</div></div><div>{inner}</div></div>')
    sys.stdout.write('\n'.join(out) + '\n')
    sys.stderr.write(f'{len(rels)} releases\n')

if __name__ == '__main__':
    main()
