"""Independent, deliberately naive reference implementations used by the fuzzers.

* lr1_sets: Knuth's canonical LR(1) construction exactly as in the Dragon Book, with one LR(1)
  item per (production, dot, lookahead terminal) and closure by brute-force iteration.
* earley: an Earley recognizer, to decide whether a sentence is in L(G) at all.

Both read the grammar from the `rule` lines of a lathe dump (the reduced, augmented rule list
whose correctness is itself checked against Bison's XML report)."""
import collections, re


def parse_rules(dump_text):
    rules = []
    for ln in dump_text.splitlines():
        if ln.startswith('rule '):
            key = ln[5:]
            text = re.sub(r'#\d+$', '', key)
            lhs, rhs = text.split(': ', 1)
            rhs = [] if rhs == '%empty' else rhs.split(' ')
            rules.append((key, lhs, rhs))
    return rules


def _analysis(rules):
    nts = {lhs for _, lhs, _ in rules}
    nullable = set()
    ch = True
    while ch:
        ch = False
        for _, a, rhs in rules:
            if a not in nullable and all(x in nullable for x in rhs):
                nullable.add(a); ch = True
    first = collections.defaultdict(set)
    ch = True
    while ch:
        ch = False
        for _, a, rhs in rules:
            for x in rhs:
                f = first[x] if x in nts else {x}
                if not f <= first[a]:
                    first[a] |= f; ch = True
                if x not in nullable:
                    break
    return nts, nullable, first


def lr1_sets(rules):
    nts, nullable, first = _analysis(rules)
    by_lhs = collections.defaultdict(list)
    for i, (_, a, _) in enumerate(rules):
        by_lhs[a].append(i)

    def first_seq(seq, la):
        out = set()
        for x in seq:
            out |= first[x] if x in nts else {x}
            if x not in nullable:
                return out
        out.add(la)
        return out

    def closure(items):
        items = set(items)
        work = list(items)
        while work:
            r, d, la = work.pop()
            rhs = rules[r][2]
            if d < len(rhs) and rhs[d] in nts:
                for b in first_seq(rhs[d + 1:], la):
                    for r2 in by_lhs[rhs[d]]:
                        it = (r2, 0, b)
                        if it not in items:
                            items.add(it); work.append(it)
        return frozenset(items)

    start = closure({(0, 0, '#')})
    states = {start}
    work = [start]
    while work:
        st = work.pop()
        syms = {rules[r][2][d] for r, d, _ in st if d < len(rules[r][2])}
        for x in syms:
            nxt = closure({(r, d + 1, la) for r, d, la in st if d < len(rules[r][2]) and rules[r][2][d] == x})
            if nxt not in states:
                states.add(nxt); work.append(nxt)
    lines = []
    for st in states:
        kern = collections.defaultdict(set)
        for r, d, la in st:
            if d > 0 or r == 0:
                kern[(r, d)].add(la)
        lines.append(' | '.join(sorted('%s@%d{%s}' % (rules[r][0], d, ','.join(sorted(l for l in las if l != '#')))
                                       for (r, d), las in kern.items())))
    return sorted(lines)


def earley(rules, tokens):
    """is `tokens` derivable from the start symbol (rule 0 is $accept: S $end)?"""
    nts, nullable, _ = _analysis(rules)
    start = rules[0][2][0]
    by_lhs = collections.defaultdict(list)
    for i, (_, a, _) in enumerate(rules):
        if i:
            by_lhs[a].append(i)
    n = len(tokens)
    chart = [set() for _ in range(n + 1)]
    for r in by_lhs[start]:
        chart[0].add((r, 0, 0))
    for i in range(n + 1):
        work = list(chart[i])
        while work:
            r, d, o = work.pop()
            rhs = rules[r][2]
            if d < len(rhs):
                x = rhs[d]
                if x in nts:
                    for r2 in by_lhs[x]:
                        it = (r2, 0, i)
                        if it not in chart[i]:
                            chart[i].add(it); work.append(it)
                    if x in nullable:
                        it = (r, d + 1, o)
                        if it not in chart[i]:
                            chart[i].add(it); work.append(it)
                elif i < n and tokens[i] == x:
                    chart[i + 1].add((r, d + 1, o))
            else:
                a = rules[r][1]
                for r2, d2, o2 in list(chart[o]):
                    rhs2 = rules[r2][2]
                    if d2 < len(rhs2) and rhs2[d2] == a:
                        it = (r2, d2 + 1, o2)
                        if it not in chart[i]:
                            chart[i].add(it); work.append(it)
    return any(rules[r][1] == start and d == len(rules[r][2]) and o == 0 for r, d, o in chart[n])
