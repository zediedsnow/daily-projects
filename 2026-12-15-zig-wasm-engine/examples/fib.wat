(module
  ;; naive recursive Fibonacci: a call-heavy micro-benchmark
  (func $fib (export "fib") (param $n i32) (result i32)
    (if (result i32) (i32.lt_u (local.get $n) (i32.const 2))
      (then (local.get $n))
      (else (i32.add (call $fib (i32.sub (local.get $n) (i32.const 1)))
                     (call $fib (i32.sub (local.get $n) (i32.const 2)))))))
  ;; multi-value + loop: returns (gcd, steps) of two numbers
  (func (export "gcd") (param $a i64) (param $b i64) (result i64 i32)
    (local $steps i32)
    (block $done
      (loop $next
        (br_if $done (i64.eqz (local.get $b)))
        (local.get $b)
        (local.set $b (i64.rem_u (local.get $a) (local.get $b)))
        (local.set $a)
        (local.set $steps (i32.add (local.get $steps) (i32.const 1)))
        (br $next)))
    (local.get $a) (local.get $steps)))
