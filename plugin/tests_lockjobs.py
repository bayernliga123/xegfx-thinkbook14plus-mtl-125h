#!/usr/bin/env python3
"""Build the CPU model from live driver definitions. Run from either tree's checkout root."""
from pathlib import Path
import re
import signal
import sys
import subprocess
import tempfile

here = Path(__file__).resolve().parent
root = here.parents[1]


def sources(plugin):
    return {name: (plugin / name).read_text() for name in
            ('NVMTLEventSync.m', 'NVMTLObjects.m', 'nvmtl_vk.c', 'nvmtl_gfx_opt.h')}


def definition(src, name):
    # File-scope definitions end at the next unindented brace (or on their first line).
    match, = re.finditer(r'^(?:static |uint32_t |[-+] \()[^;\n{]*?\b' + name +
                          r'(?=[: (])[^;{]*\{', src, re.M)
    end = src.index('\n', match.end())
    if not src[match.end():end].rstrip().endswith('}'):
        end = src.index('\n}', end) + 2
    return src[match.start():end] + '\n'


def build(work, src, legacy=False):
    event, obj, vk = (src[k] for k in ('NVMTLEventSync.m', 'NVMTLObjects.m', 'nvmtl_vk.c'))

    def emit(name, text):
        (work / name).write_text(text)

    emit('gfx.h', src['nvmtl_gfx_opt.h'])
    emit('part.h', event[event.index('@interface NVMTLSubmissionPart'):event.index('@end', event.index('@interface NVMTLSubmissionPart'))+4])
    start = event.index('@interface NVMTLPendingSurfaceWrite')
    emit('writers.h', event[start:event.index('// WindowServer frame completion', start)])
    emit('jobs.h', '#define LEGACY 1\n' if legacy else
         ''.join(definition(vk, f) for f in ('nvmtl_surface_job_call', 'nvmtl_vk_surface_job_start', 'nvmtl_vk_surface_job_end')) +
         ''.join(definition(obj, f) for f in ('nvmtl_surface_jobs', 'nvmtl_surface_new_seed')) +
         ''.join(definition(event, f) for f in ('nvmtl_surface_writer_follows', 'nvmtl_lock_job_start', 'nvmtl_lock_job_end')))
    emit('publish.h', ''.join(definition(obj, f) for f in (
        'nvmtlSurfaceOut', 'nvmtlSurfaceOutDirtied:.*?bumpSeed', 'nvmtlY422SurfaceCopy')))
    finish = definition(event, 'nvmtlFinishExecution')
    # Stop after retirement, before unrelated device timing and client callbacks.
    emit('events.h', ''.join(definition(event, f) for f in (
        'nvmtl_gsub_finish', 'nvmtl_part_has_unmet_wait_locked', *([] if legacy else ['nvmtl_program_holds_locked', 'nvmtl_lock_jobs_at_commit']), 'nvmtl_foreign_sid_contains',
        'nvmtl_foreign_mark_pending', *(['nvmtl_lock_arm'] if legacy else []),
        'nvmtl_submit_ahead_cb', 'nvmtl_submit_ahead_queue_chain', 'nvmtl_gsub_ahead_pass1',
        'nvmtlReserveQueue', 'nvmtlEvaluateSurfaceWaitLocked', 'nvmtlSubmitWithEvents',
        'nvmtlAdvancePartAllowBlocking')) + finish[:finish.index('    double deviceStart')] + '    _executionDone = YES;\n}\n')
    start = event.index('@implementation NVMTLSubmissionPart')
    emit('dealloc.h', event[start:event.index('@end', start)+4])
    exe = work / 'model'
    subprocess.run(['clang', '-fobjc-arc', '-fblocks', '-Wall', '-Werror', '-Wno-unused-variable', '-Wno-unused-function', '-I', work,
                    here / 'tests_lockjobs.m', '-framework', 'Foundation', '-o', exe], check=True, timeout=15)
    return exe


