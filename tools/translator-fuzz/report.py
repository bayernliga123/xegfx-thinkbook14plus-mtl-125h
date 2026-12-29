"""report.py <dir>...: totals of one or more runs (each dir holds res/, found/ and red/), as Markdown"""
import collections, glob, json, os, sys
c, finds, n = collections.Counter(), {}, 0
for d in sys.argv[1:]:
    for f in glob.glob(d + '/res/ci/w*.json'):
        c.update(json.load(open(f))['c']); n += 1
    for f in glob.glob(d + '/found/ci/*/*/info.json') + glob.glob(d + '/red/ci/*/info.json'):
        i = json.load(open(f)); k = (i['cls'], i['key']); finds[k] = min(finds.get(k, 1 << 30), i.get('reduced_size', i['size']))
def t(p, k): return sum(v for m, v in c.items() if m.startswith(p + ' ') and m.split(' ', 2)[2] == k)
rows = (('right', 'ok'), ('wrong result', 'wrong'), ('refused', 'refused'), ('translator crash', 'tcrash'), ('too slow', 'slow'), ('module not valid', 'valerr'))
print('### Random programs: %d workers\n\n| Profile | Programs | %s |\n|%s' % (n, ' | '.join(r[0] for r in rows), '---|' * (len(rows) + 2)))
for p, name in (('a', 'a mix'), ('b', 'b control flow'), ('c', 'c floating point'), ('d', 'd memory layouts')):
    print('| %s | %d | %s |' % (name, t(p, 'programs'), ' | '.join(str(t(p, k)) for _, k in rows)))
wrong = sorted((s, k) for (cls, k), s in finds.items() if cls == 'wrong')
if wrong: print('\nWrong results, smallest first: ' + ', '.join('%s (%d bytes)' % (k, s) for s, k in wrong[:40]))
top = sorted(((v, k[4:]) for k, v in c.items() if k.startswith('msg ')), reverse=True)[:12]
if top: print('\n```\n%s\n```' % '\n'.join('%d %s' % (v, k[:170]) for v, k in top))
if wrong: print('::warning::%d programs gave a wrong result' % len(wrong), file=sys.stderr)
