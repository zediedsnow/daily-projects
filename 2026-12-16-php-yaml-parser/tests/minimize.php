<?php
// Shrinks inputs on which Yarrow and the oracle disagree (Yarrow accepts, oracle differs),
// removing lines, then single characters, as long as the disagreement remains.
// Usage: php tests/minimize.php oracle.js file.yaml...   (prints each minimal input)
declare(strict_types=1);
require __DIR__ . '/../src/autoload.php';

use Yarrow\Parser;

$oracle = $argv[1];
$files = array_slice($argv, 2);

function yarrow(string $y): ?string
{
    try { return Parser::formatEvents((new Parser())->parse($y)); } catch (Yarrow\ParseError) { return null; }
}

function oracle(string $js, array $inputs): array
{
    static $proc = null, $pipes = [];
    if ($proc === null) $proc = proc_open(['node', dirname($js) . '/server.js'], [0 => ['pipe', 'r'], 1 => ['pipe', 'w']], $pipes);
    fwrite($pipes[0], json_encode(array_values($inputs), JSON_INVALID_UTF8_SUBSTITUTE) . "\n");
    return json_decode(fgets($pipes[1]), true);
}

/** @param list<string> $cands */
function firstInteresting(string $js, array $cands): ?string
{
    $mine = [];
    foreach ($cands as $i => $c) {
        if (!mb_check_encoding($c, 'UTF-8')) continue;
        $m = yarrow($c);
        if ($m !== null) $mine[$i] = $m;
    }
    if (!$mine) return null;
    $res = oracle($js, array_intersect_key($cands, $mine));
    $k = 0;
    foreach ($mine as $i => $m) if (($res[$k++] ?? null) !== $m) return $cands[$i];
    return null;
}

foreach ($files as $f) {
    $cur = file_get_contents($f);
    for ($changed = true; $changed;) {
        $changed = false;
        foreach (['line', 'char'] as $unit) {
            $parts = $unit === 'line' ? preg_split('/(?<=\n)/', $cur, -1, PREG_SPLIT_NO_EMPTY) : mb_str_split($cur);
            for ($chunk = max(1, intdiv(count($parts), 2)); $chunk >= 1; $chunk = intdiv($chunk, 2)) {
                for ($i = 0; $i < count($parts);) {
                    $cands = [];
                    for ($j = $i; $j < min(count($parts), $i + 40 * $chunk); $j += $chunk) {
                        $cands[] = implode('', array_merge(array_slice($parts, 0, $j), array_slice($parts, $j + $chunk)));
                    }
                    $hit = firstInteresting($oracle, $cands);
                    if ($hit !== null) {
                        $cur = $hit;
                        $parts = $unit === 'line' ? preg_split('/(?<=\n)/', $cur, -1, PREG_SPLIT_NO_EMPTY) : mb_str_split($cur);
                        $changed = true;
                    } else {
                        $i += 40 * $chunk;
                    }
                }
                if ($chunk === 1) break;
            }
        }
    }
    $o = oracle($oracle, [$cur])[0];
    echo "=== $f\n" . json_encode($cur, JSON_UNESCAPED_UNICODE) . "\n--- yarrow\n" . yarrow($cur) . "--- oracle\n" . ($o ?? "ERROR\n");
}
