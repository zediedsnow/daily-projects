// Reads a JSON array of YAML documents on stdin, prints a JSON array of event texts (or null on error).
const { testEvents } = require('./te.js');
let buf = '';
process.stdin.on('data', d => buf += d);
process.stdin.on('end', () => {
  const inputs = JSON.parse(buf);
  const out = inputs.map(src => {
    try {
      const r = testEvents(src);
      if (r.error) return null;
      return r.events.join('\n') + '\n';
    } catch (e) { return null; }
  });
  process.stdout.write(JSON.stringify(out));
});
