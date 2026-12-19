#!/usr/bin/env python3
"""Differential fuzzer: lathe vs GNU Bison on random grammars.

For every random grammar it checks, under 5 table configurations
(LALR x {most, consistent, accepting} default reductions, canonical LR(1) x {accepting, most}):
  * the automaton, state for state: kernels, transitions, default reductions, the effective
    action for every token, %nonassoc errors and post-resolution lookahead sets
    (from `bison --xml`, renumbered canonically on both sides)
  * the shift/reduce and reduce/reduce conflict counts Bison reports
  * useless rules and nonterminals
and for one configuration per grammar it compiles Bison's C parser and compares the full
reduction sequence and accept/error position (with the token count) on random sentences
derived from the grammar plus mutated ones.

usage: fuzz_bison.py [N_GRAMMARS] [SEED] [--big] [--no-useless] [--keep]
"""
import os, random, re, subprocess, sys, shutil, tempfile, collections
import xml.etree.ElementTree as ET
from multiprocessing import Pool
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import oracles

HERE = os.path.dirname(os.path.abspath(__file__))
JAR = os.path.join(HERE, '..', 'lathe.jar')
MODES = [('lalr', 'most'), ('lalr', 'consistent'), ('lalr', 'accepting'),
         ('canonical-lr', 'accepting'), ('canonical-lr', 'most')]
CHARS = ["'+'", "'*'", "'-'", "'^'", "';'", "'('", "')'"]


def gen_grammar(rng, big=False):
    nt = rng.randint(2, 9 if big else 6)
    terms = ['T%d' % i for i in range(nt)]
    if rng.random() < 0.5:
        terms += rng.sample(CHARS, rng.randint(1, 3))
    nn = rng.randint(1, 10 if big else 6)
    nts = ['s'] + ['n%d' % i for i in range(1, nn)]
    rules = []  # (lhs, [items]) items: ('sym', x) | ('act',) | ('prec', t)
    for a in nts:
        for _ in range(rng.randint(1, 5 if big else 4)):
            style = rng.random()
            if style < 0.15 and len(terms) > 0:
                # expression-like: a: a OP a
                rhs = [('sym', a), ('sym', rng.choice(terms)), ('sym', a)]
            elif style < 0.22:
                rhs = []
            else:
                L = rng.choice([1, 1, 2, 2, 2, 3, 3, 4, 5])
                rhs = []
                for _ in range(L):
                    if rng.random() < 0.55:
                        rhs.append(('sym', rng.choice(terms)))
                    else:
                        rhs.append(('sym', rng.choice(nts)))
            if rhs and rng.random() < 0.08:
                rhs.insert(rng.randint(0, len(rhs) - 1), ('act',))
            if rng.random() < 0.1:
                rhs.append(('prec', rng.choice(terms)))
            rules.append((a, rhs))
    # make most nonterminals productive: give some a terminal-only alternative
    for a in nts:
        if rng.random() < 0.7:
            rules.append((a, [('sym', rng.choice(terms)) for _ in range(rng.randint(0, 2))]))
    rng.shuffle(rules)
    # the start rule first
    rules.sort(key=lambda r: r[0] != 's')
    precs = []
    if rng.random() < 0.6:
        pool = terms[:]
        rng.shuffle(pool)
        k = rng.randint(1, len(pool))
        pool = pool[:k]
        while pool:
            m = rng.randint(1, len(pool))
            precs.append((rng.choice(['%left', '%right', '%nonassoc', '%precedence']), pool[:m]))
            pool = pool[m:]
    return dict(terms=terms, nts=nts, rules=rules, precs=precs)


def has_useless(gr):
    terms = set(gr['terms'])
    alts = [(lhs, [it[1] for it in rhs if it[0] == 'sym']) for lhs, rhs in gr['rules']]
    prod = set()
    ch = True
    while ch:
        ch = False
        for a, alt in alts:
            if a not in prod and all(x in terms or x in prod for x in alt):
                prod.add(a); ch = True
    reach = {'s'}
    ch = True
    while ch:
        ch = False
        for a, alt in alts:
            if a in reach and all(x in terms or x in prod for x in alt):
                for x in alt:
                    if x not in terms and x not in reach:
                        reach.add(x); ch = True
    return any(not (a in reach and all(x in terms or x in prod for x in alt)) for a, alt in alts)


