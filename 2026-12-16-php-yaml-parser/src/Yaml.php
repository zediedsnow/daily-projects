<?php
declare(strict_types=1);

namespace Yarrow;

/** Convenience entry points. */
final class Yaml
{
    /** Parses a single-document stream into PHP values (mappings become arrays). */
    public static function parse(string $yaml, bool $mapsAsObjects = false): mixed
    {
        return (new Loader($mapsAsObjects))->load($yaml);
    }

    /** @return list<mixed> one value per document */
    public static function parseAll(string $yaml, bool $mapsAsObjects = false): array
    {
        return (new Loader($mapsAsObjects))->loadAll($yaml);
    }

    public static function dump(mixed $value): string
    {
        return (new Dumper())->dump($value);
    }

    /** @return list<array> the event stream */
    public static function events(string $yaml): array
    {
        return (new Parser())->parse($yaml);
    }
}
