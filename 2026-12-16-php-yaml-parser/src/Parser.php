<?php
declare(strict_types=1);

namespace Yarrow;

/**
 * YAML 1.2 parser that follows the spec's grammar production by production.
 *
 * Every method named after a production (sIndent, nsPlainOneLine, lBlockMapping, ...)
 * implements the production with the same number in YAML 1.2.2 chapter 5-9, with the
 * same context parameters n (indentation) and c (context). Methods return true and
 * advance $p on success, or return false with $p and the event list left untouched.
 *
 * The output is the event stream (the same model libyaml and the yaml-test-suite use).
 */
final class Parser
{
    public const BLOCK_OUT = 0, BLOCK_IN = 1, FLOW_OUT = 2, FLOW_IN = 3, BLOCK_KEY = 4, FLOW_KEY = 5;

    private string $s = '';
    private int $len = 0;
    private int $p = 0;
    /** @var list<array> events: [type, anchor, tag, extra] */
    private array $ev = [];
    /** @var array<int,true> positions of c-forbidden markers (--- / ... at column 0) */
    private array $forbid = [];
    private int $far = 0;
    /** @var array<string,string> tag handles of the current document */
    private array $handles = [];
    private bool $yamlDirective = false;
    private array $memo = [];
    /** @var array{0:int,1:string}|null an explanation tied to the furthest position reached */
    private ?array $hint = null;

    /** @return list<array> */
    public function parse(string $src): array
    {
        // A last line made only of white space is still a line (yaml-test-suite JEF9, L24T).
        if (preg_match('/(?:\A|[\r\n])[ \t]+\z/', $src)) $src .= "\n";
        $this->s = $src;
        $this->len = strlen($src);
        $this->p = 0;
        $this->ev = [];
        $this->far = 0;
        $this->memo = [];
        $this->hint = null;
        $this->forbid = [];
        if (preg_match_all('/(?:\A|(?<=\n)|(?<=\r))(?:---|\.\.\.)(?=[ \t\r\n]|\z)/', $src, $m, PREG_OFFSET_CAPTURE)) {
            foreach ($m[0] as [, $off]) $this->forbid[$off] = true;
        }
        $this->lYamlStream();
        return $this->ev;
    }

    /** Render events in the yaml-test-suite text format. */
    public static function formatEvents(array $events): string
    {
        $out = '';
        foreach ($events as [$t, $anchor, $tag, $x]) {
            $line = $t;
            switch ($t) {
                case '+DOC': if ($x) $line .= ' ---'; break;
                case '-DOC': if ($x) $line .= ' ...'; break;
                case '+MAP': if ($x) $line .= ' {}'; break;
                case '+SEQ': if ($x) $line .= ' []'; break;
                case '=ALI': $line .= ' *' . $anchor; $anchor = null; break;
            }
            if ($anchor !== null) $line .= ' &' . $anchor;
            if ($tag !== null) $line .= ' <' . $tag . '>';
            if ($t === '=VAL') {
                $line .= ' ' . $x[0] . strtr($x[1], ["\\" => '\\\\', "\x08" => '\\b', "\n" => '\\n', "\r" => '\\r', "\t" => '\\t']);
            }
            $out .= $line . "\n";
        }
        return $out;
    }

    // ------------------------------------------------------------------ errors

    private function fail(string $msg, ?int $at = null): never
    {
        if ($at === null && $this->hint !== null && $this->hint[0] >= $this->far) $msg = $this->hint[1];
        $at ??= max($this->far, $this->p);
        $before = substr($this->s, 0, $at);
        $line = substr_count($before, "\n") + 1;
        $col = $at - (int) strrpos("\n" . $before, "\n") + 1;
        throw new ParseError(sprintf('%s at line %d, column %d', $msg, $line, $col), $line, $col);
    }

    // ------------------------------------------------------------------ chapter 5: characters

    private function eof(): bool
    {
        return $this->p >= $this->len || isset($this->forbid[$this->p]);
    }

    private function ch(int $off = 0): string
    {
        $i = $this->p + $off;
        if ($i >= $this->len || isset($this->forbid[$i])) return '';
        return $this->s[$i];
    }

    private function adv(int $n = 1): true
    {
        $this->p += $n;
        if ($this->p > $this->far) $this->far = $this->p;
        return true;
    }

    private static function isNbChar(string $c): bool
    {
        if ($c === '') return false;
        $o = ord($c);
        return $o === 9 || ($o >= 0x20 && $o !== 0x7F);
    }

    private static function isWhite(string $c): bool { return $c === ' ' || $c === "\t"; }
    private static function isBreak(string $c): bool { return $c === "\n" || $c === "\r"; }
    private static function isNsChar(string $c): bool { return $c !== ' ' && $c !== "\t" && self::isNbChar($c); }
    private static function isFlowInd(string $c): bool { return $c !== '' && strpbrk($c, ',[]{}') !== false; }
    private static function isIndicator(string $c): bool { return $c !== '' && strpbrk($c, "-?:,[]{}#&*!|>'\"%@`") !== false; }
    private static function isWordChar(string $c): bool { return $c !== '' && (ctype_alnum($c) || $c === '-'); }
    private static function isHex(string $c): bool { return $c !== '' && ctype_xdigit($c); }

    private function isUriCharAt(int $off): int
    {
        $c = $this->ch($off);
        if ($c === '%') return (self::isHex($this->ch($off + 1)) && self::isHex($this->ch($off + 2))) ? 3 : 0;
        if (self::isWordChar($c) || ($c !== '' && strpbrk($c, "#;/?:@&=+\$,_.!~*'()[]") !== false)) return 1;
        return 0;
    }

    private function isTagCharAt(int $off): int
    {
        $c = $this->ch($off);
        if ($c === '!' || self::isFlowInd($c)) return 0;
        return $this->isUriCharAt($off);
    }

    private function lit(string $t): bool
    {
        $l = strlen($t);
        for ($i = 0; $i < $l; $i++) if ($this->ch($i) !== $t[$i]) return false;
        return $this->adv($l);
    }

    private function startOfLine(): bool
    {
        return $this->p === 0 || $this->s[$this->p - 1] === "\n" || $this->s[$this->p - 1] === "\r"
            || ($this->p === 3 && substr($this->s, 0, 3) === "\xEF\xBB\xBF");
    }

    private function bBreak(): bool
    {
        $c = $this->ch();
        if ($c === "\r") return $this->adv($this->ch(1) === "\n" ? 2 : 1);
        if ($c === "\n") return $this->adv();
        return false;
    }

    private function whites(): void
    {
        while (self::isWhite($this->ch())) $this->adv();
    }

    // ------------------------------------------------------------------ chapter 6: structure

    /** [63] s-indent(n) */
    private function sIndent(int $n): bool
    {
        for ($i = 0; $i < $n; $i++) if ($this->ch($i) !== ' ') return false;
        if ($n > 0) $this->adv($n);
        return true;
    }