def render(gr, lr, dflt, actions):
    out = []
    if actions:
        out.append('''%{
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
int yylex(void); void yyerror(const char*);
static char obuf[1<<24]; static int olen;
#define T(k) (olen += sprintf(obuf+olen, olen ? " %d" : "%d", k))
#define M(k) (olen += sprintf(obuf+olen, olen ? " m%d" : "m%d", k))
%}''')
    out.append('%%define lr.type %s' % lr)
    out.append('%%define lr.default-reduction %s' % dflt)
    out.append('%token ' + ' '.join(gr['terms']))
    for d, ts in gr['precs']:
        out.append(d + ' ' + ' '.join(ts))
    out.append('%%')
    src = 0
    mid = 0
    for lhs, rhs in gr['rules']:
        src += 1
        parts = []
        for it in rhs:
            if it[0] == 'sym':
                parts.append(it[1])
            elif it[0] == 'act':
                mid += 1
                parts.append('{ M(%d); }' % mid if actions else '{ }')
            else:
                parts.append('%prec ' + it[1])
        if not any(it[0] == 'sym' for it in rhs):
            parts.insert(0, '%empty')
        if actions:
            parts.append('{ T(%d); }' % src)
        out.append('%s: %s;' % (lhs, ' '.join(parts)))
    out.append('%%')
    if actions:
        names = [t for t in gr['terms']]
        cname = lambda t: ('"%s"' % t[1]) if t.startswith("'") else '"%s"' % t
        code = lambda t: ("'%s'" % t[1]) if t.startswith("'") else t
        out.append('static const char *names[] = {%s};' % ', '.join(cname(t) for t in names))
        out.append('static const int codes[] = {%s};' % ', '.join(code(t) for t in names))
        out.append('''static int toks[100000]; static int ntok, ipos, lexcalls;
int yylex(void) { lexcalls++; return ipos < ntok ? toks[ipos++] : 0; }
void yyerror(const char *s) { (void)s; }
int main(void) {
  static char line[1<<20];
  while (fgets(line, sizeof line, stdin)) {
    ntok = 0;
    for (char *w = strtok(line, " \\n"); w; w = strtok(NULL, " \\n")) {
      int k = 0; while (strcmp(names[k], w)) k++;
      toks[ntok++] = codes[k];
    }
    olen = 0; obuf[0] = 0; ipos = 0; lexcalls = 0;
    int r = yyparse();
    if (r == 2) printf("OVERFLOW\\n");
    else if (r == 0) printf("%s%sACC\\n", obuf, olen ? " " : "");
    else printf("%s%sERR %d\\n", obuf, olen ? " " : "", lexcalls);
  }
  return 0;
}''')
    return '\n'.join(out) + '\n'


def cyclic(gr):
    """does some nonterminal derive itself (A =>+ A)? Then LR parsers can loop forever."""
    terms = set(gr['terms'])
    alts = [(lhs, [it[1] for it in rhs if it[0] == 'sym']) for lhs, rhs in gr['rules']]
    nullable = set()
    ch = True
    while ch:
        ch = False
        for a, alt in alts:
            if a not in nullable and all(x in nullable for x in alt):
                nullable.add(a); ch = True
    edges = collections.defaultdict(set)
    for a, alt in alts:
        for i, x in enumerate(alt):
            if x not in terms and all(y in nullable for k, y in enumerate(alt) if k != i):
                edges[a].add(x)
    for a in gr['nts']:
        seen, st = set(), [a]
        while st:
            for y in edges[st.pop()]:
                if y == a:
                    return True
                if y not in seen:
                    seen.add(y); st.append(y)
    return False


