// The engine accepts the scripts the app writes, and a "do it now" script really types and unlocks a saved password.
const fs = require('fs'); const path = require('path'); const { spawnSync, execFileSync } = require('child_process');
const ahk = require('./app/src/ahk.js');
const E = process.env.ENGINE; const out = path.join(__dirname, 'out'); fs.mkdirSync(out, { recursive: true });
let bad = 0; const ok = (c, m) => { console.log((c ? 'ok   ' : 'FAIL ') + m); if (!c) bad++; };
const file = (n, s) => { const f = path.join(out, n); fs.writeFileSync(f, '\uFEFF' + s, 'utf8'); return f; };
const run = (args) => spawnSync(E, args, { encoding: 'utf8', timeout: 60000 });
const steps = [{ kind: 'open', target: 'https://example.com' }, { kind: 'ai', goal: 'a "b" ; c', sends: true }, { kind: 'power', power: 'lock' }, { kind: 'media', mediaKey: 'Volume_Up' }, { kind: 'snap' }, { kind: 'close', mode: 'active' }];
const sch = { kind: 'once', at: '2030-01-01T10:00', since: '20260101000000' };
const all = [{ id: 'a', type: 'steps', steps, trigger: 'F9', mods: { ctrl: true }, schedule: sch }, { id: 'b', type: 'password', secret: 'AAAA', trigger: 'pw1', mods: {} }];
let r = run(['/ErrorStdOut', '/validate', file('all.ahk', ahk.generate(all, { appPath: 'C:\\x.exe', stateFile: 'C:\\s.ini', remoteDir: 'C:\\r', botOn: true, botLock: 'C:\\l' }))]);
ok(r.status === 0, 'main script is valid ' + r.stdout + r.stderr);
r = run(['/ErrorStdOut', '/validate', file('once.ahk', ahk.generateOnce(all[0], { appPath: 'C:\\x.exe' }))]);
ok(r.status === 0, 'one-time script is valid ' + r.stdout + r.stderr);
fs.writeFileSync(path.join(out, 'broken.ahk'), 'foo(');
ok(run(['/ErrorStdOut', '/validate', path.join(out, 'broken.ahk')]).status !== 0, 'a broken script is noticed');
// A saved password opens again.
const sec = execFileSync('powershell.exe', ['-NoProfile', '-Command', "Add-Type -AssemblyName System.Security; [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes('s3cret'), $null, 'CurrentUser'))"], { encoding: 'utf8' }).trim();
const res = path.join(out, 'pw.txt');
let s = ahk.generateOnce({ id: 'p', type: 'steps', steps: [{ kind: 'wait', sec: 0.1 }] }, {}).replace('AK_Now() {', `AK_Now() {\r\n    FileAppend(AK_Unprotect("${sec}"), "${res}")`);
const t = Date.now(); r = run(['/ErrorStdOut', file('pw.ahk', s)]);
ok(r.status === 0 && fs.existsSync(res) && fs.readFileSync(res, 'utf8') === 's3cret', 'saved password opens; the one-time script ends by itself after ' + (Date.now() - t) + ' ms ' + r.stdout + r.stderr);
process.exit(bad ? 1 : 0);
