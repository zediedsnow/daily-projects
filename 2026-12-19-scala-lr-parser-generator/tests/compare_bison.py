#!/usr/bin/env python3
"""Compare lathe's tables with Bison's on real grammar files, entry by entry.

usage: compare_bison.py [--modes=lalr/most,lalr/accepting,canonical-lr/accepting] FILE.y...

For each file and mode it runs `bison --xml` and `lathe dump` (the same %define given on the
command line to both) and compares the renumbered automata: kernels, transitions, default
reductions, the action for every token, %nonassoc errors, lookahead sets, conflict counts."""
import os, re, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fuzz_bison import bison_dump, norm_lathe, headkey

JAR = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'lathe.jar')


def midnorm(lines):
    # Bison names a mid-rule nonterminal @N when its value is used and $@N otherwise
    return [re.sub(r'(?<![\w$])@(\d+)', r'$@\1', l) for l in lines]


def main():
    modes = ['lalr/most', 'lalr/accepting']
    files = []
    for a in sys.argv[1:]:
        if a.startswith('--modes='):
            modes = a[8:].split(',')
        else:
            files.append(a)
    bad = 0
    for f in files:
        for m in modes:
            lr, df = m.split('/')
            d = tempfile.mkdtemp()
            y = os.path.join(d, 'g.y')
            src = open(f, encoding='utf-8', errors='replace').read()
            src = re.sub(r'^%define\s+lr\.(type|default-reduction).*$|^%expect(-rr)?\s+\d+', '', src, flags=re.M)
            with open(y, 'w') as o:
                o.write('%%define lr.type %s\n%%define lr.default-reduction %s\n' % (lr, df) + src)
            t0 = time.time()
            p = subprocess.run(['bison', '-Wnone', '-x' + y[:-2] + '.xml', '-o', y[:-2] + '.c', y], capture_output=True, text=True)
            p2 = subprocess.run(['bison', '-o', y[:-2] + '.c', y], capture_output=True, text=True)
            tb = time.time() - t0
            if p.returncode != 0:
                print('%-28s %-22s bison failed: %s' % (os.path.basename(f), m, p.stderr.strip()[:200]))
                continue
            sr = re.search(r'(\d+) shift/reduce conflict', p2.stderr)
            rr = re.search(r'(\d+) reduce/reduce conflict', p2.stderr)
            sr = int(sr.group(1)) if sr else 0
            rr = int(rr.group(1)) if rr else 0
            blines, bn, _, bbody = bison_dump(y[:-2] + '.xml')
            t0 = time.time()
            q = subprocess.run(['java', '-Xmx6g', '-Xss1g', '-jar', JAR, 'dump', y], capture_output=True, text=True)
            tl = time.time() - t0
            head, meta, body = norm_lathe(q.stdout)
            if meta is None:
                print('%-28s %-22s lathe failed: %s' % (os.path.basename(f), m, q.stderr.strip()[-300:]))
                bad += 1
                continue
            mm = re.match(r'automaton states=(\d+) reachable=\d+ sr=(\d+) rr=(\d+)', meta)
            ln, lsr, lrr = map(int, mm.groups())
            same_head = headkey(midnorm(head)) == headkey(midnorm(blines))
            same = same_head and (ln, lsr, lrr) == (bn, sr, rr) and midnorm(body) == midnorm(bbody)
            entries = sum(len(l.split(' ; ')) for l in body if l.startswith('  act '))
            print('%-28s %-22s %6d states %4d s/r %3d r/r %8d actions  %s  (bison %.1fs, lathe %.1fs incl. JVM)' % (
                os.path.basename(f), m, ln, lsr, lrr, entries, 'IDENTICAL' if same else 'DIFFERENT', tb, tl))
            if not same:
                bad += 1
                if not same_head:
                    print('   grammar differs')
                elif (ln, lsr, lrr) != (bn, sr, rr):
                    print('   bison: %d states %d s/r %d r/r' % (bn, sr, rr))
                else:
                    for a, b in [(a, b) for a, b in zip(midnorm(body), midnorm(bbody)) if a != b][:3]:
                        print('   lathe: %s\n   bison: %s' % (a[:200], b[:200]))
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
