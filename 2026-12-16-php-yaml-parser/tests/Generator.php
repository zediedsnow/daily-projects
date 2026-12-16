<?php
declare(strict_types=1);

/**
 * Random YAML stream generator for differential testing.
 *
 * It first builds a random node tree, then writes it out choosing at random among the
 * presentations the spec allows at each spot (block/compact/flow collections, implicit and
 * explicit keys, flow pairs, plain/single/double/literal/folded scalars with line folding,
 * escapes, escaped line breaks, indentation indicators, chomping, comments, directives,
 * tags, anchors, aliases, document markers). While writing, it records the event stream
 * the text must produce, so the parser is checked against the construction itself.
 */
final class StreamGenerator
{
    private const BLOCK_OUT = 0, BLOCK_IN = 1, FLOW_OUT = 2, FLOW_IN = 3, BLOCK_KEY = 4, FLOW_KEY = 5;

    private array $ev = [];
    private array $anchors = [];
    private int $anchorSeq = 0;
    private bool $tagDirective = false;

    private const WORDS = ['a', 'b', 'foo', 'bar', 'x1', 'true', 'null', '12', '-3.5', '0x1F', 'a:b', 'a#b', '-x', '?y',
        ':z', 'é', '日本語', '😀', 'x,y', '[a]', '{b}', "it's", '"d"', '\\', '%p', '@at', '`bt', 'a!b', 'c&d', '*s', 'k|v',
        'g>h', '~', '---x', '...', '=', 'a.b', 'c/d', 'é:ü', '#'];
    private const CHARS = ['a', 'b', 'z', 'Q', '0', '9', ' ', ' ', '-', '?', ':', ',', '[', ']', '{', '}', '#', '&', '*', '!',
        '|', '>', "'", '"', '%', '@', '`', '\\', "\t", "\n", 'é', '日', '😀', '.', '/', '~', "\x01", "\x1B", "\x7F", "\u{85}",
        "\u{A0}", "\u{2028}", "\u{FEFF}"];

    public function __construct(private int $maxDepth = 4, private bool $oracleSafe = false) {}

    /** @return array{0:string,1:array} YAML text and the events it must produce */
    public function stream(): array
    {
        $this->ev = [['+STR', null, null, null]];
        $text = '';
        $docs = mt_rand(1, 3);
        $ended = true;
        for ($d = 0; $d < $docs; $d++) {
            $this->anchors = [];
            $this->tagDirective = false;
            if (mt_rand(0, 5) === 0 && $this->lastStyle !== 'block') $text .= "# comment $d\n";
            $dirs = '';
            if ($ended && mt_rand(0, 4) === 0) $dirs .= "%YAML 1.2\n";
            if ($ended && mt_rand(0, 3) === 0) { $dirs .= "%TAG !e! tag:example.com,2000:app/\n"; $this->tagDirective = true; }
            $root = $this->node(0);
            $explicit = $dirs !== '' || $d > 0 && !$ended || mt_rand(0, 2) > 0;
            if (!$explicit && $root['k'] === 'scalar' && $root['v'] === '' && $root['a'] === null && $root['t'] === null) $explicit = true;
            $this->ev[] = ['+DOC', null, null, $explicit];
            $text .= $dirs;
            if ($explicit) {
                $text .= '---' . $this->blockNode($root, -1, self::BLOCK_IN);
            } else {
                $text .= $this->bareRoot($root);
            }
            $ended = mt_rand(0, 2) === 0;
            if ($ended) $text .= "...\n";
            $this->ev[] = ['-DOC', null, null, $ended];
        }
        $this->ev[] = ['-STR', null, null, null];
        return [$text, $this->ev];
    }

    // ---------------------------------------------------------------- tree

