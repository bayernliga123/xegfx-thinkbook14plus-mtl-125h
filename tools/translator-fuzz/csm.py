"""csmith(seed, profile) -> a C++ source in the same shape as gen.py's: kernel k over (a, b, o, c)"""
import random, re, subprocess

CSH = r'''#include <stdint.h>
#include <limits.h>
#include <float.h>
typedef unsigned char uchar; typedef unsigned int uint; typedef unsigned long ulong;
#ifdef NATIVE
#define DEVICE
#define CONSTANT
#else
#define DEVICE __attribute__((address_space(1)))
#define CONSTANT __attribute__((address_space(2)))
#endif
#define fabsf __builtin_fabsf
#define fabs __builtin_fabs
#define assert(x) ((void)0)
#define STATIC static
#define LOG_INDEX
#define LOG_EXEC
#define UNDEFINED(v) (v)
#define FUNC_NAME(x) (safe_##x)
#include "safe_math.h"
#define _CSMITH_BITFIELD(x) (((x)>32)?((x)%32):(x))
#define transparent_crc(v, n, f) fold((ulong)(v))
#define transparent_crc_bytes(p, s, n, f) { uint t_ = 0; __builtin_memcpy(&t_, (p), (s) < 4 ? (s) : 4); fold(t_); }
'''

def csmith(seed, prof):
    r = random.Random(seed)
    cmd = ['csmith', '--seed', str(seed), '--no-volatiles', '--no-volatile-pointers', '--no-argc', '--no-builtins',
           '--max-funcs', str(r.randint(2, 6)), '--max-block-depth', str(r.randint(2, 4)), '--max-expr-complexity', str(r.randint(2, 6)),
           '--max-block-size', str(r.randint(2, 5)), '--max-array-dim', str(r.randint(1, 3)), '--max-array-len-per-dim', str(r.randint(3, 8))]
    if prof == 'a': cmd.append('--no-pointers')
    if prof == 'c': cmd.append('--float')
    src = subprocess.run(cmd, capture_output=True, text=True, timeout=20).stdout
    src = src.replace('(void*)0', '0')
    try:
        head, rest = src.split('/* --- GLOBAL VARIABLES --- */')
        glob, rest = rest.split('/* --- FORWARD DECLARATIONS --- */')
        rest = rest.split('/* --- FUNCTIONS --- */')[1]
        funcs, main = re.split(r'^int main *\(', rest, flags=re.M)
    except ValueError:
        return None
    types = head.split('#include "csmith.h"')[1]
    types = types.replace('static long __undefined;', '')
    body = main.split('{', 1)[1].split('platform_main_end')[0]
    body = body.replace('platform_main_begin();', '').replace('crc32_gentab();', '').replace('int print_hash_value = 0;', '')
    body = re.sub(r'^\s*if \(argc == 2.*$', '', body, flags=re.M)
    body = re.sub(r'^\s*if \(print_hash_value\) .*$', '', body, flags=re.M)
    glob = re.sub(r'^static ', '', glob, flags=re.M)
    funcs = re.sub(r'^static ', '  ', funcs, flags=re.M)
    # runtime values into the plain integer globals, so that the program cannot be computed at compile time
    mix = []
    for m in re.finditer(r'^(u?int(?:8|16|32|64)_t) (g_\d+) = [^{&]*;', glob, flags=re.M):
        if r.random() < .8:
            mix.append('  %s ^= (%s)(b[%d] >> %d)%s;' % (m.group(2), m.group(1), r.randrange(64), r.choice([0, 0, 3, 7]), r.choice(['', '', ' + (%s)c' % m.group(1)])))
    return (CSH + types + '\nstruct Prog {\n  const DEVICE uint *b; uint c; uint h[8]; int n_;\n'
            '  void fold(ulong v) { int k = n_++ & 3; h[2*k] = (h[2*k] ^ (uint)v) * 16777619u; h[2*k+1] = (h[2*k+1] ^ (uint)(v >> 32)) * 16777619u; }\n'
            + glob + funcs + '  void run() {\n' + '\n'.join(mix) + '\n' + body + '\n  }\n};\n'
            'extern "C" void k(const DEVICE uchar *a, const DEVICE uint *b, DEVICE uint *o, const CONSTANT uint &c) {\n'
            '  Prog p{}; p.b = b; p.c = c; p.run(); for (int i = 0; i < 8; i++) o[i] = p.h[i];\n}\n')