def sentences(gr, rng, n=24):
    """random derivations (depth-bounded) plus mutations"""
    rules = collections.defaultdict(list)
    for lhs, rhs in gr['rules']:
        rules[lhs].append([it[1] for it in rhs if it[0] == 'sym'])
    terms = set(gr['terms'])
    if cyclic(gr):
        return []
    INF = 10 ** 9
    best = {a: INF for a in gr['nts']}
    via = {}
    ch = True
    while ch:
        ch = False
        for a, alts in rules.items():
            for alt in alts:
                L = sum(1 if s in terms else best[s] for s in alt)
                if L < best[a]:
                    best[a] = L; via[a] = alt; ch = True
    if best['s'] >= INF:
        return []

    def derive(sym, depth, budget):
        if sym in terms:
            return [sym]
        alts = [alt for alt in rules[sym] if all(s in terms or best[s] < INF for s in alt)]
        if depth > 6 or budget[0] <= 0:
            alt = via[sym]
        else:
            alt = rng.choice(alts)
        budget[0] -= 1
        out = []
        for s in alt:
            out += derive(s, depth + 1, budget)
        return out
    disp = lambda t: t[1] if t.startswith("'") else t
    res = []
    for _ in range(n):
        res.append(derive('s', 0, [rng.randint(3, 40)]))
    tl = list(gr['terms'])
    for k in range(n):
        s = list(rng.choice(res))
        op = rng.random()
        if s and op < 0.33:
            del s[rng.randrange(len(s))]
        elif op < 0.66:
            s.insert(rng.randint(0, len(s)), rng.choice(tl))
        elif s:
            s[rng.randrange(len(s))] = rng.choice(tl)
        res.append(s)
    res.append([])
    for _ in range(3):
        res.append([rng.choice(tl) for _ in range(rng.randint(1, 8))])
    return [' '.join(disp(t) for t in s) for s in res]


def bison_dump(xml_path):
    root = ET.parse(xml_path).getroot()
    gram = root.find('grammar')
    rules = {}
    useful, useless = [], []
    for r in gram.find('rules'):
        lhs = r.find('lhs').text
        rhs = [s.text for s in r.find('rhs') if s.tag == 'symbol']
        text = lhs + ': ' + (' '.join(rhs) if rhs else '%empty')
        if r.get('usefulness') == 'useless-in-grammar':
            useless.append(text)
        else:
            useful.append((int(r.get('number')), text))
    seen = collections.Counter()
    keys = {}
    for num, text in sorted(useful):
        seen[text] += 1
        keys[num] = text if seen[text] == 1 else '%s#%d' % (text, seen[text])
    terms = [t.get('name') for t in gram.find('terminals') if t.get('name') not in ('$undefined', 'YYUNDEF')]
    useless_nt = [n.get('name') for n in gram.find('nonterminals') if n.get('usefulness') == 'useless-in-grammar']
    states = {}
    for st in root.find('automaton'):
        num = int(st.get('number'))
        items = []
        las = []
        for it in st.find('itemset'):
            r, d = int(it.get('rule-number')), int(it.get('dot'))
            if d > 0 or r == 0:
                items.append('%s@%d' % (keys[r], d))
            lk = it.find('lookaheads')
            if lk is not None:
                las.append((keys[r], sorted(s.text for s in lk)))
        acts = st.find('actions')
        trans = [(t.get('symbol'), int(t.get('state'))) for t in acts.find('transitions')]
        errs = [e.get('symbol') for e in acts.find('errors')]
        reds = {}
        default = '-'
        for rd in acts.find('reductions'):
            if rd.get('enabled') != 'true':
                continue
            rule = rd.get('rule')
            key = 'accept' if rule == 'accept' else keys[int(rule)]
            if rd.get('symbol') == '$default':
                default = key
            else:
                reds[rd.get('symbol')] = key
        states[num] = dict(items=sorted(items), trans=sorted(trans), errs=sorted(errs), reds=reds, default=default, las=las)
    order = [0]; num = {0: 0}
    i = 0
    while i < len(order):
        for _, to in states[order[i]]['trans']:
            if to not in num:
                num[to] = len(order); order.append(to)
        i += 1
    lines = ['rule ' + keys[k] for k in sorted(keys)]
    lines += ['useless-rule ' + u for u in useless]
    lines += ['useless-nonterminal ' + u for u in useless_nt]
    body = []
    for s in order:
        st = states[s]
        body.append('state %d' % num[s])
        body.append('  kernel ' + ' | '.join(st['items']))
        body.append('  go ' + ' '.join('%s>%d' % (sym, num[to]) for sym, to in st['trans']))
        body.append('  default ' + st['default'])
        if st['default'] != 'accept':
            shift = dict(st['trans'])
            acts = []
            for t in terms:
                if t in shift:
                    acts.append((t, 's%d' % num[shift[t]]))
                elif t in st['errs']:
                    pass
                elif t in st['reds']:
                    acts.append((t, 'r ' + st['reds'][t]))
                elif st['default'] != '-':
                    acts.append((t, 'r ' + st['default']))
            acts.sort()
            body.append('  act ' + ' ; '.join('%s=%s' % a for a in acts))
        body.append('  err ' + ' '.join(st['errs']))
        for key, la in st['las']:
            body.append('  la %s {%s}' % (key, ' '.join(la)))
    return lines, len(states), len(order), body