    private function node(int $depth): array
    {
        $r = mt_rand(0, 99);
        $props = fn() => [mt_rand(0, 6) === 0 ? 'A' : null, mt_rand(0, 6) === 0 ? $this->tag() : null];
        if ($depth >= $this->maxDepth || $r < 45) {
            [$a, $t] = $props();
            if (mt_rand(0, 30) === 0) $t = ['!', '!']; // non-specific tag (scalars only: the oracle resolves it on collections)
            return ['k' => 'scalar', 'v' => $this->value(), 'a' => $a, 't' => $t];
        }
        if ($r < 52) return ['k' => 'alias'];
        [$a, $t] = $props();
        $n = mt_rand(0, 4) === 0 ? 0 : mt_rand(1, 4);
        if ($r < 75) {
            $items = [];
            for ($i = 0; $i < $n; $i++) $items[] = $this->node($depth + 1);
            return ['k' => 'seq', 'items' => $items, 'a' => $a, 't' => $t];
        }
        $pairs = [];
        for ($i = 0; $i < $n; $i++) $pairs[] = [$this->node($depth + 2), $this->node($depth + 1)];
        return ['k' => 'map', 'items' => $pairs, 'a' => $a, 't' => $t];
    }

    /** @return array{0:string,1:string} [source text, resolved tag] */
    private function tag(): array
    {
        $opts = [['!foo', '!foo'], ['!!str', 'tag:yaml.org,2002:str'], ['!!int', 'tag:yaml.org,2002:int'],
            ['!<tag:example.com,2000:x>', 'tag:example.com,2000:x'], ['!!x%21y', 'tag:yaml.org,2002:x!y'],
            ['!!map', 'tag:yaml.org,2002:map'], ['!<!bar>', '!bar']];
        if ($this->tagDirective) $opts[] = ['!e!baz', 'tag:example.com,2000:app/baz'];
        return $opts[mt_rand(0, count($opts) - 1)];
    }

    private function value(): string
    {
        switch (mt_rand(0, 9)) {
            case 0:
                return '';
            case 1: case 2: case 3: case 4:
                $w = [];
                for ($i = mt_rand(1, 6); $i > 0; $i--) $w[] = self::WORDS[mt_rand(0, count(self::WORDS) - 1)];
                $s = $w[0];
                for ($i = 1; $i < count($w); $i++) {
                    $s .= [' ', ' ', ' ', '  ', "\n", "\n\n", "\t", ' '][mt_rand(0, 7)] . $w[$i];
                }
                return $s;
            case 5: case 6:
                $s = '';
                for ($i = mt_rand(1, 12); $i > 0; $i--) $s .= self::CHARS[mt_rand(0, count(self::CHARS) - 1)];
                return $s;
            default:
                $lines = [];
                for ($i = mt_rand(1, 5); $i > 0; $i--) {
                    $lines[] = [str_repeat(' ', mt_rand(0, 3) === 0 ? mt_rand(1, 3) : 0) . 'line ' . $i . (mt_rand(0, 4) ? '' : '  '),
                        '', "\tt", '# not a comment', 'x'][mt_rand(0, 4) ? 0 : mt_rand(1, 4)];
                }
                return implode("\n", $lines) . str_repeat("\n", mt_rand(0, 3));
        }
    }

    // ---------------------------------------------------------------- helpers

    private static function chance(int $n): bool { return mt_rand(1, $n) === 1; }
    private static function sp(int $n): string { return str_repeat(' ', max(0, $n)); }

    private function propsText(array $node): string
    {
        $parts = [];
        $anchor = null;
        if ($node['a'] !== null) {
            $anchor = 'n' . (++$this->anchorSeq) . ['', '_x', '-y', '.z', 'é'][mt_rand(0, 4)];
            $node['a'] = $anchor;
            $parts[] = '&' . $anchor;
        }
        if ($node['t'] !== null) $parts[] = $node['t'][0];
        if (count($parts) === 2 && self::chance(2)) $parts = array_reverse($parts);
        $this->pendingAnchor = $anchor;
        return implode(' ', $parts);
    }

