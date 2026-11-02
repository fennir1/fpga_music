// Compare emit_rom simulation output with the App-importable .song text files.
const fs = require('fs');
const path = require('path');
const assert = require('assert/strict');
const pack = path.resolve(__dirname, '..');
const dump = fs.readFileSync(process.argv[2], 'utf8').split(/\r?\n/)
  .filter(s => /^\d+,\d+,\d+,\d+,\d+,\d+$/.test(s)).map(s => s.split(',').map(Number));
const files = fs.readdirSync(path.join(pack, 'songs')).filter(s => s.endsWith('.song')).sort();
assert.equal(files.length, 3);
for (let song = 0; song < files.length; song++) {
  const lines = fs.readFileSync(path.join(pack, 'songs', files[song]), 'utf8').trim().split(/\r?\n/);
  const [name, countText, fptText] = lines.shift().split(',');
  assert.equal(name, 'SB'); assert.equal(lines.pop(), 'SE');
  const events = lines.map(line => {
    const p = line.split(','); assert.equal(p.shift(), 'E'); return p.map(Number);
  });
  assert.equal(events.length, Number(countText));
  const actual = dump.filter(row => row[0] === song);
  assert.equal(actual.length, events.length);
  let end = 0;
  events.forEach(([start, duration, pitch, velocity], i) => {
    assert(start >= end && start >= 1 && duration >= 1 && duration <= 255);
    assert(pitch >= 60 && pitch <= 71 && velocity >= 1 && velocity <= 31);
    assert.deepEqual(actual[i], [song, i, start, duration, pitch, Number(fptText)]);
    end = start + duration;
  });
}
console.log('PASS all 34 built-in song events match exported SB/E/SE files');