def norm_lathe(text):
    lines = text.splitlines()
    head, body, meta = [], [], None
    for ln in lines:
        if ln.startswith('automaton'):
            meta = ln
        elif meta is None:
            head.append(ln)
        else:
            body.append(ln)
    return head, meta, body


def headkey(lines):
    rules = [l for l in lines if l.startswith('rule ')]
    rest = sorted(l for l in lines if not l.startswith('rule '))
    return rules, rest


def work(job):
    """run bison on every mode file (and build the trace parser); returns per-case results"""
    d, gi, modes, trace_mode = job
    res = {}
    for mi in modes:
        y = os.path.join(d, 'g%d_m%d.y' % (gi, mi))
        x = y[:-2] + '.xml'
        p = subprocess.run(['bison', '-Wno-other', '-Wno-precedence', '-x' + x, '-o', y[:-2] + '.c', y],
                           capture_output=True, text=True)
        if p.returncode != 0:
            res[mi] = ('fail', p.stderr)
            continue
        sr = re.search(r'(\d+) shift/reduce conflict', p.stderr)
        rr = re.search(r'(\d+) reduce/reduce conflict', p.stderr)
        res[mi] = ('ok', int(sr.group(1)) if sr else 0, int(rr.group(1)) if rr else 0, bison_dump(x))
    trace = None
    if trace_mode is not None and res.get(trace_mode, ('fail',))[0] == 'ok':
        y = os.path.join(d, 'g%d_t.y' % gi)
        c = y[:-2] + '.c'
        exe = y[:-2]
        p = subprocess.run(['bison', '-Wno-other', '-Wno-precedence', '-Wno-conflicts-sr', '-Wno-conflicts-rr', '-o', c, y], capture_output=True, text=True)
        if p.returncode == 0:
            p = subprocess.run(['gcc', '-O0', '-w', '-o', exe, c], capture_output=True, text=True)
            if p.returncode == 0:
                with open(y[:-2] + '.sent') as f:
                    out = subprocess.run([exe], stdin=f, capture_output=True, text=True).stdout
                trace = out.splitlines()
    return gi, res, trace


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    big = '--big' in sys.argv
    N = int(args[0]) if args else 500
    seed = int(args[1]) if len(args) > 1 else 1
    rng = random.Random(seed)
    d = tempfile.mkdtemp(prefix='lathe_fuzz_')
    jobs, batch = [], []
    grammars = []
    stats0 = collections.Counter()
    clean = '--no-useless' in sys.argv
    for gi in range(N):
        gr = gen_grammar(rng, big)
        while clean and has_useless(gr):
            gr = gen_grammar(rng, big)
        grammars.append(gr)
        modes = list(range(len(MODES)))
        for mi in modes:
            lr, df = MODES[mi]
            y = os.path.join(d, 'g%d_m%d.y' % (gi, mi))
            with open(y, 'w') as f:
                f.write(render(gr, lr, df, False))
            batch.append('%s %s' % (y, y[:-2] + '.lathe'))
            if mi == 3:
                batch.append('LR1 %s %s' % (y, y[:-2] + '.lr1'))
        tm = rng.randrange(len(MODES))
        lr, df = MODES[tm]
        ty = os.path.join(d, 'g%d_t.y' % gi)
        with open(ty, 'w') as f:
            f.write(render(gr, lr, df, True))
        sents = sentences(gr, rng)
        if not sents:
            stats0['cyclic grammars (no trace test)'] += cyclic(gr)
            tm = None
        else:
            with open(ty[:-2] + '.sent', 'w') as f:
                f.write('\n'.join(sents) + '\n')
            batch.append('%s %s %s %s' % (ty, ty[:-2] + '.tdump', ty[:-2] + '.sent', ty[:-2] + '.ltrace'))
        jobs.append((d, gi, modes, tm))
    with open(os.path.join(d, 'batch.txt'), 'w') as f:
        f.write('\n'.join(batch) + '\n')
    lp = subprocess.Popen(['java', '-Xss1g', '-jar', JAR, 'batch', os.path.join(d, 'batch.txt')])
    with Pool(max(1, os.cpu_count())) as pool:
        results = pool.map(work, jobs, chunksize=4)
    lp.wait()
    stats = collections.Counter(stats0)
    fails = []
    divergent = set()   # grammars where Bison's canonical-lr automaton is not canonical LR(1)
    examples = []
    for gi, res, trace in results:
        lt3 = open(os.path.join(d, 'g%d_m3.lathe' % gi)).read()
        if not lt3.startswith('error'):
            rules = oracles.parse_rules(lt3)
            mine = open(os.path.join(d, 'g%d_m3.lr1' % gi)).read().splitlines()
            if len(rules) <= 40:
                ref = oracles.lr1_sets(rules)
                stats['LR(1) automata vs textbook'] += 1
                if mine == ref:
                    stats['LR(1) identical to textbook'] += 1
                else:
                    fails.append(('g%d LR(1)' % gi, 'differs from textbook LR(1): %d vs %d states' % (len(mine), len(ref))))
        for mi, r in res.items():
            lt = open(os.path.join(d, 'g%d_m%d.lathe' % (gi, mi))).read()
            tag = 'g%d %s/%s' % (gi, *MODES[mi])
            if r[0] == 'fail':
                if lt.startswith('error'):
                    stats['both rejected'] += 1
                else:
                    fails.append((tag, 'bison rejected, lathe accepted: ' + r[1].strip()[:200]))
                continue
            if lt.startswith('error'):
                fails.append((tag, 'lathe rejected: ' + lt.strip()))
                continue
            _, sr, rr, (blines, bn, breach, bbody) = r
            head, meta, body = norm_lathe(lt)
            m = re.match(r'automaton states=(\d+) reachable=(\d+) sr=(\d+) rr=(\d+) resolved=(\d+)', meta)
            ln, lreach, lsr, lrr, lres = map(int, m.groups())
            stats['automata'] += 1
            stats['states'] += ln
            stats['sr conflicts'] += sr
            stats['rr conflicts'] += rr
            if MODES[mi][0] == 'canonical-lr' and headkey(head) == headkey(blines) and (ln, lsr, lrr, body) != (bn, sr, rr, bbody):
                stats['bison canonical-lr not canonical'] += 1
                stats['  ... with no unresolved conflicts'] += (lsr + lrr == 0)
                stats['  ... on grammars that are LR(1) (no conflicts)'] += (lsr + lrr + lres == 0)
                if lsr + lrr + lres == 0:
                    examples.append((gi, None, 'conflict-free: lathe %d states, bison %d' % (ln, bn), ''))
                divergent.add(gi)
                useless = [l[len('useless-rule '):] for l in head if l.startswith('useless-rule ')]
                stats['  ... in grammars with useless rules'] += bool(useless)
                if useless:
                    # drop the useless rules from the input and ask Bison again
                    gr = grammars[gi]
                    def text(lhs, rhs):
                        syms = [it[1] for it in rhs if it[0] == 'sym']
                        return lhs + ': ' + (' '.join(syms) if syms else '%empty')
                    left = collections.Counter(useless)
                    kept_rules = []
                    for lhs, rhs in gr['rules']:
                        t = text(lhs, rhs)
                        if left[t] > 0 and not any(it[0] == 'act' for it in rhs):
                            left[t] -= 1
                        else:
                            kept_rules.append((lhs, rhs))
                    if sum(left.values()) == 0:
                        stats['  ... re-run without them'] += 1
                        y = os.path.join(d, 'g%d_m%d_clean.y' % (gi, mi))
                        with open(y, 'w') as f:
                            f.write(render(dict(gr, rules=kept_rules), *MODES[mi], False))
                        p = subprocess.run(['bison', '-Wnone', '-x' + y[:-2] + '.xml', '-o', y[:-2] + '.c', y], capture_output=True, text=True)
                        if p.returncode == 0:
                            _, cn, _, cbody = bison_dump(y[:-2] + '.xml')
                            stats['  ... cured by deleting the useless rules'] += (cn, cbody) == (ln, body)
                continue
            if headkey(head) != headkey(blines):
                fails.append((tag, 'grammar/useless differs:\n' + '\n'.join(head) + '\n--- bison\n' + '\n'.join(blines)))
            elif (ln, lsr, lrr) != (bn, sr, rr):
                fails.append((tag, 'counts differ: lathe states=%d sr=%d rr=%d; bison states=%d sr=%d rr=%d' % (ln, lsr, lrr, bn, sr, rr)))
            elif body != bbody:
                diff = [(a, b) for a, b in zip(body, bbody) if a != b][:4]
                fails.append((tag, 'tables differ:\n' + '\n'.join('  lathe: %s\n  bison: %s' % x for x in diff)))
            else:
                stats['automata identical'] += 1
        if trace is not None:
            lt = open(os.path.join(d, 'g%d_t.ltrace' % gi)).read().splitlines()
            sents = open(os.path.join(d, 'g%d_t.sent' % gi)).read().splitlines()
            for k, (a, b) in enumerate(zip(lt, trace)):
                stats['sentences'] += 1
                if b == 'OVERFLOW':
                    stats['stack overflows (both)'] += a == b
                else:
                    stats['accepted' if b.endswith('ACC') else 'rejected'] += 1
                    stats['reductions'] += len(b.split()) - (1 if b.endswith('ACC') else 2)
                if a != b and gi in divergent:
                    stats['canonical traces differing'] += 1
                    toks = [("'%s'" % w if len(w) == 1 else w) for w in sents[k].split()]
                    valid = oracles.earley(oracles.parse_rules(open(os.path.join(d, 'g%d_m3.lathe' % gi)).read()), toks)
                    if a.endswith('ACC') and not b.endswith('ACC') and valid:
                        stats['valid sentences only bison rejects'] += 1
                        examples.append((gi, sents[k], a, b))
                    elif not valid and a.endswith('ACC'):
                        fails.append(('g%d trace' % gi, 'lathe accepted a sentence outside L(G): %r' % sents[k]))
                elif a != b:
                    fails.append(('g%d trace' % gi, 'sentence %r\n  lathe: %s\n  bison: %s' % (sents[k], a[:300], b[:300])))
                else:
                    stats['traces identical'] += 1
            if len(lt) != len(trace):
                fails.append(('g%d trace' % gi, 'line count %d vs %d' % (len(lt), len(trace))))
    print('grammars: %d (seed %d%s%s)' % (N, seed, ', big' if big else '', ', no useless rules' if clean else ''))
    for k in ['automata', 'automata identical', 'both rejected', 'cyclic grammars (no trace test)', 'states', 'sr conflicts', 'rr conflicts',
              'sentences', 'traces identical', 'accepted', 'rejected', 'stack overflows (both)', 'reductions',
              'LR(1) automata vs textbook', 'LR(1) identical to textbook',
              'bison canonical-lr not canonical', '  ... with no unresolved conflicts', '  ... on grammars that are LR(1) (no conflicts)',
              '  ... in grammars with useless rules', '  ... re-run without them', '  ... cured by deleting the useless rules', 'canonical traces differing', 'valid sentences only bison rejects']:
        print('  %-32s %d' % (k, stats[k]))
    print('  %-32s %d' % ('mismatches', len(fails)))
    cf = [e for e in examples if e[1] is None]
    tr = [e for e in examples if e[1] is not None]
    for gi, _, msg, _ in cf[:3]:
        print('  e.g. g%d: %s' % (gi, msg))
    seen = set()
    for gi, sent, a, b in tr:
        if gi not in seen and len(seen) < 3:
            seen.add(gi)
            print('  e.g. g%d: %r  lathe: %s | bison: %s' % (gi, sent, a[-40:], b[-40:]))
    for tag, msg in fails[:12]:
        print('--- %s\n%s' % (tag, msg))
    if not fails and '--keep' not in sys.argv:
        shutil.rmtree(d)
    else:
        print('work dir kept:', d)
    sys.exit(1 if fails else 0)


if __name__ == '__main__':
    main()
