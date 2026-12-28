#!/usr/bin/python3
"""Prints the last events of the HDMI head (XeGfxIntelFB 0.9.56 or newer). No sudo.  hdmi-events.py [raw file]"""
import plistlib, struct, subprocess, sys, time

STATE = ['no link', 'debouncing', 'connected', 'mode switch', 'sleeping']
EDID = ['ok', 'pin went low', 'bus busy', 'timeout', 'bus error', 'invalid', 'more blocks']
WHY = {1: 'unplugged (hot plug pin low)', 2: 'unhealthy', 3: 'stalled', 4: 'power change', 5: 'driver stops'}
CODE = {2: 'no usable mode', 3: 'scanout memory'}
DROP = {1: 'offline list was old', 2: 'state changed before the list', 3: 'online list was old', 4: 'state changed after the list'}
SOURCE = ['PLL', 'port clock', 'PHY lanes', 'port', 'DDI', 'transcoder', 'clock select', 'pipe', 'plane', 'power wells', 'DC state', 'UNDERRUN']
REG = {0x45404: 'power wells', 0x70008: 'pipe A', 0x60400: 'panel DDI', 0x640e0: 'panel clock', 0x46000: 'CDCLK', 0x45504: 'DC state',
       0x71008: 'pipe B', 0x71180: 'plane B', 0x64100: 'DDI B', 0x64104: 'port B', 0x641e0: 'PLL B', 0x64130: 'port clock B', 0x64108: 'PHY lanes B',
       0x61400: 'transcoder B', 0x46144: 'clock select B', 0x71058: 'pipe B status', 0x71040: 'frame counter'}

def scr(v): return {0: '', 0xffff: ', descrambling not reported within 200 ms'}.get(v, ', descrambling after %d ms' % (v - 1))
def ret(v): return 'ok' if v == 0 else 'error %#x' % v
def reg(b, c): return '%s %#x = %#x' % (REG.get(b, 'register'), b, c) if b else 'link stages gone'
def pin(a, b):
    if a == 0xffffffff: return 'bus dead'
    return 'pin %s, detection %s, pulse seen: %s  (%#x %#x)' % ('HIGH' if a >> 17 & 1 else 'low', 'on' if b & 0x80 else 'OFF',
            {0: 'none', 1: 'short', 2: 'long', 3: 'both'}[b >> 4 & 3], a, b)
def why(a, b, c):
    r = a & 0xff
    t = WHY.get(r, '?%d' % r)
    if r == 2: t += ': ' + reg(b, c)
    if r == 3: t += ': frame counter %d' % c
    return t + (', QUARANTINED' if a & 0x100 else '') + (', clean-up waits for the GPU' if a & 0x200 else '')
def fail(a, b, c):
    k, step = a & 0xff, a >> 8
    if k == 1: return 'EDID: ' + EDID[min(b, 6)]
    if k == 5: return 'refused: ' + (' '.join(n for bit, n in ((1, 'quarantined'), (2, 'memory pinned'), (4, 'old stages left')) if b & bit) or 'pin low')
    if k == 4: return 'engine step %d, %s' % (step, reg(b, c) if b else 'no register') if step else 'SCDC (scrambling) refused by the display'
    return CODE.get(k, '?%d' % k)
def sink(a, b, c):
    if not a >> 24 & 1: return 'the display does not answer on SCDC (%d relinks so far)' % b
    cfg, scr, fl = a & 0xff, a >> 8 & 0xff, a >> 16 & 0xff
    return 'scrambling %s, clock 1/40 %s, descrambler %s, clock %s, channels locked %d of 3  (%02x %02x %02x, %d relinks so far)' % (
        'on' if cfg & 1 else 'LOST', 'on' if cfg & 2 else 'LOST', 'on' if scr & 1 else 'off', 'seen' if fl & 1 else 'NOT seen',
        bin(fl >> 1 & 7).count('1'), cfg, scr, fl, b)
def source(a, b, c):
    return 'all as at link-up' if not a else 'CHANGED: ' + ', '.join(n for i, n in enumerate(SOURCE) if a >> i & 1) + '; ' + reg(b, c)

