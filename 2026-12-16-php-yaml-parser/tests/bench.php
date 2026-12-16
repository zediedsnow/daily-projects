<?php
// Throughput on a realistic document plus scaling checks on adversarial shapes.
declare(strict_types=1);
require __DIR__ . '/../src/autoload.php';
ini_set('memory_limit', '2G');

function timeit(callable $f): float { $t = microtime(true); $f(); return microtime(true) - $t; }

mt_srand(42);
$records = [];
for ($i = 0; $i < 4000; $i++) {
    $records[] = [
        'apiVersion' => 'apps/v1', 'kind' => 'Deployment',
        'metadata' => ['name' => "svc-$i", 'labels' => ['app' => "svc-$i", 'tier' => ['web', 'db', 'cache'][$i % 3]]],
        'spec' => ['replicas' => mt_rand(1, 9), 'paused' => $i % 7 === 0, 'ratio' => mt_rand() / mt_getrandmax(),
            'containers' => [['name' => 'main', 'image' => "registry.example.com/team/svc-$i:1.$i",
                'args' => ['--port', (string) (8000 + $i), '--verbose'], 'env' => ['MODE' => 'prod', 'EMPTY' => null]]],
            'script' => "#!/bin/sh\nset -e\necho starting svc-$i\nexec /app --config /etc/app.yaml\n",
            'note' => "Line one: has a colon\nLine two # not a comment"],
    ];
}
$yaml = (new Yarrow\Dumper())->dumpAll($records);
$mb = strlen($yaml) / 1e6;
$events = null;
$t = timeit(function () use ($yaml, &$events) { $events = (new Yarrow\Parser())->parse($yaml); });
$back = null;
$t2 = timeit(function () use ($yaml, &$back) { $back = (new Yarrow\Loader())->loadAll($yaml); });
printf("realistic: %.2f MB, %d events: parse %.2fs (%.2f MB/s), load %.2fs, round trip %s\n",
    $mb, count($events), $t, $mb / $t, $t2, $back === $records ? 'identical' : 'DIFFERENT');

$shapes = [
    'nested flow [[[...]]]' => fn(int $n) => str_repeat('[', $n) . str_repeat(']', $n),
    'nested flow {a: {a: ...}}' => fn(int $n) => str_repeat('{a: ', $n) . 'x' . str_repeat('}', $n),
    'nested block "- - - ..."' => fn(int $n) => implode('', array_map(fn($i) => str_repeat(' ', $i) . "-\n", range(0, $n - 1))) . str_repeat(' ', $n) . "x\n",
    'nested block maps' => fn(int $n) => implode('', array_map(fn($i) => str_repeat(' ', $i) . "k:\n", range(0, $n - 1))) . str_repeat(' ', $n) . "v\n",
    'long plain line' => fn(int $n) => 'key: ' . str_repeat('word ', $n) . "\n",
    'multi-line plain' => fn(int $n) => "key: first\n" . str_repeat("  more words\n", $n),
    'flow seq of pairs' => fn(int $n) => '[' . implode(', ', array_map(fn($i) => "k$i: v$i", range(1, $n))) . "]\n",
    'unclosed flow' => fn(int $n) => str_repeat('[a, ', $n) . "\n",
    'many anchors+aliases' => fn(int $n) => implode('', array_map(fn($i) => "- &a$i [*a" . max(0, $i - 1) . "]\n", range(1, $n))),
];
foreach ($shapes as $name => $make) {
    $row = [];
    foreach ([500, 1000, 2000] as $n) {
        $src = $make($n);
        $dt = timeit(function () use ($src) { try { (new Yarrow\Parser())->parse($src); } catch (Yarrow\ParseError) {} });
        $row[] = sprintf('n=%d %.3fs', $n, $dt);
    }
    printf("%-28s %s\n", $name, implode('  ', $row));
}