    private function countSpaces(): int
    {
        $k = 0;
        while ($this->ch($k) === ' ') $k++;
        return $k;
    }

    /** [64] s-indent(<n) */
    private function sIndentLt(int $n): bool
    {
        $k = $this->countSpaces();
        if ($k >= $n) return false;
        if ($k) $this->adv($k);
        return true;
    }

    /** [65] s-indent(<=n) */
    private function sIndentLe(int $n): bool
    {
        $k = $this->countSpaces();
        if ($k > $n) return false;
        if ($k) $this->adv($k);
        return true;
    }

    /** [66] s-separate-in-line */
    private function sSeparateInLine(): bool
    {
        if (self::isWhite($this->ch())) { $this->whites(); return true; }
        return $this->startOfLine();
    }

    /** [67] s-line-prefix(n,c) */
    private function sLinePrefix(int $n, int $c): bool
    {
        return ($c === self::BLOCK_OUT || $c === self::BLOCK_IN) ? $this->sIndent($n) : $this->sFlowLinePrefix($n);
    }

    /** [69] s-flow-line-prefix(n) */
    private function sFlowLinePrefix(int $n): bool
    {
        if (!$this->sIndent($n)) return false;
        $this->whites();
        return true;
    }

    /** [70] l-empty(n,c) */
    private function lEmpty(int $n, int $c): bool
    {
        $p = $this->p;
        if (($this->sLinePrefix($n, $c) || $this->restore($p) && $this->sIndentLt($n)) && $this->bBreak()) return true;
        $this->p = $p;
        return false;
    }

    private function restore(int $p): true { $this->p = $p; return true; }

    /** [71] b-l-trimmed(n,c) */
    private function bLTrimmed(int $n, int $c): bool
    {
        $p = $this->p;
        if (!$this->bBreak() || !$this->lEmpty($n, $c)) { $this->p = $p; return false; }
        while ($this->lEmpty($n, $c));
        return true;
    }

    /** [73] b-l-folded(n,c) */
    private function bLFolded(int $n, int $c): bool
    {
        return $this->bLTrimmed($n, $c) || $this->bBreak();
    }

    /** [74] s-flow-folded(n) */
    private function sFlowFolded(int $n): bool
    {
        $p = $this->p;
        $this->whites();
        if ($this->bLFolded($n, self::FLOW_IN) && $this->sFlowLinePrefix($n)) return true;
        $this->p = $p;
        return false;
    }

    /** [75] c-nb-comment-text */
    private function cNbCommentText(): bool
    {
        if ($this->ch() !== '#') return false;
        $this->adv();
        while (self::isNbChar($this->ch())) $this->adv();
        return true;
    }

    /** [76] b-comment */
    private function bComment(): bool
    {
        return $this->bBreak() || $this->eof();
    }

    /** [77] s-b-comment */
    private function sBComment(): bool
    {
        $p = $this->p;
        if ($this->sSeparateInLine()) $this->cNbCommentText(); else $this->p = $p;
        if ($this->bComment()) return true;
        $this->p = $p;
        return false;
    }

    /** [78] l-comment */
    private function lComment(): bool
    {
        $p = $this->p;
        if ($this->sSeparateInLine()) {
            $this->cNbCommentText();
            if ($this->bComment()) return true;
        }
        $this->p = $p;
        return false;
    }

    /** [79] s-l-comments */
    private function sLComments(): bool
    {
        if (!$this->sBComment() && !$this->startOfLine()) return false;
        while (true) {
            $p = $this->p;
            if (!$this->lComment() || $this->p === $p) break;
        }
        return true;
    }

    /** [80] s-separate(n,c) */
    private function sSeparate(int $n, int $c): bool
    {
        if ($c === self::BLOCK_KEY || $c === self::FLOW_KEY) return $this->sSeparateInLine();
        return $this->sSeparateLines($n);
    }

    /** [81] s-separate-lines(n) */
    private function sSeparateLines(int $n): bool
    {
        $p = $this->p;
        if ($this->sLComments() && $this->sFlowLinePrefix($n)) return true;
        $this->p = $p;
        return $this->sSeparateInLine();
    }

    /** [82] l-directive */
    private function lDirective(): bool
    {
        $p = $this->p;
        if ($this->ch() !== '%') return false;
        $this->adv();
        $name = $this->peekWord();
        if ($name === 'YAML') {
            $ok = $this->nsYamlDirective();
        } elseif ($name === 'TAG') {
            $ok = $this->nsTagDirective();
        } else {
            $ok = $this->nsReservedDirective();
        }
        if ($ok && $this->sLComments()) return true;
        $this->p = $p;
        return false;
    }

    private function peekWord(): string
    {
        $k = 0;
        while (self::isNsChar($this->ch($k))) $k++;
        return substr($this->s, $this->p, $k);
    }

    /** [83] ns-reserved-directive */
    private function nsReservedDirective(): bool
    {
        if (!self::isNsChar($this->ch())) return false;
        while (self::isNsChar($this->ch())) $this->adv();
        while (true) {
            $p = $this->p;
            if ($this->sSeparateInLine() && self::isNsChar($this->ch()) && $this->ch() !== '#') {
                while (self::isNsChar($this->ch())) $this->adv();
            } else { $this->p = $p; break; }
        }
        return true;
    }

    /** [86] ns-yaml-directive */
    private function nsYamlDirective(): bool
    {
        if (!$this->lit('YAML') || !self::isWhite($this->ch()) || !$this->sSeparateInLine()) return false;
        if (!ctype_digit($this->ch())) return false;
        while (ctype_digit($this->ch())) $this->adv();
        if (!$this->lit('.') || !ctype_digit($this->ch())) return false;
        while (ctype_digit($this->ch())) $this->adv();
        if ($this->yamlDirective) $this->fail('Duplicate %YAML directive');
        $this->yamlDirective = true;
        return true;
    }

    /** [88] ns-tag-directive */
    private function nsTagDirective(): bool
    {
        if (!$this->lit('TAG') || !self::isWhite($this->ch()) || !$this->sSeparateInLine()) return false;
        $h = $this->cTagHandle();
        if ($h === null || !self::isWhite($this->ch()) || !$this->sSeparateInLine()) return false;
        $start = $this->p;
        if ($this->ch() === '!') {
            $this->adv();
        } elseif (!($k = $this->isTagCharAt(0))) {
            return false;
        } else {
            $this->adv($k);
        }
        while ($k = $this->isUriCharAt(0)) $this->adv($k);
        $prefix = substr($this->s, $start, $this->p - $start);
        if (isset($this->handles['#' . $h])) $this->fail("Duplicate %TAG handle $h");
        $this->handles['#' . $h] = rawurldecode($prefix);
        return true;
    }