    private ?string $pendingAnchor = null;

    private function startEvent(string $type, array $node, mixed $x): int
    {
        $this->ev[] = [$type, $this->pendingAnchor, $node['t'][1] ?? null, $x];
        if ($this->pendingAnchor !== null) $this->anchors[] = $this->pendingAnchor;
        $this->pendingAnchor = null;
        return count($this->ev) - 1;
    }

    private function aliasText(): ?string
    {
        if (!$this->anchors) return null;
        $name = $this->anchors[mt_rand(0, count($this->anchors) - 1)];
        $this->ev[] = ['=ALI', $name, null, null];
        return '*' . $name;
    }

    private static function hasProps(array $node): bool
    {
        return ($node['a'] ?? null) !== null || ($node['t'] ?? null) !== null;
    }

    private static function isEmptyScalar(array $node): bool
    {
        return $node['k'] === 'scalar' && $node['v'] === '' && !self::hasProps($node);
    }

    private function fixAlias(array $node): array
    {
        if ($node['k'] === 'alias' && !$this->anchors) return ['k' => 'scalar', 'v' => 'x', 'a' => null, 't' => null];
        return $node;
    }

    // ---------------------------------------------------------------- block level

    private function bareRoot(array $root): string
    {
        $root = $this->fixAlias($root);
        if (in_array($root['k'], ['seq', 'map'], true) && $root['items'] && !self::hasProps($root) && self::chance(2)) {
            return $this->blockCollection($root, mt_rand(0, 1), false);
        }
        if ($root['k'] === 'scalar' && !self::hasProps($root) && self::chance(3) && ($s = $this->blockScalar($root, -1)) !== null) {
            return ltrim($s, ' ');
        }
        return ltrim($this->flowNode($root, 0, self::FLOW_OUT, false), ' ') . "\n";
    }

    /** Text after an indicator ("key:", "-", "?", "---"), ending with a line break. */
    private function blockNode(array $node, int $n, int $c): string
    {
        $node = $this->fixAlias($node);
        if ($node['k'] === 'alias') return ' ' . $this->aliasText() . $this->eol();
        $coll = in_array($node['k'], ['seq', 'map'], true) && $node['items'];
        if ($coll && !self::chance(4)) {
            $props = $this->propsText($node);
            $head = ($props !== '' ? ' ' . $props : '') . $this->eol();
            if ($node['k'] === 'seq') {
                $lo = max(0, $c === self::BLOCK_OUT ? $n : $n + 1);
            } else {
                $lo = max(0, $n + 1);
            }
            $m = $lo + mt_rand(0, 2);
            return $head . $this->comments($m) . $this->blockCollection($node, $m, false, true);
        }
        if ($node['k'] === 'scalar' && self::chance(3) && ($s = $this->blockScalar($node, $n)) !== null) return $s;
        if (self::isEmptyScalar($node) && self::chance(2)) {
            $this->startEvent('=VAL', $node, [':', '']);
            return $this->eol();
        }
        if (self::chance(6) && $n >= 0) {
            // the flow node on the next line, more indented
            $k = $n + 1 + mt_rand(0, 2);
            return $this->eol() . self::sp($k) . ltrim($this->flowNode($node, $n + 1, self::FLOW_OUT, false), ' ') . $this->eol();
        }
        return ' ' . ltrim($this->flowNode($node, $n + 1, self::FLOW_OUT, false), ' ') . $this->eol();
    }

    /** s-l+block-indented: like blockNode, but a collection may start on the same line (compact). */
    private function blockIndented(array $node, int $n, int $c): string
    {
        $node = $this->fixAlias($node);
        if (in_array($node['k'], ['seq', 'map'], true) && $node['items'] && !self::hasProps($node) && self::chance(2)) {
            $s = mt_rand(1, 2);
            return self::sp($s) . $this->blockCollection($node, $n + 1 + $s, true);
        }
        return $this->blockNode($node, $n, $c);
    }

