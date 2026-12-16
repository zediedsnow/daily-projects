<?php
declare(strict_types=1);

namespace Yarrow;

/** Scalar content rules: line folding (6.5), escapes (5.7) and block scalar chomping (8.1). */
final class Scalar
{
    /** @return list<string> */
    private static function lines(string $s): array
    {
        return preg_split('/\r\n|\r|\n/', $s);
    }

    /** Flow line folding for plain and single-quoted scalars. */
    public static function fold(string $raw): string
    {
        if (strpbrk($raw, "\r\n") === false) return $raw;
        $lines = self::lines($raw);
        $last = count($lines) - 1;
        foreach ($lines as $i => &$l) {
            if ($i > 0) $l = ltrim($l, " \t");
            if ($i < $last) $l = rtrim($l, " \t");
        }
        unset($l);
        $out = $lines[0];
        for ($i = 1; $i <= $last; $i++) {
            $k = 0;
            while ($i < $last && $lines[$i] === '') { $k++; $i++; }
            $out .= $k ? str_repeat("\n", $k) : ' ';
            $out .= $lines[$i];
        }
        return $out;
    }

    private const ESC = [
        '0' => "\0", 'a' => "\x07", 'b' => "\x08", 't' => "\t", "\t" => "\t", 'n' => "\n", 'v' => "\x0B",
        'f' => "\x0C", 'r' => "\r", 'e' => "\x1B", ' ' => ' ', '"' => '"', '/' => '/', '\\' => '\\',
        'N' => "\u{85}", '_' => "\u{A0}", 'L' => "\u{2028}", 'P' => "\u{2029}",
    ];

    /** Double-quoted content: escapes, escaped line breaks, folding. */
    public static function doubleQuoted(string $raw): string
    {
        $out = '';
        $i = 0;
        $n = strlen($raw);
        while ($i < $n) {
            $c = $raw[$i];
            if ($c === ' ' || $c === "\t") {
                $j = $i;
                while ($j < $n && ($raw[$j] === ' ' || $raw[$j] === "\t")) $j++;
                if ($j < $n && ($raw[$j] === "\n" || $raw[$j] === "\r")) { $i = $j; continue; }
                $out .= substr($raw, $i, $j - $i);
                $i = $j;
                continue;
            }
            if ($c === "\n" || $c === "\r") {
                $i = self::skipBreak($raw, $i);
                $k = self::emptyLines($raw, $i);
                $out .= $k ? str_repeat("\n", $k) : ' ';
                continue;
            }
            if ($c === '\\') {
                $e = $raw[$i + 1];
                if ($e === "\n" || $e === "\r") {
                    $i = self::skipBreak($raw, $i + 1);
                    $out .= str_repeat("\n", self::emptyLines($raw, $i));
                    continue;
                }
                if (isset(self::ESC[$e])) { $out .= self::ESC[$e]; $i += 2; continue; }
                $len = ['x' => 2, 'u' => 4, 'U' => 8][$e];
                $cp = hexdec(substr($raw, $i + 2, $len));
                $out .= ($cp >= 0xD800 && $cp <= 0xDFFF) || $cp > 0x10FFFF ? "\u{FFFD}" : mb_chr((int) $cp, 'UTF-8');
                $i += 2 + $len;
                continue;
            }
            $out .= $c;
            $i++;
        }
        return $out;
    }

    private static function skipBreak(string $s, int $i): int
    {
        if ($s[$i] === "\r" && ($s[$i + 1] ?? '') === "\n") return $i + 2;
        return $i + 1;
    }

    /** Skips leading white space and following empty lines; returns how many empty lines. */
    private static function emptyLines(string $s, int &$i): int
    {
        $n = strlen($s);
        $k = 0;
        while (true) {
            $j = $i;
            while ($j < $n && ($s[$j] === ' ' || $s[$j] === "\t")) $j++;
            if ($j < $n && ($s[$j] === "\n" || $s[$j] === "\r")) { $k++; $i = self::skipBreak($s, $j); continue; }
            $i = $j;
            return $k;
        }
    }

    /** Literal block content without its final line break. */
    public static function literal(string $body, int $ind): string
    {
        if ($body === '') return '';
        $out = [];
        foreach (self::lines($body) as $l) $out[] = self::dedent($l, $ind);
        return implode("\n", $out);
    }

    private static function dedent(string $l, int $ind): string
    {
        $k = 0;
        while ($k < $ind && ($l[$k] ?? '') === ' ') $k++;
        return (string) substr($l, $k);
    }

    /** Folded block content without its final line break. */
    public static function folded(string $body, int $ind): string
    {
        if ($body === '') return '';
        $out = '';
        $prev = null;
        $empty = 0;
        foreach (self::lines($body) as $l) {
            $t = self::dedent($l, $ind);
            if (strlen($l) <= $ind && trim($l, ' ') === '' || $t === '' ) { $empty++; continue; }
            $type = ($t[0] === ' ' || $t[0] === "\t") ? 'spaced' : 'normal';
            if ($prev === null) $out .= str_repeat("\n", $empty);
            elseif ($prev === 'normal' && $type === 'normal') $out .= $empty ? str_repeat("\n", $empty) : ' ';
            else $out .= str_repeat("\n", $empty + 1);
            $out .= $t;
            $prev = $type;
            $empty = 0;
        }
        return $out;
    }
}
