<?php
declare(strict_types=1);

namespace Yarrow;

/**
 * Composes the event stream into PHP values using the YAML 1.2 core schema.
 *
 * Mappings become PHP arrays by default, or stdClass objects with $mapsAsObjects (so an
 * empty mapping and an empty sequence stay distinct, and json_encode is faithful).
 * Aliases share the anchored value; recursive aliases are rejected.
 */
final class Loader
{
    private const T = 'tag:yaml.org,2002:';

    private array $ev = [];
    private int $i = 0;
    private array $anchors = [];
    private array $open = [];

    /**
     * @param bool $mapsAsObjects mappings become stdClass instead of arrays
     * @param bool $strictKeys    reject duplicate keys (the spec requires unique keys)
     * @param bool $binary        decode !!binary to bytes (off: keep the base64 text)
     */
    public function __construct(private bool $mapsAsObjects = false, private bool $strictKeys = true, private bool $binary = true) {}

    /** @return list<mixed> one value per document */
    public function loadAll(string $yaml): array
    {
        $this->ev = (new Parser())->parse($yaml);
        $this->i = 1; // +STR
        $docs = [];
        while ($this->ev[$this->i][0] === '+DOC') {
            $this->i++;
            $this->anchors = [];
            $docs[] = $this->node();
            $this->i++; // -DOC
        }
        return $docs;
    }

    public function load(string $yaml): mixed
    {
        $docs = $this->loadAll($yaml);
        if (count($docs) > 1) throw new LoadError('Expected a single document, found ' . count($docs));
        return $docs[0] ?? null;
    }

    private function node(): mixed
    {
        [$t, $anchor, $tag, $x] = $this->ev[$this->i++];
        if ($t === '=ALI') {
            if (isset($this->open[$anchor])) throw new LoadError("Recursive alias *$anchor cannot be represented");
            if (!array_key_exists($anchor, $this->anchors)) throw new LoadError("Undefined alias *$anchor");
            return $this->anchors[$anchor];
        }
        if ($anchor !== null) $this->open[$anchor] = true;
        if ($t === '=VAL') {
            $v = ($tag === self::T . 'binary' && !$this->binary) ? $x[1] : self::resolveScalar($x[0], $x[1], $tag);
        } elseif ($t === '+SEQ') {
            if ($tag !== null && $tag !== '!' && !in_array($tag, [self::T . 'seq', self::T . 'omap', self::T . 'pairs'], true) && str_starts_with($tag, self::T)) {
                throw new LoadError("Tag <$tag> cannot apply to a sequence");
            }
            $v = [];
            while ($this->ev[$this->i][0] !== '-SEQ') $v[] = $this->node();
            $this->i++;
        } else {
            if ($tag !== null && $tag !== '!' && str_starts_with($tag, self::T) && !in_array($tag, [self::T . 'map', self::T . 'set'], true)) {
                throw new LoadError("Tag <$tag> cannot apply to a mapping");
            }
            $v = $this->mapsAsObjects ? new \stdClass() : [];
            while ($this->ev[$this->i][0] !== '-MAP') {
                $k = $this->node();
                $val = $this->node();
                $key = self::keyString($k);
                if ($this->strictKeys && ($this->mapsAsObjects ? property_exists($v, $key) : array_key_exists($key, $v))) {
                    throw new LoadError("Duplicate mapping key \"$key\"");
                }
                if ($this->mapsAsObjects) $v->{$key} = $val; else $v[$key] = $val;
            }
            $this->i++;
        }
        if ($anchor !== null) {
            unset($this->open[$anchor]);
            $this->anchors[$anchor] = $v;
        }
        return $v;
    }

    /** How a key becomes a PHP array key / object property name. */
    public static function keyString(mixed $k): string
    {
        return match (true) {
            is_string($k) => $k,
            $k === null => '',
            is_bool($k) => $k ? 'true' : 'false',
            is_int($k) => (string) $k,
            is_float($k) => Dumper::formatFloat($k),
            default => json_encode($k, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_PRESERVE_ZERO_FRACTION),
        };
    }

    /** Core schema tag resolution (YAML 1.2.2, 10.3.2) plus the explicit standard tags. */
    public static function resolveScalar(string $style, string $v, ?string $tag): mixed
    {
        if ($tag === null) {
            return $style === ':' ? self::implicit($v) : $v;
        }
        switch ($tag) {
            case '!':
            case self::T . 'str':
                return $v;
            case self::T . 'null':
                if (in_array($v, ['', '~', 'null', 'Null', 'NULL'], true)) return null;
                break;
            case self::T . 'bool':
                if (in_array($v, ['true', 'True', 'TRUE'], true)) return true;
                if (in_array($v, ['false', 'False', 'FALSE'], true)) return false;
                break;
            case self::T . 'int':
                $r = self::implicit($v);
                if (is_int($r) || (is_float($r) && preg_match('/^[-+]?[0-9]+$/', $v))) return $r;
                break;
            case self::T . 'float':
                $r = self::implicit($v);
                if (is_int($r) || is_float($r)) return (float) $r;
                break;
            case self::T . 'binary':
                $b = base64_decode(preg_replace('/\s+/', '', $v), true);
                if ($b !== false) return $b;
                break;
            default:
                return $v; // application-specific tag: keep the content
        }
        throw new LoadError("Value \"$v\" is not a valid <$tag>");
    }

    private static function implicit(string $v): mixed
    {
        if ($v === '' || $v === '~' || $v === 'null' || $v === 'Null' || $v === 'NULL') return null;
        if ($v === 'true' || $v === 'True' || $v === 'TRUE') return true;
        if ($v === 'false' || $v === 'False' || $v === 'FALSE') return false;
        if (preg_match('/^[-+]?[0-9]+$/', $v)) {
            $i = filter_var($v, FILTER_VALIDATE_INT);
            return $i === false ? (float) $v : $i;
        }
        if (preg_match('/^0o([0-7]+)$/', $v, $m)) return self::bigBase($m[1], 8);
        if (preg_match('/^0x([0-9a-fA-F]+)$/', $v, $m)) return self::bigBase($m[1], 16);
        if (preg_match('/^[-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][-+]?[0-9]+)?$/', $v)) return (float) $v;
        if (preg_match('/^([-+]?)\.(inf|Inf|INF)$/', $v, $m)) return $m[1] === '-' ? -INF : INF;
        if ($v === '.nan' || $v === '.NaN' || $v === '.NAN') return NAN;
        return $v;
    }

    private static function bigBase(string $digits, int $base): int|float
    {
        $r = 0;
        foreach (str_split(strtolower($digits)) as $d) {
            $r = $r * $base + hexdec($d);
        }
        return is_float($r) || $r > PHP_INT_MAX ? (float) $r : $r;
    }
}
