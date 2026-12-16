<?php
// Runs the official yaml-test-suite (data branch layout): compares the event stream
// for every valid case and requires a parse error for every error case.
declare(strict_types=1);
require __DIR__ . '/../src/autoload.php';

use Yarrow\Parser;
use Yarrow\ParseError;

$root = $argv[1] ?? __DIR__ . '/yaml-test-suite';
$verbose = in_array('-v', $argv, true);
$only = null;
foreach ($argv as $a) if (str_starts_with($a, '--only=')) $only = substr($a, 7);

$cases = [];
foreach (glob("$root/*", GLOB_ONLYDIR) as $d) {
    if (is_file("$d/in.yaml")) $cases[basename($d)] = $d;
    elseif (preg_match("/^[0-9A-Z]{4}$/", basename($d))) foreach (glob("$d/*", GLOB_ONLYDIR) as $sub) if (is_file("$sub/in.yaml")) $cases[basename($d) . '/' . basename($sub)] = $sub;
}
ksort($cases);
$pass = $fail = $jsonCases = $jsonPass = 0;
$failed = [];
$t0 = microtime(true);
foreach ($cases as $id => $dir) {
    if ($only !== null && $id !== $only) continue;
    $yaml = file_get_contents("$dir/in.yaml");
    $isError = is_file("$dir/error");
    $expected = is_file("$dir/test.event") ? file_get_contents("$dir/test.event") : '';
    try {
        $got = Parser::formatEvents((new Parser())->parse($yaml));
        $err = null;
    } catch (ParseError $e) {
        $got = null;
        $err = $e->getMessage();
    }
    $ok = $isError ? $got === null : $got === $expected;
    if ($ok && !$isError && is_file("$dir/in.json")) {
        // the composed values must equal the suite's JSON rendering
        $jsonCases++;
        try {
            $docs = (new Yarrow\Loader(true, false, false))->loadAll($yaml);
            $want = json_stream(file_get_contents("$dir/in.json"));
            if (!same_json($docs, $want)) { $ok = false; $err = 'value mismatch: ' . json_encode($docs); $got = null; }
            else $jsonPass++;
        } catch (Throwable $e) { $ok = false; $got = null; $err = 'load: ' . $e->getMessage(); }
    }
    if ($ok) { $pass++; continue; }
    $fail++;
    $failed[] = $id;
    if ($verbose || $only !== null) {
        $name = trim((string) @file_get_contents("$dir/==="));
        echo "=== FAIL $id: $name\n--- yaml\n$yaml\n--- expected" . ($isError ? ' ERROR' : '') . "\n$expected--- got\n" . ($got ?? "ERROR: $err\n") . "\n";
    }
}
$dt = microtime(true) - $t0;
printf("%d/%d passed (%d failed) in %.2fs; composed values equal in.json for %d/%d\n", $pass, $pass + $fail, $fail, $dt, $jsonPass, $jsonCases);
if ($failed) echo 'failed: ' . implode(' ', $failed) . "\n";
exit($fail ? 1 : 0);

/** Splits a stream of concatenated JSON texts. */
function json_stream(string $s): array
{
    $out = [];
    $n = strlen($s);
    $i = 0;
    while (true) {
        while ($i < $n && ctype_space($s[$i])) $i++;
        if ($i >= $n) return $out;
        $start = $i;
        $depth = 0;
        $inStr = false;
        for (; $i < $n; $i++) {
            $c = $s[$i];
            if ($inStr) { if ($c === '\\') $i++; elseif ($c === '"') { $inStr = false; if (!$depth) { $i++; break; } } continue; }
            if ($c === '"') $inStr = true;
            elseif ($c === '[' || $c === '{') $depth++;
            elseif ($c === ']' || $c === '}') { $depth--; if (!$depth) { $i++; break; } }
            elseif (!$depth && ctype_space($c)) break;
        }
        $out[] = json_decode(substr($s, $start, $i - $start), false, 512, JSON_THROW_ON_ERROR);
    }
}

function same_json(mixed $a, mixed $b): bool
{
    if ((is_int($a) || is_float($a)) && (is_int($b) || is_float($b))) return $a == $b;
    if (is_array($a) && is_array($b)) {
        if (count($a) !== count($b)) return false;
        foreach ($a as $i => $v) if (!array_key_exists($i, $b) || !same_json($v, $b[$i])) return false;
        return true;
    }
    if ($a instanceof stdClass && $b instanceof stdClass) {
        $x = get_object_vars($a); $y = get_object_vars($b);
        if (count($x) !== count($y)) return false;
        foreach ($x as $k => $v) if (!array_key_exists($k, $y) || !same_json($v, $y[$k])) return false;
        return true;
    }
    return $a === $b;
}
