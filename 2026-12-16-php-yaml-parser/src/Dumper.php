<?php
declare(strict_types=1);

namespace Yarrow;

/**
 * Serialises PHP values as YAML 1.2 block style that Loader reads back to equal values.
 *
 * Strings stay plain when the core schema would read them back as the same string, use
 * literal block scalars when they span lines, and fall back to double quotes otherwise.
 * Byte strings that are not valid UTF-8 are written as !!binary.
 */
final class Dumper
{
    public function __construct(private int $indent = 2) {}

    /** @param list<mixed> $docs */
    public function dumpAll(array $docs): string
    {
        $out = '';
        foreach ($docs as $d) $out .= $this->dumpDocument($d, true);
        return $out;
    }

    public function dump(mixed $value): string
    {
        return $this->dumpDocument($value, false);
    }

    private function dumpDocument(mixed $v, bool $marker): string
    {
        if (self::isCollection($v) && !self::isEmpty($v)) {
            return ($marker ? "---\n" : '') . $this->block($v, 0);
        }
        return '--- ' . ltrim($this->inline($v, $this->indent, false, true), ' ') . "\n";
    }

    private static function isCollection(mixed $v): bool
    {
        return is_array($v) || $v instanceof \stdClass;
    }

    private static function isEmpty(mixed $v): bool
    {
        return is_array($v) ? $v === [] : get_object_vars($v) === [];
    }

    private static function isSeq(mixed $v): bool
    {
        return is_array($v) && array_is_list($v);
    }

    /** A non-empty collection at indentation $n, each entry starting at column $n. */
    private function block(mixed $v, int $n): string
    {
        $pad = str_repeat(' ', $n);
        $out = '';
        if (self::isSeq($v)) {
            foreach ($v as $item) {
                if (self::isCollection($item) && !self::isEmpty($item)) {
                    // compact form: "- " followed by the nested collection's first entry
                    $out .= $pad . '-' . substr($this->block($item, $n + $this->indent), $n + 1);
                } else {
                    $out .= $pad . '-' . $this->inline($item, $n + $this->indent, true) . "\n";
                }
            }
            return $out;
        }
        foreach ((is_array($v) ? $v : get_object_vars($v)) as $k => $item) {
            $out .= $pad . $this->key((string) $k, $n);
            if (self::isCollection($item) && !self::isEmpty($item)) {
                $out .= ":\n" . $this->block($item, self::isSeq($item) ? $n : $n + $this->indent);
            } else {
                $out .= ':' . $this->inline($item, $n + $this->indent, true) . "\n";
            }
        }
        return $out;
    }

    private function key(string $k, int $n): string
    {
        if ($k !== '' && strlen($k) <= 1000 && self::plainOk($k, false)) {
            // plain only if the key reads back as the same key ("12" -> 12 -> "12" is fine, "NULL" is not)
            $r = Loader::resolveScalar(':', $k, null);
            return Loader::keyString($r) === $k && !is_float($r) ? $k : self::doubleQuote($k);
        }
        if (strlen($k) <= 1000 && mb_check_encoding($k, 'UTF-8')) return self::doubleQuote($k);
        // too long (or binary) for an implicit key: explicit "? key" entry
        return "?" . $this->inline($k, $n + $this->indent, true) . "\n" . str_repeat(' ', $n);
    }

    /** A scalar or empty collection, preceded by a space when $space is set. */
    private function inline(mixed $v, int $n, bool $space, bool $top = false): string
    {
        $s = $space ? ' ' : '';
        if ($v === null) return $s . 'null';
        if ($v === true) return $s . 'true';
        if ($v === false) return $s . 'false';
        if (is_int($v)) return $s . $v;
        if (is_float($v)) return $s . self::formatFloat($v);
        if (is_array($v)) return $s . ($v === [] ? '[]' : '{}');
        if ($v instanceof \stdClass) return $s . '{}';
        if (!is_string($v)) throw new \InvalidArgumentException('Cannot dump ' . get_debug_type($v));
        if (!mb_check_encoding($v, 'UTF-8')) {
            $pad = str_repeat(' ', $n);
            return $s . "!!binary |\n" . $pad . implode("\n" . $pad, str_split(base64_encode($v), 76));
        }
        if ($v !== '' && self::plainOk($v, false) && Loader::resolveScalar(':', $v, null) === $v) return $s . $v;
        // a top-level "|2" is ambiguous between parsers (the spec puts the root at indentation -1)
        if (str_contains($v, "\n") && self::literalOk($v) && !($top && self::needsIndicator($v))) return $s . $this->literal($v, $n);
        return $s . self::doubleQuote($v);
    }

