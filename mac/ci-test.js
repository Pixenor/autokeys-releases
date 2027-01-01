// Build check for the Mac helper (run by .github/workflows/mac.yml on a Mac runner).
//   node mac/ci-test.js <path to akhelper> <out.json>
// Starts the helper, asks for a hotkey-free typed word, then types it from a second helper as a
// real keyboard would and checks that the first one noticed. Results go to <out.json>.
const { spawn } = require('child_process');
const fs = require('fs');

const exe = process.argv[2];
const outFile = process.argv[3];
const result = { steps: [] };
const log = (s) => { result.steps.push(s); console.log(s); };

function start(name) {
  const p = spawn(exe, [], { stdio: ['pipe', 'pipe', 'pipe'], env: { ...process.env, AKHELPER_DEBUG: '1' } });
  const events = [];
  let buf = '';
  p.stdout.on('data', (d) => {
    buf += d;
    let i;
    while ((i = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, i); buf = buf.slice(i + 1);
      try { events.push(JSON.parse(line)); } catch { log(name + ' bad line: ' + line); }
    }
  });
  p.stderr.on('data', (d) => log(name + ' stderr: ' + String(d).trim()));
  let q = 0;
  const call = (c, a = {}) => new Promise((resolve) => {
    const id = ++q;
    p.stdin.write(JSON.stringify({ ...a, c, q: id }) + '\n');
    const t0 = Date.now();
    const iv = setInterval(() => {
      const r = events.find((e) => e.q === id);
      if (r || Date.now() - t0 > 8000) { clearInterval(iv); resolve(r || { timeout: true }); }
    }, 50);
  });
  return { p, events, call };
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  const a = start('A');
  await sleep(800);
  log('ready: ' + JSON.stringify(a.events.find((e) => e.e === 'ready')));
  const ping = await a.call('ping');
  log('ping: ' + JSON.stringify(ping));
  result.trusted = !!ping.trusted;
  const cfg = await a.call('config', { strings: [{ id: 's1', s: 'zzqtest' }], keys: [{ id: 'k1', code: 96, mods: ['ctrl', 'alt'] }], instant: false });
  log('config: ' + JSON.stringify(cfg));
  result.tap = !!cfg.tap;
  const pos = await a.call('pos');
  log('pos: ' + JSON.stringify(pos));
  result.pos = pos;
  const front = await a.call('front');
  log('front: ' + JSON.stringify(front));
  if (cfg.tap) {
    const b = start('B');
    await sleep(500);
    await b.call('type', { text: 'zzqtest ', raw: true });
    await sleep(800);
    const hs = a.events.find((e) => e.e === 'hs');
    log('hotstring event: ' + JSON.stringify(hs));
    result.hotstring = !!(hs && hs.id === 's1' && hs.n === 7);
    // Mouse buttons: middle, and Back (button 3) once.
    await a.call('config', { mouse: [{ id: 'm1', btn: 'middle', mods: [], swallow: true }, { id: 'x1', btn: 'x1', mods: [], swallow: true }] });
    await b.call('click', { btn: 'middle', n: 1, raw: true });
    const xr = await b.call('xbutton', { n: 1, raw: true });
    log('xbutton reply: ' + JSON.stringify(xr));
    await sleep(800);
    log('mouse events: ' + JSON.stringify(a.events.filter((e) => e.e === 'mb' || e.e === 'dbg')));
    result.backButton = a.events.some((e) => e.e === 'mb' && e.id === 'x1');
    b.p.kill();
  } else {
    log('no event tap here (Accessibility not allowed for this runner), skipping the typing check');
  }
  a.p.stdin.end();
  await sleep(500);
  result.exitedWithApp = a.p.exitCode !== null;
  log('helper stopped when its input closed: ' + result.exitedWithApp);
  result.ok = !!ping.ok && result.exitedWithApp && (!result.tap || result.hotstring);
  fs.writeFileSync(outFile, JSON.stringify(result, null, 2));
  process.exit(result.ok ? 0 : 1);
})();
