// analyze.js - measure drainage-network statistics after each stage of the
// pipeline, averaged over several seeds. Run: node analyze.js [size] [seeds]
'use strict';
const T = require('./terrain.js');
const size = +(process.argv[2] || 256), seeds = +(process.argv[3] || 5);
const stages = ['noise', 'tectonics', 'done'], label = { noise: '1 noise only', tectonics: '2 + uplift/rivers', done: '3+4 + rain, weathering' };
const acc = {}; let ms = 0;
for (let s = 1; s <= seeds; s++) {
  const t = Date.now(); let prev = null;
  for (const st of T.pipeline(size, s)) {
    // Measure a stage once it is complete (when the next stage begins, or at the end).
    if (prev && prev.stage !== st.stage && stages.includes(prev.stage)) measure(prev.stage, prev.h);
    if (st.stage === 'done') measure('done', st.h);
    prev = { stage: st.stage, h: Float64Array.from(st.h) };
  }
  ms += Date.now() - t;
}
function measure(stage, h) {
  const a = T.analyse(h, size);
  (acc[stage] = acc[stage] || []).push(a);
}
const mean = (xs, f) => xs.reduce((s, x) => s + f(x), 0) / xs.length;
console.log(`${seeds} seeds, ${size}x${size}, mean pipeline time ${(ms / seeds / 1000).toFixed(2)} s\n`);
console.log('stage                      pits   largest basin   Hack h   concavity θ   fit R²');
for (const st of stages) {
  const xs = acc[st];
  console.log(`${label[st].padEnd(26)}${mean(xs, a => a.pits).toFixed(0).padStart(5)}${mean(xs, a => a.maxArea).toFixed(0).padStart(16)}${mean(xs, a => a.hack).toFixed(3).padStart(9)}${mean(xs, a => a.concavity).toFixed(3).padStart(14)}${mean(xs, a => a.flintR2).toFixed(3).padStart(9)}`);
}
console.log('\nreal river networks: Hack h ≈ 0.5-0.6, concavity θ ≈ 0.35-0.6');