    /** [89] c-tag-handle (named | secondary | primary) */
    private function cTagHandle(): ?string
    {
        if ($this->ch() !== '!') return null;
        $k = 1;
        while (self::isWordChar($this->ch($k))) $k++;
        if ($k > 1 && $this->ch($k) === '!') {
            $h = substr($this->s, $this->p, $k + 1);
            $this->adv($k + 1);
            return $h;
        }
        if ($this->ch(1) === '!') { $this->adv(2); return '!!'; }
        $this->adv();
        return '!';
    }

    /**
     * [96] c-ns-properties(n,c), all parses: the two-part form may span a line break, so the
     * shorter one-part parse is a separate alternative. Returns list of [[anchor, tag], endPos].
     */
    private function propsAlternatives(int $n, int $c): array
    {
        $p = $this->p;
        $out = [];
        if (($pr = $this->cNsProperties($n, $c)) !== null) {
            $out[] = [$pr, $this->p];
            if ($pr[0] !== null && $pr[1] !== null) {
                $this->p = $p;
                $one = $this->ch() === '&' ? [$this->cNsAnchorProperty(), null] : [null, $this->cNsTagProperty()];
                $out[] = [$one, $this->p];
            }
        }
        $this->p = $p;
        return $out;
    }

    private function cNsProperties(int $n, int $c): ?array
    {
        $p = $this->p;
        if (($tag = $this->cNsTagProperty()) !== null) {
            $q = $this->p;
            if ($this->sSeparate($n, $c) && ($a = $this->cNsAnchorProperty()) !== null) return [$a, $tag];
            $this->p = $q;
            return [null, $tag];
        }
        $this->p = $p;
        if (($a = $this->cNsAnchorProperty()) !== null) {
            $q = $this->p;
            if ($this->sSeparate($n, $c) && ($tag = $this->cNsTagProperty()) !== null) return [$a, $tag];
            $this->p = $q;
            return [$a, null];
        }
        $this->p = $p;
        return null;
    }

    /** [97] c-ns-tag-property: returns the resolved tag */
    private function cNsTagProperty(): ?string
    {
        if ($this->ch() !== '!') return null;
        $p = $this->p;
        // [98] verbatim
        if ($this->ch(1) === '<') {
            $this->adv(2);
            $start = $this->p;
            while ($k = $this->isUriCharAt(0)) $this->adv($k);
            if ($this->p > $start && $this->ch() === '>') {
                $t = substr($this->s, $start, $this->p - $start);
                $this->adv();
                return $t; // verbatim: delivered as written
            }
            $this->p = $p;
            return null;
        }
        // [99] shorthand
        $h = $this->cTagHandle();
        $start = $this->p;
        while ($k = $this->isTagCharAt(0)) $this->adv($k);
        if ($this->p > $start) {
            $suffix = rawurldecode(substr($this->s, $start, $this->p - $start));
            if (isset($this->handles['#' . $h])) return $this->handles['#' . $h] . $suffix;
            if ($h === '!') return '!' . $suffix;
            if ($h === '!!') return 'tag:yaml.org,2002:' . $suffix;
            $this->fail("Undefined tag handle $h", $p);
        }
        // [100] non-specific
        $this->p = $p + 1;
        return '!';
    }

    /** [101] c-ns-anchor-property */
    private function cNsAnchorProperty(): ?string
    {
        if ($this->ch() !== '&') return null;
        return $this->anchorName(1);
    }

    private function anchorName(int $skip): ?string
    {
        $k = $skip;
        while (($c = $this->ch($k)) !== '' && self::isNsChar($c) && !self::isFlowInd($c)) $k++;
        if ($k === $skip) return null;
        $name = substr($this->s, $this->p + $skip, $k - $skip);
        $this->adv($k);
        return $name;
    }

    // ------------------------------------------------------------------ chapter 7: flow styles

    private function emit(string $t, ?array $props = null, mixed $x = null): void
    {
        $this->ev[] = [$t, $props[0] ?? null, $props[1] ?? null, $x];
    }

    /** Drops events emitted after $mark (backtracking). Pops, since array_splice reindexes everything. */
    /** Remembers why a construct opened at $start did not close, if this is the furthest failure. */
    private function unclosed(string $what, int $start): void
    {
        if ($this->far >= ($this->hint[0] ?? -1)) {
            $before = substr($this->s, 0, $start);
            $line = substr_count($before, "\n") + 1;
            $col = $start - (int) strrpos("\n" . $before, "\n") + 1;
            $this->hint = [$this->far, "$what opened at line $line, column $col is not closed (or its content is not indented enough)"];
        }
    }

    private function cut(int $mark): void
    {
        for ($n = count($this->ev); $n > $mark; $n--) array_pop($this->ev);
    }

    /** [104] c-ns-alias-node */
    private function cNsAliasNode(): bool
    {
        if ($this->ch() !== '*') return false;
        $name = $this->anchorName(1);
        if ($name === null) return false;
        $this->ev[] = ['=ALI', $name, null, null];
        return true;
    }

    /** [105] e-scalar */
    private function eScalar(?array $props = null): true
    {
        $this->emit('=VAL', $props, [':', '']);
        return true;
    }

    private function inFlow(int $c): int
    {
        return ($c === self::FLOW_OUT || $c === self::FLOW_IN) ? self::FLOW_IN : self::FLOW_KEY;
    }

    // --- double quoted

    private function nbDoubleChar(): bool
    {
        $c = $this->ch();
        if ($c === '\\') {
            $e = $this->ch(1);
            if ($e !== '' && strpbrk($e, "0abt\tnvfre \"/\\N_LP") !== false) return $this->adv(2);
            $len = ['x' => 2, 'u' => 4, 'U' => 8][$e] ?? 0;
            if (!$len) return false;
            for ($i = 2; $i < 2 + $len; $i++) if (!self::isHex($this->ch($i))) return false;
            return $this->adv(2 + $len);
        }
        if ($c === '"' || $c === '' || !($c === "\t" || ord($c) >= 0x20)) return false;
        return $this->adv();
    }

    private function nsDoubleChar(): bool
    {
        return !self::isWhite($this->ch()) && $this->nbDoubleChar();
    }

    /** [112] s-double-escaped(n) */
    private function sDoubleEscaped(int $n): bool
    {
        $p = $this->p;
        $this->whites();
        if ($this->ch() === '\\' && self::isBreak($this->ch(1))) {
            $this->adv();
            $this->bBreak();
            while ($this->lEmpty($n, self::FLOW_IN));
            if ($this->sFlowLinePrefix($n)) return true;
        }
        $this->p = $p;
        return false;
    }

    /** [114] nb-ns-double-in-line */
    private function nbNsDoubleInLine(): void
    {
        while (true) {
            $p = $this->p;
            $this->whites();
            if (!$this->nsDoubleChar()) { $this->p = $p; return; }
        }
    }

    /** [115] s-double-next-line(n) */
    private function sDoubleNextLine(int $n): bool
    {
        if (!$this->sDoubleEscaped($n) && !$this->sFlowFolded($n)) return false;
        $p = $this->p;
        if ($this->nsDoubleChar()) {
            $this->nbNsDoubleInLine();
            if (!$this->sDoubleNextLine($n)) $this->whites();
        } else {
            $this->p = $p;
        }
        return true;
    }