EV = {
 1: ('head started', pin), 2: ('PLUG', pin), 3: ('UNPLUG', pin), 4: ('bring-up begins', None), 5: ('EDID', lambda a, b: '%s, %d bytes' % (EDID[min(a, 6)], b)),
 6: ('LINK UP', lambda a, b, c: '%dx%d, %.2f MHz' % (a >> 16, a & 0xffff, b / 1000) + scr(c)), 7: ('BRING-UP FAILED', fail), 8: ('LINK DOWN', why),
 9: ('published online', lambda a, b, c: 'mode %d, audio %s, #%d' % (a, 'ready' if b else 'NOT ready', c)), 10: ('published offline', lambda a, b, c: '#%d' % c),
 11: ('publish DROPPED', lambda a, b, c: '%s, #%d' % (DROP.get(a, a), c)), 12: ('IOGraphics told', None),
 13: ('IOGraphics NOT told yet', lambda: 'callback disabled, kept'), 14: ('IOGraphics NOT told', lambda: 'no callback'),
 15: ('callback registered', ret), 16: ('callback removed', None), 17: ('callback', lambda a, b: ('enabled' if a else 'disabled') + (', kept change sent' if b else '')),
 18: ('WindowServer opens the head', ret), 19: ('IOGraphics looks at the head', lambda a: 'online' if a else 'offline'),
 20: ('power asked', lambda a: {0: 'off', 1: 'doze', 2: 'on'}.get(a, a)), 21: ('power change', lambda a, b: ('on' if a else 'off') + (', system sleep' if b else ', display only')),
 22: ('mode switch', lambda a, b: 'mode %d %s' % (a, 'ok' if b else 'FAILED')), 23: ('hot plug pulse', pin), 24: ('odd reading, link kept', why),
 25: ('display says', sink), 26: ('RELINK', lambda a, b: {1: 'begins', 2: 'ok', 3: 'failed', 4: 'put off, a frame was being drawn', 5: 'only the settings written again', 6: 'the settings could not be written'}.get(a, str(a)) + scr(b)), 27: ('our side', source),
 28: ('IOGraphics has not looked at the head, told again', lambda a: a),
}

def decode(d):
    if len(d) < 16 or d[:4] != b'XHE1': sys.exit('not an event log')
    size, have, total, now = struct.unpack_from('<HHII', d, 4)
    base = time.time() - time.clock_gettime(time.CLOCK_UPTIME_RAW)   # the driver's clock; for a raw file only the uptime is right
    if size != 24 or len(d) < 16 + have * size: sys.exit('unknown format')
    print('%d events since the start, the last %d. Uptime stands still in sleep: times before the last sleep are too late by its length. Written at %.3f s.' % (total, have, now / 1000))
    for i in range(have):
        first, last, code, state, count, *abc = struct.unpack_from('<IIBBHIII', d, 16 + i * size)
        t = base + first / 1000
        name, f = EV.get(code, ('event %d' % code, lambda a, b, c: '%#x %#x %#x' % (a, b, c)))
        s = '%s.%03d %9.3f s  [%-11s] %s%s' % (time.strftime('%H:%M:%S', time.localtime(t)), t % 1 * 1000, first / 1000,
            STATE[state] if state < 5 else state, name, ': ' + str(f(*abc[:f.__code__.co_argcount])) if f else '')
        print(s + ('   x%d until %.3f s' % (count, last / 1000) if count > 1 else ''))

if len(sys.argv) > 1: decode(open(sys.argv[1], 'rb').read())
else:
    p = subprocess.run(['/usr/sbin/ioreg', '-a', '-r', '-d', '1', '-c', 'XeGfxHDMIFramebuffer'], capture_output=True).stdout
    heads = plistlib.loads(p) if p.strip() else []
    if not heads: sys.exit('no HDMI head: the start-up script has not finished')
    if 'XIFBHDMIEvents' not in heads[0]: sys.exit('no XIFBHDMIEvents: XeGfxIntelFB older than 0.9.56')
    decode(heads[0]['XIFBHDMIEvents'])