    private function eol(): string
    {
        return (self::chance(8) ? ' # c' . mt_rand(0, 9) : '') . "\n";
    }

    private function comments(int $m): string
    {
        return self::chance(8) ? self::sp(mt_rand(0, $m + 1)) . "# note\n" : '';
    }

    private function blockCollection(array $node, int $m, bool $firstInline, bool $propsDone = false): string
    {
        if (!$propsDone) $this->propsText($node);
        $isSeq = $node['k'] === 'seq';
        $this->startEvent($isSeq ? '+SEQ' : '+MAP', $node, false);
        $out = '';
        foreach ($node['items'] as $i => $item) {
            $lead = ($i === 0 && $firstInline) ? '' : self::sp($m);
            if ($isSeq) {
                $out .= $lead . '-' . $this->blockIndented($item, $m, self::BLOCK_IN);
            } else {
                $out .= $lead . $this->blockEntry($item[0], $item[1], $m, $i === count($node['items']) - 1);
            }
            if ($i < count($node['items']) - 1 && !str_ends_with($this->lastStyle, 'block')) $out .= $this->comments($m);
        }
        $this->ev[] = [$isSeq ? '-SEQ' : '-MAP', null, null, null];
        return $out;
    }

    private string $lastStyle = '';

    private function blockEntry(array $k, array $v, int $m, bool $last): string
    {
        $k = $this->fixAlias($k);
        if (!self::chance(5)) {
            $mark = count($this->ev);
            $save = [$this->anchors, $this->anchorSeq];
            $key = $this->implicitKey($k);
            if ($key !== null) return $key . ':' . $this->blockNode($v, $m, self::BLOCK_OUT);
            array_splice($this->ev, $mark);
            [$this->anchors, $this->anchorSeq] = $save;
        }
        $out = '?' . $this->blockIndented($k, $m, self::BLOCK_OUT);
        $v = $this->fixAlias($v);
        // the value line may be left out, but only for the last entry: a following ": x" entry
        // with an empty key would read as this key's value
        if ($last && self::isEmptyScalar($v) && self::chance(2)) {
            $this->ev[] = ['=VAL', null, null, [':', '']];
            return $out;
        }
        return $out . self::sp($m) . ':' . $this->blockIndented($v, $m, self::BLOCK_OUT);
    }

    /** A single-line implicit key followed by what must precede ':' (null when impossible). */
    private function implicitKey(array $k): ?string
    {
        if ($k['k'] === 'alias') return $this->aliasText() . ' ';
        if (self::isEmptyScalar($k)) {
            $this->ev[] = ['=VAL', null, null, [':', '']];
            return '';
        }
        if ($k['k'] !== 'scalar' && (!self::chance(3) || $this->depthOf($k) > 2)) return null;
        $t = $this->flowNode($k, 0, self::BLOCK_KEY, true);
        if ($t === null || strlen($t) > 1000 || str_contains($t, "\n")) return null;
        // props on an empty key need a space: "&a:" would be the anchor "a:"
        return $t . ($this->lastStyle === 'plain-empty' || self::chance(3) ? ' ' : '');
    }

    private function depthOf(array $n): int
    {
        if (!in_array($n['k'], ['seq', 'map'], true)) return 0;
        $d = 0;
        foreach ($n['items'] as $it) {
            foreach ($n['k'] === 'map' ? $it : [$it] as $x) $d = max($d, $this->depthOf($x));
        }
        return 1 + $d;
    }

    // ---------------------------------------------------------------- flow level

    private static function inFlow(int $c): int
    {
        return ($c === self::FLOW_OUT || $c === self::FLOW_IN) ? self::FLOW_IN : self::FLOW_KEY;
    }

    private static function isKey(int $c): bool { return $c === self::BLOCK_KEY || $c === self::FLOW_KEY; }