    /** [109] c-double-quoted(n,c) */
    private function cDoubleQuoted(int $n, int $c, ?array $props): bool
    {
        if ($this->ch() !== '"') return false;
        $p = $this->p;
        $this->adv();
        $start = $this->p;
        if ($c === self::BLOCK_KEY || $c === self::FLOW_KEY) {
            while ($this->nbDoubleChar());
        } else {
            $this->nbNsDoubleInLine();
            if (!$this->sDoubleNextLine($n)) $this->whites();
        }
        if ($this->ch() !== '"') { $this->unclosed('Double-quoted scalar', $p); $this->p = $p; return false; }
        $raw = substr($this->s, $start, $this->p - $start);
        $this->adv();
        $this->emit('=VAL', $props, ['"', Scalar::doubleQuoted($raw)]);
        return true;
    }

    // --- single quoted

    private function nbSingleChar(): bool
    {
        $c = $this->ch();
        if ($c === "'") return $this->ch(1) === "'" ? $this->adv(2) : false;
        if ($c === '' || !($c === "\t" || ord($c) >= 0x20)) return false;
        return $this->adv();
    }

    private function nsSingleChar(): bool
    {
        return !self::isWhite($this->ch()) && $this->nbSingleChar();
    }

    private function nbNsSingleInLine(): void
    {
        while (true) {
            $p = $this->p;
            $this->whites();
            if (!$this->nsSingleChar()) { $this->p = $p; return; }
        }
    }

    /** [124] s-single-next-line(n) */
    private function sSingleNextLine(int $n): bool
    {
        if (!$this->sFlowFolded($n)) return false;
        $p = $this->p;
        if ($this->nsSingleChar()) {
            $this->nbNsSingleInLine();
            if (!$this->sSingleNextLine($n)) $this->whites();
        } else {
            $this->p = $p;
        }
        return true;
    }

    /** [120] c-single-quoted(n,c) */
    private function cSingleQuoted(int $n, int $c, ?array $props): bool
    {
        if ($this->ch() !== "'") return false;
        $p = $this->p;
        $this->adv();
        $start = $this->p;
        if ($c === self::BLOCK_KEY || $c === self::FLOW_KEY) {
            while ($this->nbSingleChar());
        } else {
            $this->nbNsSingleInLine();
            if (!$this->sSingleNextLine($n)) $this->whites();
        }
        if ($this->ch() !== "'") { $this->unclosed('Single-quoted scalar', $p); $this->p = $p; return false; }
        $raw = substr($this->s, $start, $this->p - $start);
        $this->adv();
        $this->emit('=VAL', $props, ["'", str_replace("''", "'", Scalar::fold($raw))]);
        return true;
    }

    // --- plain

    private function plainSafe(int $c, string $ch): bool
    {
        if (!self::isNsChar($ch)) return false;
        return ($c === self::FLOW_IN || $c === self::FLOW_KEY) ? !self::isFlowInd($ch) : true;
    }

    /** [126] ns-plain-first(c) */
    private function nsPlainFirst(int $c): bool
    {
        $ch = $this->ch();
        if (self::isNsChar($ch) && !self::isIndicator($ch)) return $this->adv();
        if (($ch === '?' || $ch === ':' || $ch === '-') && $this->plainSafe($c, $this->ch(1))) return $this->adv();
        return false;
    }

    /** [130] ns-plain-char(c) */
    private function nsPlainChar(int $c): bool
    {
        $ch = $this->ch();
        if ($ch === ':') return $this->plainSafe($c, $this->ch(1)) ? $this->adv() : false;
        if ($ch === '#') return ($this->p > 0 && self::isNsChar($this->s[$this->p - 1])) ? $this->adv() : false;
        return $this->plainSafe($c, $ch) ? $this->adv() : false;
    }

    /** [132] nb-ns-plain-in-line(c) */
    private function nbNsPlainInLine(int $c): void
    {
        while (true) {
            $p = $this->p;
            $this->whites();
            if (!$this->nsPlainChar($c)) { $this->p = $p; return; }
        }
    }

    /** [131] ns-plain(n,c) */
    private function nsPlain(int $n, int $c, ?array $props): bool
    {
        $start = $this->p;
        if (!$this->nsPlainFirst($c)) return false;
        $this->nbNsPlainInLine($c);
        if ($c === self::FLOW_OUT || $c === self::FLOW_IN) {
            // [134] s-ns-plain-next-line(n,c)*
            while (true) {
                $p = $this->p;
                if ($this->sFlowFolded($n) && $this->nsPlainChar($c)) {
                    $this->nbNsPlainInLine($c);
                } else { $this->p = $p; break; }
            }
        }
        $this->emit('=VAL', $props, [':', Scalar::fold(substr($this->s, $start, $this->p - $start))]);
        return true;
    }

    // --- flow collections

    /** [137] c-flow-sequence(n,c) */
    private function cFlowSequence(int $n, int $c, ?array $props): bool
    {
        if ($this->ch() !== '[') return false;
        $start = $this->p;
        return $this->memoized('S', $n, $c, $props, function () use ($n, $c, $start): bool {
            $this->adv();
            $this->emit('+SEQ', null, true);
            $this->sSeparate($n, $c);
            $c2 = $this->inFlow($c);
            if ($this->nsFlowSeqEntry($n, $c2)) {
                while (true) {
                    $this->sSeparate($n, $c2);
                    if ($this->ch() !== ',') break;
                    $this->adv();
                    $this->sSeparate($n, $c2);
                    if (!$this->nsFlowSeqEntry($n, $c2)) break;
                }
            }
            if ($this->ch() !== ']') { $this->unclosed('Flow sequence "["', $start); return false; }
            $this->adv();
            $this->emit('-SEQ');
            return true;
        });
    }

    /** [140] c-flow-mapping(n,c) */
    private function cFlowMapping(int $n, int $c, ?array $props): bool
    {
        if ($this->ch() !== '{') return false;
        $start = $this->p;
        return $this->memoized('M', $n, $c, $props, function () use ($n, $c, $start): bool {
            $this->adv();
            $this->emit('+MAP', null, true);
            $this->sSeparate($n, $c);
            $c2 = $this->inFlow($c);
            if ($this->nsFlowMapEntry($n, $c2)) {
                while (true) {
                    $this->sSeparate($n, $c2);
                    if ($this->ch() !== ',') break;
                    $this->adv();
                    $this->sSeparate($n, $c2);
                    if (!$this->nsFlowMapEntry($n, $c2)) break;
                }
            }
            if ($this->ch() !== '}') { $this->unclosed('Flow mapping "{"', $start); return false; }
            $this->adv();
            $this->emit('-MAP');
            return true;
        });
    }

