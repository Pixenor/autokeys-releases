// Installs the real lock screen helper on a real Windows, locks it, and unlocks it with the real scripts.
const { spawnSync } = require('child_process'); const fs = require('fs'); const os = require('os'); const path = require('path');
const E = require('./app/src/elevate.js'); const S = require('./app/src/signin.js'); const W = require('./app/src/wake.js'); const crypto = require('crypto');
let bad = 0; const ok = (c, m) => { console.log((c ? 'ok   ' : 'FAIL ') + m); if (!c) bad++; };
const sleep = (n) => new Promise((r) => setTimeout(r, n));
const PW = process.env.TEST_PW; const t0 = Date.now(); const say = (m) => console.log(`[${((Date.now() - t0) / 1000).toFixed(1)}] ${m}`);
setTimeout(() => { console.log('FAIL timeout'); logs(); process.exit(2); }, 240000);
const readLog = () => { try { return fs.readFileSync(path.join(S.DIR, 'helper-log.txt'), 'utf8'); } catch { return '(no log)'; } };
const logs = () => console.log('--- helper-log\n' + readLog());
const code = (p) => p.then(() => 200, (e) => Number((/HTTP (\d+)/.exec(e.message) || [])[1]) || e.message);
async function setup(on) { // what elevate.elevated() starts after the Yes; this runner is an administrator already
  const srcDir = path.join(os.tmpdir(), 'ak-src'); fs.mkdirSync(srcDir, { recursive: true }); const files = {};
  for (const n of S.FILES) { files[n] = Buffer.from('\uFEFF' + fs.readFileSync(path.join(__dirname, 'app/src/signin', n), 'utf8')); fs.writeFileSync(path.join(srcDir, n), files[n]); }
  const sid = (await E.ps('[Security.Principal.WindowsIdentity]::GetCurrent().User.Value')).out.trim();
  const args = { srcDir, files, folder: 'Pixenor AutoKeys Helper', run: 'install.ps1', args: on ? '-UserSid $sid' : '-Remove', keep: true, sid };
  if (on) { fs.appendFileSync(path.join(srcDir, 'agent.ps1'), '#x'); const r = await E.ps(E.bootstrap(args)); ok(r.code === 1 && !S.installed(), 'a swapped script is refused'); fs.writeFileSync(path.join(srcDir, 'agent.ps1'), files['agent.ps1']); }
  return E.ps(E.bootstrap(args));
}
(async () => {
  say('session ' + JSON.stringify(spawnSync('query', ['session'], { encoding: 'utf8' }).stdout));
  const r = await setup(true); say('install ' + r.code + ' ' + r.out.trim());
  try { console.log(fs.readFileSync(path.join(S.DIR, 'error.txt'), 'utf8')); } catch { /* none */ }
  ok(r.code === 0 && S.installed(), 'helper installed');
  let st = null; for (let i = 0; i < 40 && !st; i++) { st = await S.state(); if (!st) await sleep(1000); }
  say('state ' + JSON.stringify(st)); logs();
  ok(st && st.locked === false, 'helper answers, PC not locked');
  ok(await code(S.frame()) === 409, 'no picture while not locked'); ok(await code(S.send(['c l'])) === 409, 'no clicks while not locked'); ok(await code(S.call('POST', '/unlock', Buffer.from('x'))) === 409, 'no typing while not locked');
  console.log(spawnSync('icacls', [S.DIR], { encoding: 'utf8' }).stdout);
  { const c = await E.ps("(Get-ItemProperty 'HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\System').DisableCAD"); say('DisableCAD ' + c.out.trim()); }
  say('lock'); spawnSync('rundll32.exe', ['user32.dll,LockWorkStation']);
  for (let i = 0; i < 20; i++) { st = await S.state(); if (st && st.locked) break; await sleep(500); }
  say('state ' + JSON.stringify(st)); ok(st && st.locked, 'sees that the PC is locked');
  if (st && st.locked) {
    await sleep(1500); const f = await S.frame(); ok(f.length > 3000, 'picture of the lock screen, ' + f.length); console.log('IMG1:' + f.toString('base64'));
    let u = JSON.parse(String(await S.call('POST', '/unlock', Buffer.from('not the password'), 25000))); say('wrong ' + JSON.stringify(u)); ok(u.ok && !u.unlocked, 'wrong password does not unlock');
    st = await S.state(); say('state ' + JSON.stringify(st)); console.log('IMG2:' + (await S.frame()).toString('base64'));
    // The right one goes the whole way: encrypted as the phone does it, through the watcher that also fetches pictures.
    let frames = 0; const seen = []; const udir = fs.mkdtempSync(path.join(os.tmpdir(), 'ak-')); const said = [];
    const el = { app: { getPath: () => udir }, powerMonitor: { on() {} }, Notification: class { constructor(o) { said.push(o.title); } show() {} } };
    const w = S.startWatch(el, { watching: () => true, setExternal: (_e, on) => seen.push(on), pushFrame: () => { frames++; } }, (m) => say('log: ' + m));
    await sleep(2500); const ls = await w.status(); ok(ls.locked && ls.helper && frames > 1 && seen[0] === true, 'live pictures of the lock screen, ' + frames);
    const me = crypto.createECDH('prime256v1'); me.generateKeys(); const iv = crypto.randomBytes(12); const pair = 'p'.repeat(43);
    const k = Buffer.from(crypto.hkdfSync('sha256', me.computeSecret(Buffer.from(ls.pub, 'base64')), pair, S.INFO, 32)); const c = crypto.createCipheriv('aes-256-gcm', k, iv);
    const msg = { pub: me.getPublicKey('base64'), iv: iv.toString('base64'), data: Buffer.concat([c.update(PW), c.final(), c.getAuthTag()]).toString('base64') };
    ok((await w.unlock({ ...msg, data: msg.data.slice(4) }, pair)).ok === false, 'a changed message is refused');
    const ls2 = await w.status(); const me2 = crypto.createCipheriv('aes-256-gcm', Buffer.from(crypto.hkdfSync('sha256', me.computeSecret(Buffer.from(ls2.pub, 'base64')), pair, S.INFO, 32)), iv);
    u = await w.unlock({ ...msg, data: Buffer.concat([me2.update(PW), me2.final(), me2.getAuthTag()]).toString('base64') }, pair); say('right ' + JSON.stringify(u)); ok(u.ok && u.unlocked, 'right password unlocks');
    await sleep(1500); ok(seen.at(-1) === false && !w.locked(), 'live screen goes back to normal'); w.stop();
    ok(said.length === 1 && S.history(el.app)[0].ok === true, 'notification and history: ' + said); ok(!fs.readdirSync(udir).some((f) => fs.readFileSync(path.join(udir, f), 'utf8').includes(PW)), 'no password on disk');
    st = await S.state(); say('state ' + JSON.stringify(st)); if (st && st.locked) console.log('IMG3:' + (await S.frame()).toString('base64')); else ok(await code(S.frame()) === 409, 'no picture after unlocking');
  }
  ok(!readLog().includes(PW) && !readLog().includes('not the password'), 'no password in the log'); logs();
  say('wake ' + JSON.stringify(await W.check())); say('cards ' + JSON.stringify(W.cards()));
  const w = await E.ps(fs.readFileSync(path.join(__dirname, 'app/src/signin', 'wake.ps1'), 'utf8')); say('wake.ps1 ' + w.code);
  const x = await setup(false); await sleep(1500); ok(x.code === 0 && !fs.existsSync(S.DIR), 'removed, folder gone');
  ok(!/Lock Screen Helper/.test(spawnSync('schtasks', ['/query', '/fo', 'csv'], { encoding: 'utf8' }).stdout), 'task gone');
  const left = (await E.ps("@(Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object CommandLine -like '*AutoKeys Helper*').Count")).out.trim(); ok(left === '0', 'no process left ' + left);
  process.exit(bad ? 1 : 0);
})().catch((e) => { console.log('FAIL ' + e.stack); logs(); process.exit(1); });