    /** A flow node at flow indentation $n. Returns null only when $mayFail and no presentation fits. */
    private function flowNode(array $node, int $n, int $c, bool $mayFail, bool $allowEmpty = true): ?string
    {
        $node = $this->fixAlias($node);
        if ($node['k'] === 'alias') return $this->aliasText();
        $props = $this->propsText($node);
        $pre = $props !== '' ? $props . (self::isKey($c) ? ' ' : $this->sep($n)) : '';
        if ($node['k'] === 'scalar') {
            if ($props !== '' && $node['v'] === '' && self::chance(2)) {
                $this->startEvent('=VAL', $node, [':', '']);
                $this->lastStyle = 'plain-empty';
                return $props;
            }
            $s = $this->flowScalar($node, $n, $c, $allowEmpty);
            if ($s === null) return null;
            return $pre . $s;
        }
        $isSeq = $node['k'] === 'seq';
        $this->startEvent($isSeq ? '+SEQ' : '+MAP', $node, true);
        $c2 = self::inFlow($c);
        $parts = [];
        foreach ($node['items'] as $item) {
            $parts[] = $isSeq ? $this->flowSeqEntry($item, $n, $c2) : $this->flowMapEntry($item[0], $item[1], $n, $c2);
        }
        $this->ev[] = [$isSeq ? '-SEQ' : '-MAP', null, null, null];
        $o = $isSeq ? '[' : '{';
        $cl = $isSeq ? ']' : '}';
        if (!$parts) return $pre . $o . (self::chance(3) ? ' ' : '') . $cl;
        $body = (self::chance(2) ? $this->sep($n, $c) : '');
        foreach ($parts as $i => $p) {
            $body .= $p;
            if ($i < count($parts) - 1) $body .= (self::chance(5) ? ' ' : '') . ',' . $this->sep($n, $c);
        }
        if (self::chance(5)) $body .= ',';
        $body .= self::chance(3) ? $this->sep($n, $c, true) : '';
        $this->lastStyle = 'flow';
        return $pre . $o . $body . $cl;
    }

    /** s-separate inside flow content: spaces, or in non-key contexts line breaks and comments. */
    private function sep(int $n, int $c = self::FLOW_OUT, bool $optional = false): string
    {
        if (self::isKey($c) || !self::chance(4)) return $optional && self::chance(2) ? '' : (self::chance(6) ? "\t" : ' ');
        return (self::chance(3) ? ' # cm' : '') . "\n" . self::sp(max($n, 1) + mt_rand(0, 2));
    }

    private function flowSeqEntry(array $item, int $n, int $c): string
    {
        $item = $this->fixAlias($item);
        if ($item['k'] === 'map' && count($item['items']) === 1 && !self::hasProps($item) && self::chance(2)) {
            // flow pair: a single-pair mapping without braces
            $mark = count($this->ev);
            $save = [$this->anchors, $this->anchorSeq];
            $this->ev[] = ['+MAP', null, null, true];
            [$k, $v] = $item['items'][0];
            $k = $this->fixAlias($k);
            $key = $k['k'] === 'alias' ? $this->aliasText() . ' ' : $this->flowNode($k, $n, self::FLOW_KEY, true);
            if ($key !== null && strlen($key) <= 1000) {
                $sep = ($key !== '' && $this->lastStyle === 'plain-empty' && $k['k'] !== 'alias') ? ' ' : '';
                $val = $this->flowValue($v, $n, $c, $k, $key);
                $this->ev[] = ['-MAP', null, null, null];
                return $key . $sep . $val;
            }
            array_splice($this->ev, $mark);
            [$this->anchors, $this->anchorSeq] = $save;
        }
        return $this->flowNode($item, $n, $c, false, false);
    }

