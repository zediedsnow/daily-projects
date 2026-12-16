<?php
// Differential fuzzer: random YAML streams from tests/Generator.php are parsed by Yarrow and
// compared with the events the generator recorded while writing them; with --oracle=DIR
// the same inputs also go through the `yaml` npm package (eemeli/yaml) as a second opinion.
// Usage: php tests/fuzz.php [count] [--seed=N] [--oracle=path/to/oracle.js] [--show=K]
declare(strict_types=1);
require __DIR__ . '/../src/autoload.php';
require __DIR__ . '/Generator.php';

use Yarrow\Parser;

$count = (int) ($argv[1] ?? 1000);
$seed = 1;
$oracle = null;
$show = 3;
foreach ($argv as $a) {
    if (str_starts_with($a, '--seed=')) $seed = (int) substr($a, 7);
    if (str_starts_with($a, '--oracle=')) $oracle = substr($a, 9);
    if (str_starts_with($a, '--show=')) $show = (int) substr($a, 7);
}
mt_srand($seed);
$gen = new StreamGenerator(4, $oracle !== null);
$stats = ['cases' => 0, 'bytes' => 0, 'yarrow_ok' => 0, 'yarrow_bad' => 0, 'oracle_ok' => 0, 'oracle_bad' => 0, 'oracle_disagree_both' => 0];
$shown = 0;
$bad = [];
$batch = [];
$t0 = microtime(true);
$parseTime = 0.0;

$flush = function () use (&$batch, &$stats, $oracle, &$shown, $show) {
    if (!$batch || $oracle === null) { $batch = []; return; }
    $p = proc_open(['node', $oracle], [0 => ['pipe', 'r'], 1 => ['pipe', 'w']], $pipes);
    fwrite($pipes[0], json_encode(array_column($batch, 0), JSON_INVALID_UTF8_SUBSTITUTE));
    fclose($pipes[0]);
    $out = json_decode(stream_get_contents($pipes[1]), true);
    proc_close($p);
    foreach ($batch as $i => [$yaml, $expected, $mine]) {
        if ($out[$i] === $expected) { $stats['oracle_ok']++; continue; }
        $stats['oracle_bad']++;
        if ($od = getenv('FUZZ_ODUMP')) { @mkdir($od, 0777, true); file_put_contents("$od/" . $stats['oracle_bad'] . '.yaml', $yaml); file_put_contents("$od/" . $stats['oracle_bad'] . '.txt', "=== expected\n$expected=== oracle\n" . ($out[$i] ?? "ERROR\n")); }
        if ($mine !== $expected) $stats['oracle_disagree_both']++;
        if ($shown++ < $show) {
            echo "--- ORACLE DIFFERS (#$i)\n" . $yaml . "--- expected\n" . $expected . "--- oracle\n" . ($out[$i] ?? "ERROR\n") . "\n";
        }
    }
    $batch = [];
};

for ($i = 0; $i < $count; $i++) {
    [$yaml, $events] = $gen->stream();
    $expected = Parser::formatEvents($events);
    $stats['cases']++;
    $stats['bytes'] += strlen($yaml);
    $t = microtime(true);
    try {
        $mine = Parser::formatEvents((new Parser())->parse($yaml));
    } catch (Yarrow\ParseError $e) {
        $mine = 'ERROR ' . $e->getMessage() . "\n";
    }
    $parseTime += microtime(true) - $t;
    if ($mine === $expected) {
        $stats['yarrow_ok']++;
    } else {
        $stats['yarrow_bad']++;
        $bad[] = [$yaml, $expected, $mine];
        if ($shown++ < $show) echo "--- YARROW DIFFERS (case $i)\n" . $yaml . "--- expected\n" . $expected . "--- yarrow\n" . $mine . "\n";
    }
    $batch[] = [$yaml, $expected, $mine];
    if (count($batch) >= 2000) $flush();
}
$flush();
if ($bad && ($dump = getenv('FUZZ_DUMP'))) {
    usort($bad, fn($a, $b) => strlen($a[0]) <=> strlen($b[0]));
    @mkdir($dump, 0777, true);
    foreach (array_slice($bad, 0, 20) as $j => [$y, $e, $m]) file_put_contents("$dump/$j.txt", "$y\n=== expected\n$e=== yarrow\n$m");
}
printf("%d streams (%.1f MB), yarrow matches the construction on %d, differs on %d (parse %.1fs)\n",
    $stats['cases'], $stats['bytes'] / 1e6, $stats['yarrow_ok'], $stats['yarrow_bad'], $parseTime);
if ($oracle !== null) {
    printf("oracle (eemeli/yaml) matches on %d, differs on %d (of which yarrow also differs: %d)\n",
        $stats['oracle_ok'], $stats['oracle_bad'], $stats['oracle_disagree_both']);
}
printf("total %.1fs\n", microtime(true) - $t0);
exit($stats['yarrow_bad'] ? 1 : 0);
