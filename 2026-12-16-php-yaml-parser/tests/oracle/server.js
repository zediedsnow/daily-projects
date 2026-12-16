// Line protocol: each stdin line is a JSON array of YAML texts; answers one JSON line.
const { testEvents } = require('./te.js');
const rl = require('readline').createInterface({ input: process.stdin });
rl.on('line', line => {
  const out = JSON.parse(line).map(src => {
    try { const r = testEvents(src); return r.error ? null : r.events.join('\n') + '\n'; } catch (e) { return null; }
  });
  process.stdout.write(JSON.stringify(out) + '\n');
});