# Each edit must have a unique site and a passing witness on unmodified sources.
edits = [
    ('one', 'if (part->lockJob) (void)nvmtl_vk_surface_job_end', 'if (0) (void)nvmtl_vk_surface_job_end'),
    ('one', 'part->lockJob = 0;', '/* leave handle live */'),
    ('copy', 'BOOL published = result == 0;', 'nvmtl_lock_job_end(part); BOOL published = result == 0;'),
    ('mixed', 'job_start(sids, n, written)', 'job_start(sids, n, n)'),
    ('one', 'job_start(sids, n, written)', 'job_start(sids, n, n-written)'),
    ('mixed', 'job_start(sids, n, written)', 'job_start(sids, n-1, written)'),
    ('read', 'if (cb->_surfUse) for', 'if (0) for'),
    ('alias', 'if (buf[i] == sid) return 0;', 'if (buf[i] == sid) continue;'),
    ('copy', 'if (!t->_y422Surf || ', 'if (YES || '),
    ('copy', 'r->_y422Seed = before[k] + 1u; continue;', 'continue;'),
    ('cleared', 'nvmtl_surface_writer_follows(r, before[k]);', ''),
    ('cleared', 'nvmtl_surface_starting[nvmtl_surface_writer_key(own[k])] = @(before[k]);', '(void)0;'),
    ('cleared', '@(before[k]);\n        nvmtl_cb_unlock();\n', '@(before[k]);\n'),
    ('one', 'const BOOL held = nvmtl_program_holds_locked(cb);', 'const BOOL held = YES;'),
    ('own', 'const BOOL held = nvmtl_program_holds_locked(cb);', 'const BOOL held = NO;'),
    ('enqueue', 'if (!b->_committed) return YES;', ''),
    ('earlier', 'if (nvmtl_part_has_unmet_wait_locked(b->_parts[i])) return YES;', '(void)i;'),
    ('chunks', 'w << 16 | (uint64_t)job << 32', 'w << 16'),
    ('chunks', 'writes <= at ? 0u', 'writes <= at ? 1u'),
    ('chunks', 'sids[at + k] << (k & 1u', 'sids[k] << (k & 1u'),
    ('partial', 'if (!got) break;', 'if (!got) return 0;'),
    ('own', 'if (haveEv < part->value && (!nvmtl_evfold_on()', 'if (NO && (!nvmtl_evfold_on()'),
    ('earlier', 'if (!nvmtl_submit_ahead_cb(cbs[idx])) break;', '(void)nvmtl_submit_ahead_cb(cbs[idx]);'),
    ('enqueue', '                stopQueue = (batchN == 0);', '                idx++; continue;'),
    ('reject', 'nvmtl_ws_part_foreign_release(part); nvmtl_lock_job_end(part);', 'nvmtl_ws_part_foreign_release(part);'),
    ('batch-reject', 'nvmtl_lock_job_end(batchPart[k]);', 'nvmtl_lock_job_end(batchPart[0]);'),
    ('retire', 'nvmtl_lock_job_end(p);', ''),
    ('abandon', 'nvmtl_lock_job_end(self);', ''),
    ('sync', 'nvmtl_lock_job_start(self, part);', ''),
    ('batch', 'nvmtl_lock_job_start(batchCb[k], batchPart[k]);', 'nvmtl_lock_job_start(batchCb[0], batchPart[0]);'),
    ('one', 'bumpSeed && !nvmtl_noseed() && nvmtl_surface_jobs()', 'bumpSeed && !nvmtl_noseed() && NO'),
    ('copy', 'out && nvmtl_surface_jobs()', 'out && NO'),
    ('stale', 'if (r->_surfSeed != before[k]) continue;', ''),
    ('one', 'JOB_END | count << 8 | (uint64_t)job << 32', 'JOB_END | count << 8'),
    ('off', 'if (!(done >> 31) && !failed)', 'if (0)'),
    ('seed-failure', 'if (!(done >> 31) && !failed)', 'if (!(done >> 31))'),
    ('unmarked', 'if (!(done & 1u))', 'if (!done)'),
]


def cases(exe):
    r = subprocess.run([exe], capture_output=True, text=True, timeout=10)
    result = {case: state for state, case in map(str.split, r.stdout.splitlines())}
    assert result and r.returncode == int('FAIL' in result.values()), (r.returncode, r.stderr[-500:])
    return result, r.stderr


def mutations(work, src, exe):
    baseline, _ = cases(exe)
    old, log = cases(build(work, sources(Path(sys.argv[2])), legacy=True))
    assert old == {c: 'PASS' if c == 'empty' else 'FAIL' for c in baseline}
    for case in ('earlier', 'enqueue'):
        assert f'FAIL {case}: s->plan->ready' in log
    assert 'FAIL copy: !completion' in log
    print('old failed:', ' '.join(c for c in old if old[c] == 'FAIL'), flush=True)
    for i, (case, before, after) in enumerate(edits, 1):
        assert baseline[case] == 'PASS', case
        files = [name for name in src if before in src[name]]
        assert len(files) == 1 and src[files[0]].count(before) == 1, (before, files)
        name = files[0]
        changed = dict(src)
        changed[name] = src[name].replace(before, after)
        result, log = cases(build(work, changed))
        assert result.keys() == baseline.keys() and result[case] == 'FAIL', (case, before, log[-500:])
        print(i, case, before, flush=True)


if __name__ == '__main__':
    signal.alarm(58)
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        work = Path(tmp)
        src = sources(here)
        exe = build(work, src)
        if len(sys.argv) == 3 and sys.argv[1] == '--mutations':   # and the plugin folder of the last release
            mutations(work, src, exe)
        else:
            raise SystemExit(subprocess.run([exe], timeout=10).returncode)
