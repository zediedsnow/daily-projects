<?php
// Value round trip: random PHP values -> Dumper -> Loader must give identical values
// (strict types: "12" stays a string, 1.0 stays a float, NaN/INF/-0.0 survive, invalid
// UTF-8 survives via !!binary). Also re-dumps every suite case that has in.json.
// Usage: php tests/roundtrip.php [count] [SUITE_DIR]
declare(strict_types=1);
require __DIR__ . '/../src/autoload.php';

use Yarrow\{Dumper, Loader};

$count = (int) ($argv[1] ?? 10000);
mt_srand(99);

function same(mixed $a, mixed $b): bool
{
    if (is_float($a) && is_float($b)) {
        if (is_nan($a)) return is_nan($b);
        return $a === $b && (1 / ($a ?: INF) === 1 / ($b ?: INF) || $a != 0.0 || (fdiv(1, $a) === fdiv(1, $b)));
    }
    if (is_array($a) && is_array($b)) {
        if (count($a) !== count($b) || array_keys($a) !== array_keys($b)) return false;
        foreach ($a as $k => $v) if (!same($v, $b[$k])) return false;
        return true;
    }
    if ($a instanceof stdClass && $b instanceof stdClass) return same(get_object_vars($a), get_object_vars($b));
    return $a === $b;
}

function rstr(): string
{
    $alpha = ['a', 'Z', '0', '7', ' ', ' ', '-', '?', ':', ',', '[', ']', '{', '}', '#', '&', '*', '!', '|', '>', "'", '"',
        '%', '@', '`', '\\', "\t", "\n", "\r", "\0", "\x1B", "\x7F", 'é', '日本', '😀', "\u{85}", "\u{2028}", "\u{FEFF}", '.', '~'];
    $whole = ['', 'true', 'False', 'null', '~', 'NULL', '12', '-0', '0o17', '0x1f', '1e3', '.5', '-.inf', '.NaN', 'yes', 'on',
        '---', '...', '- x', '? x', ': x', 'a: b', 'a #b', '#x', '&a', '*a', '!t', '%YAML', "line\n", "\n\n", " lead", "trail ",
        "a\n  b\n", "\x80\xFF binary", str_repeat('k', 1100)];
    if (mt_rand(0, 3) === 0) return $whole[mt_rand(0, count($whole) - 1)];
    $s = '';
    for ($i = mt_rand(0, 14); $i > 0; $i--) $s .= $alpha[mt_rand(0, count($alpha) - 1)];
    return $s;
}

function rval(int $d): mixed
{
    $r = mt_rand(0, 99);
    if ($d > 3 || $r < 55) {
        return match (mt_rand(0, 9)) {
            0 => null, 1 => (bool) mt_rand(0, 1),
            2 => [0, 1, -1, PHP_INT_MAX, PHP_INT_MIN, mt_rand()][mt_rand(0, 5)],
            3 => [0.0, -0.0, 1.0, 0.1, -2.5e-300, 1e300, INF, -INF, NAN, mt_rand() / 7][mt_rand(0, 9)],
            default => rstr(),
        };
    }
    $n = mt_rand(0, 4);
    if ($r < 75) {
        $a = [];
        for ($i = 0; $i < $n; $i++) $a[] = rval($d + 1);
        return $a;
    }
    $a = [];
    for ($i = 0; $i < $n; $i++) $a[mt_rand(0, 3) ? rstr() : mt_rand(-5, 99)] = rval($d + 1);
    return $a;
}

$dumper = new Dumper();
$loader = new Loader();
$bad = 0;
$bytes = 0;
for ($i = 0; $i < $count; $i++) {
    $v = rval(0);
    $yaml = $dumper->dump($v);
    $bytes += strlen($yaml);
    try {
        $back = $loader->load($yaml);
        $ok = same($v, $back);
    } catch (Throwable $e) {
        $ok = false;
        $back = $e->getMessage();
    }
    if (!$ok && $bad++ < 3) echo "MISMATCH\n" . var_export($v, true) . "\n--- yaml\n$yaml--- back\n" . var_export($back, true) . "\n";
}
printf("%d random values (%.1f MB of YAML): %d round-tripped identically, %d differed\n", $count, $bytes / 1e6, $count - $bad, $bad);

if ($suite = $argv[2] ?? null) {
    $n = $okc = 0;
    $objLoader = new Loader(true, false, false);
    foreach (array_merge(glob("$suite/*/in.json"), glob("$suite/*/*/in.json")) as $jf) {
        $dir = dirname($jf);
        if (is_file("$dir/error")) continue;
        $docs = $objLoader->loadAll(file_get_contents("$dir/in.yaml"));
        $n++;
        $again = $objLoader->loadAll($dumper->dumpAll($docs));
        if (same($docs, $again)) $okc++; else echo "suite mismatch: $dir\n";
    }
    printf("suite: %d/%d documents with in.json re-dumped and re-loaded identically\n", $okc, $n);
}
exit($bad ? 1 : 0);
