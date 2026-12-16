<?php
// Robustness: byte-level mutations of the test-suite inputs. Every input must either parse
// or raise Yarrow\ParseError - no PHP warnings, no other exceptions - and stay fast.
// Usage: php tests/mutate.php SUITE_DIR [count] [--seed=N]
declare(strict_types=1);
require __DIR__ . '/../src/autoload.php';

set_error_handler(static function (int $no, string $msg, string $file, int $line): never {
    throw new ErrorException($msg, 0, $no, $file, $line);
});
$root = $argv[1];
$count = (int) ($argv[2] ?? 10000);
$seed = 1;
foreach ($argv as $a) if (str_starts_with($a, '--seed=')) $seed = (int) substr($a, 7);
mt_srand($seed);
$seeds = array_map('file_get_contents', array_merge(glob("$root/*/in.yaml"), glob("$root/*/*/in.yaml")));
$pieces = ["\n", ' ', "\t", '-', '? ', ': ', ':', '#', '[', ']', '{', '}', ',', '"', "'", '|', '>', '&a', '*a', '!', '!!', '%', '---', '...', '\\', "\r\n", "\u{FEFF}", 'x'];
$ok = $rejected = 0;
$worst = 0.0;
$worstInput = '';
$t0 = microtime(true);
for ($i = 0; $i < $count; $i++) {
    $s = $seeds[mt_rand(0, count($seeds) - 1)];
    for ($k = mt_rand(1, 6); $k > 0; $k--) {
        $p = mt_rand(0, strlen($s));
        $s = match (mt_rand(0, 3)) {
            0 => substr($s, 0, $p) . substr($s, $p + mt_rand(1, 4)),
            1 => substr($s, 0, $p) . $pieces[mt_rand(0, count($pieces) - 1)] . substr($s, $p),
            2 => substr($s, 0, $p) . chr(mt_rand(0, 255)) . substr($s, $p + 1),
            3 => substr($s, 0, $p) . substr($s, mt_rand(0, strlen($s)), mt_rand(0, 30)) . substr($s, $p),
        };
    }
    $t = microtime(true);
    try {
        (new Yarrow\Parser())->parse($s);
        $ok++;
    } catch (Yarrow\ParseError) {
        $rejected++;
    } catch (Throwable $e) {
        echo "CRASH on input " . json_encode($s, JSON_INVALID_UTF8_SUBSTITUTE) . ":\n  " . get_class($e) . ': ' . $e->getMessage() . ' at ' . basename($e->getFile()) . ':' . $e->getLine() . "\n";
        exit(1);
    }
    $dt = microtime(true) - $t;
    if ($dt > $worst) { $worst = $dt; $worstInput = $s; }
}
printf("%d mutated inputs: %d parsed, %d rejected with ParseError, 0 crashes; slowest %.1f ms (%d bytes); total %.1fs\n",
    $count, $ok, $rejected, $worst * 1000, strlen($worstInput), microtime(true) - $t0);