    public static function formatFloat(float $f): string
    {
        if (is_nan($f)) return '.nan';
        if (is_infinite($f)) return $f > 0 ? '.inf' : '-.inf';
        return json_encode($f, JSON_PRESERVE_ZERO_FRACTION);
    }

    /** Can $v be written as a single-line plain scalar (block or flow context)? */
    public static function plainOk(string $v, bool $flow): bool
    {
        if ($v === '' || preg_match('/[\x00-\x1F\x7F]|\xC2[\x80-\x9F]|\xEF\xBB\xBF|\xE2\x80[\xA8\xA9]/', $v)) return false;
        $first = $v[0];
        $second = $v[1] ?? '';
        if ($first === ' ' || $first === "\t" || str_ends_with($v, ' ')) return false;
        if (strpbrk($first, "-?:,[]{}#&*!|>'\"%@`") !== false) {
            if (!(strpbrk($first, '?:-') !== false && $second !== '' && $second !== ' '
                && !($flow && strpbrk($second, ',[]{}') !== false))) return false;
        }
        if (str_contains($v, ': ') || str_contains($v, ' #') || str_ends_with($v, ':')) return false;
        if ($flow && strpbrk($v, ',[]{}') !== false) return false;
        if ($flow && preg_match('/:[,\[\]{}]/', $v)) return false;
        if (str_starts_with($v, '---') || str_starts_with($v, '...')) return false;
        return true;
    }

    private static function literalOk(string $v): bool
    {
        if (trim($v, "\n") === '') return false;
        return !preg_match('/[\x00-\x08\x0B-\x1F\x7F]|\xC2[\x80-\x9F]|\xEF\xBB\xBF|\xE2\x80[\xA8\xA9]/', $v);
    }

    private static function needsIndicator(string $v): bool
    {
        foreach (explode("\n", $v) as $l) if ($l !== '') return $l[0] === ' ';
        return false;
    }

    private function literal(string $v, int $n): string
    {
        $body = rtrim($v, "\n");
        $trail = strlen($v) - strlen($body);
        $chomp = $trail === 0 ? '-' : ($trail === 1 ? '' : '+');
        $lines = explode("\n", $body);
        $firstText = '';
        foreach ($lines as $l) if ($l !== '') { $firstText = $l; break; }
        $hdr = '|' . (($firstText[0] ?? '') === ' ' ? (string) $this->indent : '') . $chomp;
        $pad = str_repeat(' ', $n);
        $out = $hdr;
        foreach ($lines as $l) $out .= "\n" . ($l === '' ? '' : $pad . $l);
        $out .= str_repeat("\n", max(0, $trail - 1));
        return $out;
    }

    public static function doubleQuote(string $v): string
    {
        static $map = [
            "\\" => '\\\\', '"' => '\\"', "\0" => '\\0', "\x07" => '\\a', "\x08" => '\\b', "\t" => '\\t',
            "\n" => '\\n', "\x0B" => '\\v', "\x0C" => '\\f', "\r" => '\\r', "\x1B" => '\\e',
            "\u{85}" => '\\N', "\u{2028}" => '\\L', "\u{2029}" => '\\P', "\u{FEFF}" => '\\uFEFF',
        ];
        $out = strtr($v, $map);
        $out = preg_replace_callback('/[\x00-\x1F\x7F]|\xC2[\x80-\x9F]/', static function (array $m): string {
            $cp = mb_ord($m[0], 'UTF-8');
            return $cp < 0x100 ? sprintf('\\x%02X', $cp) : sprintf('\\u%04X', $cp);
        }, $out);
        return '"' . $out . '"';
    }
}