    /** ':' and the value of a flow mapping entry or flow pair. */
    private function flowValue(array $v, int $n, int $c, array $k, string $keyText): string
    {
        $v = $this->fixAlias($v);
        // only a JSON-like key (quoted or flow collection) may have ':' directly followed by the value
        $jsonKey = $keyText !== '' && $k['k'] !== 'alias' && in_array($this->lastStyle, ['single', 'double', 'flow'], true)
            && in_array($keyText[-1], ['"', "'", ']', '}'], true);
        if (self::isEmptyScalar($v) && self::chance(2)) {
            $this->ev[] = ['=VAL', null, null, [':', '']];
            return ':';
        }
        $colon = ':';
        $val = $this->flowNode($v, $n, $c, false);
        if ($jsonKey && self::chance(2) && $val !== '' && !str_starts_with($val, '#')) return $colon . $val;
        return $colon . ($val === '' ? '' : $this->sep($n, $c)) . $val;
    }

    private function flowMapEntry(array $k, array $v, int $n, int $c): string
    {
        $k = $this->fixAlias($k);
        if (self::chance(6)) {
            $key = $this->flowNode($k, $n, $c, false);
            if ($key !== '' && $this->lastStyle === 'plain-empty') $key .= ' ';
            return '?' . $this->sep($n, $c) . ($key === '' ? '' : $key . ' ') . $this->flowValue($v, $n, $c, $k, $key);
        }
        if ($k['k'] === 'alias') {
            $key = $this->aliasText() . ' ';
        } else {
            $key = $this->flowNode($k, $n, $c, false);
            if ($key !== '' && $this->lastStyle === 'plain-empty') $key .= ' ';
        }
        $v2 = $this->fixAlias($v);
        if (self::isEmptyScalar($v2) && $key !== '' && ($this->lastStyle === 'plain' || $k['k'] === 'alias') && self::chance(3)) {
            $this->ev[] = ['=VAL', null, null, [':', '']];
            return $key;
        }
        return $key . $this->flowValue($v, $n, $c, $k, $key);
    }

    // ---------------------------------------------------------------- scalars

    private function flowScalar(array $node, int $n, int $c, bool $allowEmpty): ?string
    {
        $v = $node['v'];
        $styles = [];
        if ($v === '' ? $allowEmpty : $this->plainOk($v, $c)) $styles[] = 'plain';
        if ($this->singleOk($v, $c)) $styles[] = 'single';
        $styles[] = 'double';
        $style = $styles[mt_rand(0, count($styles) - 1)];
        $this->lastStyle = $style === 'plain' && $v === '' ? 'plain-empty' : $style;
        $this->startEvent('=VAL', $node, [['plain' => ':', 'single' => "'", 'double' => '"'][$style], $v]);
        $key = self::isKey($c);
        $ind = max($n, 1);
        return match ($style) {
            'plain' => $this->foldText($v, $ind, $key, $n),
            'single' => "'" . $this->foldText(str_replace("'", "''", $v), $ind, $key, $n) . "'",
            'double' => '"' . $this->doubleText($v, $ind, $key) . '"',
        };
    }

    private const BAD = '/[\x00-\x08\x0B-\x1F\x7F]|\xC2[\x80-\x9F]|\xEF\xBB\xBF|\xE2\x80[\xA8\xA9]/';

    private function plainOk(string $v, int $c): bool
    {
        if (preg_match(self::BAD, $v) || str_contains($v, "\r")) return false;
        $flow = $c === self::FLOW_IN || $c === self::FLOW_KEY;
        if (self::isKey($c) && str_contains($v, "\n")) return false;
        if ($v[0] === "\n" || $v[-1] === "\n") return false;
        foreach (explode("\n", $v) as $i => $part) {
            if ($part === '') continue;
            if (preg_match('/^[ \t]|[ \t]$|:[ \t]|[ \t]#|:$|^(---|\.\.\.)/', $part)) return false;
            if ($flow && strpbrk($part, ',[]{}') !== false) return false;
            if ($i === 0) {
                $f = $part[0];
                if (strpbrk($f, "-?:,[]{}#&*!|>'\"%@`") !== false
                    && !(strpbrk($f, '?:-') !== false && strlen($part) > 1 && $part[1] !== ' ' && $part[1] !== "\t")) return false;
            } elseif ($part[0] === '#') {
                return false;
            }
        }
        return true;
    }