    /** Flow collections are re-parsed in several contexts during backtracking; memoize them. */
    private function memoized(string $kind, int $n, int $c, ?array $props, \Closure $f): bool
    {
        $key = $kind . $this->p . ':' . $n . ':' . $c;
        $mark = count($this->ev);
        if (isset($this->memo[$key])) {
            [$end, $events] = $this->memo[$key];
            if ($end < 0) return false;
            array_push($this->ev, ...$events);
        } else {
            $p = $this->p;
            if (!$f()) {
                $this->p = $p;
                $this->cut($mark);
                $this->memo[$key] = [-1, null];
                return false;
            }
            $this->memo[$key] = [$this->p, array_slice($this->ev, $mark)];
            $end = $this->p;
        }
        $this->p = $end;
        if ($props !== null) { $this->ev[$mark][1] = $props[0]; $this->ev[$mark][2] = $props[1]; }
        return true;
    }

    /** [139] ns-flow-seq-entry(n,c) */
    private function nsFlowSeqEntry(int $n, int $c): bool
    {
        return $this->nsFlowPair($n, $c) || $this->nsFlowNode($n, $c);
    }

    /** [142] ns-flow-map-entry(n,c) */
    private function nsFlowMapEntry(int $n, int $c): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        if ($this->ch() === '?') {
            $this->adv();
            if ($this->sSeparate($n, $c) && $this->nsFlowMapExplicitEntry($n, $c)) return true;
            $this->p = $p;
            $this->cut($mark);
        }
        return $this->nsFlowMapImplicitEntry($n, $c);
    }

    /** [143] ns-flow-map-explicit-entry(n,c) */
    private function nsFlowMapExplicitEntry(int $n, int $c): bool
    {
        if ($this->nsFlowMapImplicitEntry($n, $c)) return true;
        $this->eScalar();
        $this->eScalar();
        return true;
    }

    /** [144] ns-flow-map-implicit-entry(n,c) */
    private function nsFlowMapImplicitEntry(int $n, int $c): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        foreach (['nsFlowMapYamlKeyEntry', 'cNsFlowMapEmptyKeyEntry', 'cNsFlowMapJsonKeyEntry'] as $alt) {
            if ($this->$alt($n, $c) && $this->flowEntryEnds($n, $c)) return true;
            $this->p = $p;
            $this->cut($mark);
        }
        return false;
    }

    /**
     * The grammar is a CFG, not a PEG: an alternative that matches but leaves the flow
     * collection unparseable must give way to the next one. Every flow entry is followed
     * by optional separation and then ',' or a closing bracket.
     */
    private function flowEntryEnds(int $n, int $c): bool
    {
        $p = $this->p;
        $this->sSeparate($n, $c);
        $ch = $this->ch();
        $this->p = $p;
        return $ch === ',' || $ch === '}' || $ch === ']';
    }

    /** [145] ns-flow-map-yaml-key-entry(n,c) */
    private function nsFlowMapYamlKeyEntry(int $n, int $c): bool
    {
        if (!$this->nsFlowYamlNode($n, $c)) return false;
        $p = $this->p;
        $mark = count($this->ev);
        $this->sSeparate($n, $c);
        if ($this->cNsFlowMapSeparateValue($n, $c)) return true;
        $this->p = $p;
        $this->cut($mark);
        return $this->eScalar();
    }

    /** [146] c-ns-flow-map-empty-key-entry(n,c) */
    private function cNsFlowMapEmptyKeyEntry(int $n, int $c): bool
    {
        $mark = count($this->ev);
        $this->eScalar();
        if ($this->cNsFlowMapSeparateValue($n, $c)) return true;
        $this->cut($mark);
        return false;
    }

    /** [147] c-ns-flow-map-separate-value(n,c) */
    private function cNsFlowMapSeparateValue(int $n, int $c): bool
    {
        if ($this->ch() !== ':' || $this->plainSafe($c, $this->ch(1))) return false;
        $p = $this->p;
        $this->adv();
        $q = $this->p;
        $mark = count($this->ev);
        if ($this->sSeparate($n, $c) && $this->nsFlowNode($n, $c)) return true;
        $this->p = $q;
        $this->cut($mark);
        return $this->eScalar();
    }

    /** [148] c-ns-flow-map-json-key-entry(n,c) */
    private function cNsFlowMapJsonKeyEntry(int $n, int $c): bool
    {
        if (!$this->cFlowJsonNode($n, $c)) return false;
        $p = $this->p;
        $mark = count($this->ev);
        $this->sSeparate($n, $c);
        if ($this->cNsFlowMapAdjacentValue($n, $c)) return true;
        $this->p = $p;
        $this->cut($mark);
        return $this->eScalar();
    }

    /** [149] c-ns-flow-map-adjacent-value(n,c) */
    private function cNsFlowMapAdjacentValue(int $n, int $c): bool
    {
        if ($this->ch() !== ':') return false;
        $this->adv();
        $q = $this->p;
        $mark = count($this->ev);
        $this->sSeparate($n, $c);
        if ($this->nsFlowNode($n, $c)) return true;
        $this->p = $q;
        $this->cut($mark);
        return $this->eScalar();
    }

    /** [150] ns-flow-pair(n,c): a single-pair mapping inside a flow sequence */
    private function nsFlowPair(int $n, int $c): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        $this->emit('+MAP', null, true);
        if ($this->ch() === '?') {
            $this->adv();
            if ($this->sSeparate($n, $c) && $this->nsFlowMapExplicitEntry($n, $c)) {
                $this->emit('-MAP');
                return true;
            }
            $this->p = $p;
            $this->cut($mark + 1);
        }
        foreach (['nsFlowPairYamlKeyEntry', 'cNsFlowMapEmptyKeyEntry', 'cNsFlowPairJsonKeyEntry'] as $alt) {
            if ($this->$alt($n, $c) && $this->flowEntryEnds($n, $c)) {
                $this->emit('-MAP');
                return true;
            }
            $this->p = $p;
            $this->cut($mark + 1);
        }
        $this->p = $p;
        $this->cut($mark);
        return false;
    }

    /** [152] ns-flow-pair-yaml-key-entry(n,c) */
    private function nsFlowPairYamlKeyEntry(int $n, int $c): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        if ($this->nsSImplicitYamlKey(self::FLOW_KEY) && $this->cNsFlowMapSeparateValue($n, $c)) return true;
        $this->p = $p;
        $this->cut($mark);
        return false;
    }

    /** [153] c-ns-flow-pair-json-key-entry(n,c) */
    private function cNsFlowPairJsonKeyEntry(int $n, int $c): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        if ($this->cSImplicitJsonKey(self::FLOW_KEY) && $this->cNsFlowMapAdjacentValue($n, $c)) return true;
        $this->p = $p;
        $this->cut($mark);
        return false;
    }

    /** [154] ns-s-implicit-yaml-key(c) */
    private function nsSImplicitYamlKey(int $c): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        if (!$this->nsFlowYamlNode(0, $c)) return false;
        if ($this->p - $p > 1024) { $this->p = $p; $this->cut($mark); return false; }
        $this->sSeparateInLineOpt();
        return true;
    }

    /** [155] c-s-implicit-json-key(c) */
    private function cSImplicitJsonKey(int $c): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        if (!$this->cFlowJsonNode(0, $c)) return false;
        if ($this->p - $p > 1024) { $this->p = $p; $this->cut($mark); return false; }
        $this->sSeparateInLineOpt();
        return true;
    }

    private function sSeparateInLineOpt(): void
    {
        $this->whites();
    }

    /** [156]+[157]+[158] flow content */
    private function nsFlowYamlContent(int $n, int $c, ?array $props): bool
    {
        return $this->nsPlain($n, $c, $props);
    }

    private function cFlowJsonContent(int $n, int $c, ?array $props): bool
    {
        return match ($this->ch()) {
            '[' => $this->cFlowSequence($n, $c, $props),
            '{' => $this->cFlowMapping($n, $c, $props),
            "'" => $this->cSingleQuoted($n, $c, $props),
            '"' => $this->cDoubleQuoted($n, $c, $props),
            default => false,
        };
    }

    private function nsFlowContent(int $n, int $c, ?array $props): bool
    {
        return $this->nsFlowYamlContent($n, $c, $props) || $this->cFlowJsonContent($n, $c, $props);
    }

    /** [159] ns-flow-yaml-node(n,c) */
    private function nsFlowYamlNode(int $n, int $c): bool
    {
        if ($this->cNsAliasNode() || $this->nsFlowYamlContent($n, $c, null)) return true;
        return $this->withProps($n, $c, fn(array $pr) => $this->nsFlowYamlContent($n, $c, $pr));
    }

    /** [160] c-flow-json-node(n,c) */
    private function cFlowJsonNode(int $n, int $c): bool
    {
        $p = $this->p;
        foreach ($this->propsAlternatives($n, $c) as [$pr, $end]) {
            $this->p = $end;
            if ($this->sSeparate($n, $c) && $this->cFlowJsonContent($n, $c, $pr)) return true;
        }
        $this->p = $p;
        return $this->cFlowJsonContent($n, $c, null);
    }

    /** [161] ns-flow-node(n,c) */
    private function nsFlowNode(int $n, int $c): bool
    {
        if ($this->cNsAliasNode() || $this->nsFlowContent($n, $c, null)) return true;
        return $this->withProps($n, $c, fn(array $pr) => $this->nsFlowContent($n, $c, $pr));
    }

    /** c-ns-properties(n,c) ( ( s-separate(n,c) content ) | e-scalar ) */
    private function withProps(int $n, int $c, \Closure $content): bool
    {
        $alts = $this->propsAlternatives($n, $c);
        if (!$alts) return false;
        $mark = count($this->ev);
        foreach ($alts as [$pr, $end]) {
            $this->p = $end;
            if ($this->sSeparate($n, $c) && $content($pr)) return true;
            $this->cut($mark);
        }
        [$pr, $end] = $alts[0];
        $this->p = $end;
        return $this->eScalar($pr);
    }

    // ------------------------------------------------------------------ chapter 8: block styles

    /** [162] c-b-block-header(m,t): returns [m, t] with m=0 for auto-detect, t in '-', '', '+' */
    private function cBBlockHeader(): ?array
    {
        $p = $this->p;
        $m = 0;
        $t = '';
        $c = $this->ch();
        if ($c >= '1' && $c <= '9' && strlen($c) === 1) {
            $m = (int) $c;
            $this->adv();
            if ($this->ch() === '-' || $this->ch() === '+') { $t = $this->ch(); $this->adv(); }
        } elseif ($c === '-' || $c === '+') {
            $t = $c;
            $this->adv();
            $d = $this->ch();
            if ($d >= '1' && $d <= '9' && strlen($d) === 1) { $m = (int) $d; $this->adv(); }
        }
        if (!$this->sBComment()) { $this->p = $p; return null; }
        return [$m, $t];
    }

    /** Auto-detect block scalar indentation (8.1.1.1). Returns null when invalid. */
    private function autoDetect(int $n): ?int
    {
        $i = $this->p;
        $maxBlank = 0;
        while ($i < $this->len && !isset($this->forbid[$i])) {
            $k = 0;
            while ($i + $k < $this->len && $this->s[$i + $k] === ' ') $k++;
            $c = $this->s[$i + $k] ?? '';
            if ($c === "\n" || $c === "\r") {
                $maxBlank = max($maxBlank, $k);
                $i += $k + (($c === "\r" && ($this->s[$i + $k + 1] ?? '') === "\n") ? 2 : 1);
                continue;
            }
            if ($c === '' || isset($this->forbid[$i])) break;
            if ($k > $n) {
                if ($maxBlank > $k) return null;
                return $k - $n;
            }
            break;
        }
        return max(1, $maxBlank - $n);
    }

    /** [170] c-l+literal(n) and [174] c-l+folded(n) */
    private function cLBlockScalar(int $n, ?array $props): bool
    {
        $style = $this->ch();
        if ($style !== '|' && $style !== '>') return false;
        $p = $this->p;
        $this->adv();
        $hdr = $this->cBBlockHeader();
        if ($hdr === null) { $this->p = $p; return false; }
        [$m, $t] = $hdr;
        if ($m === 0) {
            $m = $this->autoDetect($n);
            if ($m === null) $this->fail('Leading empty line of block scalar is more indented than its content');
        }
        $ind = $n + $m;
        $cs = $this->p;
        $hasText = false;
        $hadBreak = false;
        $q = $this->p;
        if ($style === '|' ? $this->lNbLiteralText($ind) : $this->lNbDiffLines($ind)) {
            if ($style === '|') while ($this->bNbLiteralNext($ind));
            $ce = $this->p;
            if ($this->bBreak()) { $hasText = true; $hadBreak = true; }
            elseif ($this->eof()) { $hasText = true; $hadBreak = true; } // EOF ends the last line (suite L24T)
            else { $this->p = $q; }
        }
        if (!$hasText) $ce = $cs;
        // [166] l-chomped-empty(n,t)
        $empty = 0;
        while (true) {
            $r = $this->p;
            if ($this->sIndentLe($ind) && $this->bBreak()) { $empty++; continue; }
            $this->p = $r;
            break;
        }
        $this->lTrailComments($ind);
        $body = substr($this->s, $cs, $ce - $cs);
        $value = $style === '|' ? Scalar::literal($body, $ind) : Scalar::folded($body, $ind);
        if ($hasText) {
            if ($t !== '-' && $hadBreak) $value .= "\n";
            if ($t === '+') $value .= str_repeat("\n", $empty);
        } else {
            $value = $t === '+' ? str_repeat("\n", $empty) : '';
        }
        $this->emit('=VAL', $props, [$style, $value]);
        return true;
    }

    /** [169] l-trail-comments(n) */
    private function lTrailComments(int $n): bool
    {
        $p = $this->p;
        if ($this->sIndentLt($n) && $this->cNbCommentText() && $this->bComment()) {
            while (true) {
                $q = $this->p;
                if (!$this->lComment() || $this->p === $q) break;
            }
            return true;
        }
        $this->p = $p;
        return false;
    }

    /** [171] l-nb-literal-text(n) */
    private function lNbLiteralText(int $n): bool
    {
        $p = $this->p;
        while ($this->lEmpty($n, self::BLOCK_IN));
        if ($this->sIndent($n) && self::isNbChar($this->ch())) {
            while (self::isNbChar($this->ch())) $this->adv();
            return true;
        }
        $this->p = $p;
        return false;
    }

    /** [172] b-nb-literal-next(n) */
    private function bNbLiteralNext(int $n): bool
    {
        $p = $this->p;
        if ($this->bBreak() && $this->lNbLiteralText($n)) return true;
        $this->p = $p;
        return false;
    }

    /** [175] s-nb-folded-text(n) */
    private function sNbFoldedText(int $n): bool
    {
        $p = $this->p;
        if ($this->sIndent($n) && self::isNsChar($this->ch())) {
            while (self::isNbChar($this->ch())) $this->adv();
            return true;
        }
        $this->p = $p;
        return false;
    }

    /** [176] l-nb-folded-lines(n) */
    private function lNbFoldedLines(int $n): bool
    {
        if (!$this->sNbFoldedText($n)) return false;
        while (true) {
            $p = $this->p;
            if ($this->bLFolded($n, self::BLOCK_IN) && $this->sNbFoldedText($n)) continue;
            $this->p = $p;
            return true;
        }
    }

    /** [177] s-nb-spaced-text(n) */
    private function sNbSpacedText(int $n): bool
    {
        $p = $this->p;
        if ($this->sIndent($n) && self::isWhite($this->ch())) {
            while (self::isNbChar($this->ch())) $this->adv();
            return true;
        }
        $this->p = $p;
        return false;
    }

    /** [179] l-nb-spaced-lines(n) */
    private function lNbSpacedLines(int $n): bool
    {
        if (!$this->sNbSpacedText($n)) return false;
        while (true) {
            $p = $this->p;
            if ($this->bBreak()) {
                while ($this->lEmpty($n, self::BLOCK_IN));
                if ($this->sNbSpacedText($n)) continue;
            }
            $this->p = $p;
            return true;
        }
    }

    /** [180] l-nb-same-lines(n) */
    private function lNbSameLines(int $n): bool
    {
        $p = $this->p;
        while ($this->lEmpty($n, self::BLOCK_IN));
        if ($this->lNbFoldedLines($n) || $this->lNbSpacedLines($n)) return true;
        $this->p = $p;
        return false;
    }

    /** [181] l-nb-diff-lines(n) */
    private function lNbDiffLines(int $n): bool
    {
        if (!$this->lNbSameLines($n)) return false;
        while (true) {
            $p = $this->p;
            if ($this->bBreak() && $this->lNbSameLines($n)) continue;
            $this->p = $p;
            return true;
        }
    }

    /** [183] l+block-sequence(n) */
    private function lBlockSequence(int $n, ?array $props): bool
    {
        $k = $this->countSpaces();
        if ($k <= $n || !$this->startOfLine()) return false;
        $p = $this->p;
        $mark = count($this->ev);
        $this->emit('+SEQ', $props, false);
        $count = 0;
        while (true) {
            $q = $this->p;
            if ($this->sIndent($k) && $this->cLBlockSeqEntry($k)) { $count++; continue; }
            $this->p = $q;
            break;
        }
        if (!$count) { $this->p = $p; $this->cut($mark); return false; }
        $this->emit('-SEQ');
        return true;
    }

    /** [184] c-l-block-seq-entry(n) */
    private function cLBlockSeqEntry(int $n): bool
    {
        if ($this->ch() !== '-' || self::isNsChar($this->ch(1))) return false;
        $p = $this->p;
        $this->adv();
        if ($this->sLBlockIndented($n, self::BLOCK_IN)) return true;
        $this->p = $p;
        return false;
    }

    /** [185] s-l+block-indented(n,c) */
    private function sLBlockIndented(int $n, int $c): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        $m = $this->countSpaces();
        if ($m) $this->adv($m);
        if ($this->nsLCompactSequence($n + 1 + $m) || $this->nsLCompactMapping($n + 1 + $m)) return true;
        $this->p = $p;
        $this->cut($mark);
        if ($this->sLBlockNode($n, $c)) return true;
        $this->p = $p;
        $this->cut($mark);
        $this->eScalar();
        if ($this->sLComments()) return true;
        $this->p = $p;
        $this->cut($mark);
        return false;
    }

    /** [186] ns-l-compact-sequence(n) */
    private function nsLCompactSequence(int $n): bool
    {
        if ($this->ch() !== '-') return false;
        $mark = count($this->ev);
        $this->emit('+SEQ', null, false);
        if (!$this->cLBlockSeqEntry($n)) { $this->cut($mark); return false; }
        while (true) {
            $q = $this->p;
            if ($this->sIndent($n) && $this->cLBlockSeqEntry($n)) continue;
            $this->p = $q;
            break;
        }
        $this->emit('-SEQ');
        return true;
    }

    /** [187] l+block-mapping(n) */
    private function lBlockMapping(int $n, ?array $props): bool
    {
        $k = $this->countSpaces();
        if ($k <= $n || !$this->startOfLine()) return false;
        $p = $this->p;
        $mark = count($this->ev);
        $this->emit('+MAP', $props, false);
        $count = 0;
        while (true) {
            $q = $this->p;
            $qm = count($this->ev);
            if ($this->sIndent($k) && $this->nsLBlockMapEntry($k)) { $count++; continue; }
            $this->p = $q;
            $this->cut($qm);
            break;
        }
        if (!$count) { $this->p = $p; $this->cut($mark); return false; }
        $this->emit('-MAP');
        return true;
    }

    /** [188] ns-l-block-map-entry(n) */
    private function nsLBlockMapEntry(int $n): bool
    {
        return $this->cLBlockMapExplicitEntry($n) || $this->nsLBlockMapImplicitEntry($n);
    }

    /** [189] c-l-block-map-explicit-entry(n) */
    private function cLBlockMapExplicitEntry(int $n): bool
    {
        if ($this->ch() !== '?' || self::isNsChar($this->ch(1))) return false;
        $p = $this->p;
        $mark = count($this->ev);
        $this->adv();
        if (!$this->sLBlockIndented($n, self::BLOCK_OUT)) { $this->p = $p; return false; }
        // [191] l-block-map-explicit-value(n)
        $q = $this->p;
        $qm = count($this->ev);
        if ($this->sIndent($n) && $this->ch() === ':' && !self::isNsChar($this->ch(1))) {
            $this->adv();
            if ($this->sLBlockIndented($n, self::BLOCK_OUT)) return true;
        }
        $this->p = $q;
        $this->cut($qm);
        return $this->eScalar();
    }

    /** [192] ns-l-block-map-implicit-entry(n) */
    private function nsLBlockMapImplicitEntry(int $n): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        if (($this->cSImplicitJsonKey(self::BLOCK_KEY) || $this->nsSImplicitYamlKey(self::BLOCK_KEY))
            && $this->cLBlockMapImplicitValue($n)) return true;
        $this->p = $p;
        $this->cut($mark);
        $this->eScalar();
        if ($this->cLBlockMapImplicitValue($n)) return true;
        $this->p = $p;
        $this->cut($mark);
        return false;
    }

    /** [194] c-l-block-map-implicit-value(n) */
    private function cLBlockMapImplicitValue(int $n): bool
    {
        if ($this->ch() !== ':') return false;
        $p = $this->p;
        $this->adv();
        $q = $this->p;
        $mark = count($this->ev);
        if ($this->sLBlockNode($n, self::BLOCK_OUT)) return true;
        $this->p = $q;
        $this->cut($mark);
        $this->eScalar();
        if ($this->sLComments()) return true;
        $this->p = $p;
        $this->cut($mark);
        return false;
    }

    /** [195] ns-l-compact-mapping(n) */
    private function nsLCompactMapping(int $n): bool
    {
        $mark = count($this->ev);
        $this->emit('+MAP', null, false);
        if (!$this->nsLBlockMapEntry($n)) { $this->cut($mark); return false; }
        while (true) {
            $q = $this->p;
            $qm = count($this->ev);
            if ($this->sIndent($n) && $this->nsLBlockMapEntry($n)) continue;
            $this->p = $q;
            $this->cut($qm);
            break;
        }
        $this->emit('-MAP');
        return true;
    }

    /** [196] s-l+block-node(n,c) */
    private function sLBlockNode(int $n, int $c): bool
    {
        return $this->sLBlockInBlock($n, $c) || $this->sLFlowInBlock($n);
    }

    /** [197] s-l+flow-in-block(n) */
    private function sLFlowInBlock(int $n): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        if ($this->sSeparate($n + 1, self::FLOW_OUT) && $this->nsFlowNode($n + 1, self::FLOW_OUT) && $this->sLComments()) return true;
        $this->p = $p;
        $this->cut($mark);
        return false;
    }

    /** [198] s-l+block-in-block(n,c) */
    private function sLBlockInBlock(int $n, int $c): bool
    {
        return $this->sLBlockScalar($n, $c) || $this->sLBlockCollection($n, $c);
    }

    /** [199] s-l+block-scalar(n,c) */
    private function sLBlockScalar(int $n, int $c): bool
    {
        $p = $this->p;
        if (!$this->sSeparate($n + 1, $c)) return false;
        $q = $this->p;
        foreach ($this->propsAlternatives($n + 1, $c) as [$pr, $end]) {
            $this->p = $end;
            if ($this->sSeparate($n + 1, $c) && $this->cLBlockScalar($n, $pr)) return true;
        }
        $this->p = $q;
        if ($this->cLBlockScalar($n, null)) return true;
        $this->p = $p;
        return false;
    }

    /** [200] s-l+block-collection(n,c) */
    private function sLBlockCollection(int $n, int $c): bool
    {
        $p = $this->p;
        $mark = count($this->ev);
        if ($this->sSeparate($n + 1, $c)) {
            foreach ($this->propsAlternatives($n + 1, $c) as [$pr, $end]) {
                $this->p = $end;
                if ($this->sLComments() && $this->blockCollectionBody($n, $c, $pr)) return true;
                $this->cut($mark);
            }
        }
        $this->p = $p;
        if ($this->sLComments() && $this->blockCollectionBody($n, $c, null)) return true;
        $this->p = $p;
        $this->cut($mark);
        return false;
    }

    private function blockCollectionBody(int $n, int $c, ?array $pr): bool
    {
        // [201] seq-spaces(n,c)
        $sn = $c === self::BLOCK_OUT ? $n - 1 : $n;
        return $this->lBlockSequence($sn, $pr) || $this->lBlockMapping($n, $pr);
    }

    // ------------------------------------------------------------------ chapter 9: documents and streams

    /** [202] l-document-prefix */
    private function lDocumentPrefix(): void
    {
        if (substr($this->s, $this->p, 3) === "\xEF\xBB\xBF") $this->adv(3);
        while (true) {
            $p = $this->p;
            if (!$this->lComment() || $this->p === $p) { $this->p = $p; break; }
        }
    }

    private function atMarker(string $m): bool
    {
        return isset($this->forbid[$this->p]) && substr($this->s, $this->p, 3) === $m;
    }

    /** [207] l-bare-document */
    private function lBareDocument(): bool
    {
        return $this->sLBlockNode(-1, self::BLOCK_IN);
    }

    /** [208] l-explicit-document */
    private function lExplicitDocument(): bool
    {
        if (!$this->atMarker('---')) return false;
        $this->adv(3);
        if ($this->lBareDocument()) return true;
        $this->eScalar();
        if ($this->sLComments()) return true;
        $this->fail('Invalid content after document start marker');
    }

    /** [211] l-yaml-stream */
    private function lYamlStream(): void
    {
        $this->emit('+STR');
        $this->lDocumentPrefix();
        $anyAllowed = true;
        while ($this->p < $this->len) {
            $this->handles = [];
            $this->yamlDirective = false;
            $start = $this->p;
            $mark = count($this->ev);
            $this->ev[] = ['+DOC', null, null, false];
            $ok = false;
            if ($this->ch() === '%') {
                if (!$anyAllowed) $this->fail('Directive without preceding document end marker "..."');
                $dirs = 0;
                while ($this->lDirective()) $dirs++;
                if (!$dirs) $this->fail('Invalid directive');
                if (!$this->atMarker('---')) $this->fail('Directives must be followed by "---"');
            }
            if ($this->atMarker('---')) {
                $this->ev[$mark][3] = true;
                $ok = $this->lExplicitDocument();
            } elseif ($anyAllowed && !$this->atMarker('...')) {
                $ok = $this->lBareDocument();
                if (!$ok) $this->fail('Syntax error');
            }
            if (!$ok) {
                $this->cut($mark);
                if (!$this->atMarker('...')) $this->fail('Syntax error');
            }
            // l-document-suffix+
            $suffix = false;
            while ($this->atMarker('...')) {
                $this->adv(3);
                if (!$this->sLComments()) $this->fail('Invalid content after document end marker');
                $suffix = true;
            }
            if ($ok) $this->ev[] = ['-DOC', null, null, $suffix];
            $anyAllowed = $suffix;
            $this->lDocumentPrefix();
            if ($this->p === $start) $this->fail('Syntax error');
        }
        $this->emit('-STR');
    }
}