    private function singleOk(string $v, int $c): bool
    {
        if (preg_match(self::BAD, $v) || str_contains($v, "\r")) return false;
        if (self::isKey($c)) return !str_contains($v, "\n");
        return !preg_match('/[ \t]\n|\n[ \t]/', $v);
    }

    /** Writes text whose line breaks fold: single spaces may become breaks, k newlines become k empty lines. */
    private function foldText(string $v, int $ind, bool $key, int $n): string
    {
        if ($key) return $v;
        $out = '';
        $len = strlen($v);
        for ($i = 0; $i < $len; $i++) {
            $ch = $v[$i];
            if ($ch === "\n") {
                $k = 0;
                while ($i < $len && $v[$i] === "\n") { $k++; $i++; }
                $i--;
                $out .= "\n";
                for ($j = 0; $j < $k; $j++) $out .= $this->emptyLine($n) . "\n";
                $out .= self::sp($ind + mt_rand(0, 1));
                continue;
            }
            if ($ch === ' ' && $i > 0 && $i + 1 < $len && !ctype_space($v[$i - 1]) && !ctype_space($v[$i + 1])
                && $v[$i + 1] !== '#' && !preg_match('/^(---|\.\.\.)/', substr($v, $i + 1, 3)) && self::chance(4)) {
                $out .= "\n" . self::sp($ind + mt_rand(0, 2));
                continue;
            }
            $out .= $ch;
        }
        return $out;
    }

    private function emptyLine(int $n): string
    {
        return match (mt_rand(0, 3)) {
            0 => self::sp(max(0, $n - 1)),
            1 => self::sp($n) . "\t",
            default => '',
        };
    }

    private function doubleText(string $v, int $ind, bool $key): string
    {
        $chars = mb_str_split($v, 1, 'UTF-8');
        $out = '';
        $prevRaw = '';
        $broke = false;
        foreach ($chars as $i => $ch) {
            $next = $chars[$i + 1] ?? '';
            // [115]: after any line break the next line must start with content, so two breaks
            // (folded or escaped) cannot follow each other directly
            if (!$key && $i > 0 && !$broke && self::chance(12) && $ch !== ' ' && $ch !== "\t") {
                $out .= "\\\n" . self::sp($ind + mt_rand(0, 1)); // escaped line break: joins with nothing
            }
            $broke = false;
            if ($ch === ' ' && !$key && $prevRaw !== '' && $prevRaw !== ' ' && $prevRaw !== "\t"
                && $next !== '' && $next !== ' ' && $next !== "\t" && $next !== "\n" && self::chance(5)) {
                $out .= "\n" . self::sp($ind + mt_rand(0, 1)); // folded: becomes one space
                $prevRaw = ' ';
                $broke = true;
                continue;
            }
            $out .= $this->escape($ch, $prevRaw);
            $prevRaw = $out === '' ? '' : $out[-1];
        }
        return $out;
    }

    private function escape(string $ch, string $prev): string
    {
        $map = ['"' => '\\"', '\\' => '\\\\', "\n" => '\\n', "\0" => '\\0', "\x07" => '\\a', "\x08" => '\\b',
            "\x0B" => '\\v', "\x0C" => '\\f', "\r" => '\\r', "\x1B" => '\\e', "\u{85}" => '\\N', "\u{A0}" => '\\_',
            "\u{2028}" => '\\L', "\u{2029}" => '\\P'];
        if (isset($map[$ch])) return $map[$ch];
        $cp = mb_ord($ch, 'UTF-8');
        if ($cp < 0x20 && $ch !== "\t" || $cp === 0x7F || $cp === 0xFEFF || ($cp >= 0x80 && $cp < 0xA0)) {
            return $cp < 0x100 ? sprintf('\\x%02x', $cp) : sprintf('\\u%04X', $cp);
        }
        if ($ch === "\t") return self::chance(2) ? '\\t' : "\t";
        if (self::chance(15)) {
            return match (mt_rand(0, 3)) {
                0 => $cp < 0x100 ? sprintf('\\x%02X', $cp) : ($cp < 0x10000 ? sprintf('\\u%04x', $cp) : sprintf('\\U%08X', $cp)),
                1 => $cp < 0x10000 ? sprintf('\\u%04X', $cp) : sprintf('\\U%08X', $cp),
                2 => sprintf('\\U%08x', $cp),
                default => $ch === '/' ? '\\/' : ($ch === ' ' ? '\\ ' : $ch),
            };
        }
        return $ch;
    }

    /** A literal or folded block scalar after an indicator, or null if the value cannot be one. */
    private function blockScalar(array $node, int $n): ?string
    {
        $v = $node['v'];
        if (preg_match(self::BAD, $v) || str_contains($v, "\r") || trim($v, "\n") === '') return null;
        $body = rtrim($v, "\n");
        $trail = strlen($v) - strlen($body);
        $lines = explode("\n", $body);
        $first = '';
        foreach ($lines as $l) if ($l !== '') { $first = $l; break; }
        $folded = self::chance(2);
        $needInd = ($first[0] ?? '') === ' ' || ($folded && false);
        // at the top level (n = -1) the spec makes "|2" mean indentation 1; other parsers say 2
        if ($n < 0 && $needInd && $this->oracleSafe) return null;
        $explicit = $needInd || ($n >= 0 || !$this->oracleSafe) && self::chance(5);
        $m = $explicit ? mt_rand(1, 4) : mt_rand(1, 3);
        if ($n + $m < 1) $m = 1 - $n;
        $ind = $n + $m;
        $chomp = $trail === 0 ? '-' : ($trail === 1 ? '' : '+');
        $ii = $explicit ? (string) $m : '';
        $hdr = ($folded ? '>' : '|') . (self::chance(2) ? $ii . $chomp : $chomp . $ii);
        $props = $this->propsText($node);
        $out = ' ' . ($props !== '' ? $props . ' ' : '') . $hdr . (self::chance(8) ? ' # h' : '') . "\n";
        $pad = self::sp($ind);
        $emptyLine = fn() => self::chance(3) ? self::sp(mt_rand(0, $ind)) : '';
        if (!$folded) {
            foreach ($lines as $l) $out .= ($l === '' ? $emptyLine() : $pad . $l) . "\n";
        } else {
            // T0 \n^a1 T1 ...: between two "normal" lines a newlines become a empty lines, otherwise a-1
            $isNormal = fn(string $l) => $l !== '' && $l[0] !== ' ' && $l[0] !== "\t";
            $prev = null;
            $empties = 0;
            foreach ($lines as $l) {
                if ($l === '') { $empties++; continue; }
                if ($prev === null) {
                    for ($j = 0; $j < $empties; $j++) $out .= $emptyLine() . "\n";
                } else {
                    $a = $empties + 1;
                    $k = ($isNormal($prev) && $isNormal($l)) ? $a : $a - 1;
                    for ($j = 0; $j < $k; $j++) $out .= $emptyLine() . "\n";
                }
                if ($isNormal($l)) {
                    // wrap at single spaces: folds back to a space
                    $l = preg_replace_callback('/(?<=\S) (?=\S)/', fn() => self::chance(4) ? "\n" . $pad : ' ', $l);
                }
                $out .= $pad . $l . "\n";
                $prev = $l;
                $empties = 0;
            }
        }
        for ($j = 1; $j < $trail; $j++) $out .= $emptyLine() . "\n";
        $this->startEvent('=VAL', $node, [$folded ? '>' : '|', $v]);
        $this->lastStyle = 'block';
        return $out;
    }
}
