// The AI job runner on a real desktop: real eyes, mouse, keyboard and pictures; only the AI's answers are scripted.
const electron = require('electron'); const { app } = electron; const fs = require('fs'); const path = require('path');
const out = path.join(__dirname, 'out'); fs.mkdirSync(out, { recursive: true });
app.setPath('userData', path.join(out, 'data'));
app.on('window-all-closed', () => {});
let bad = 0; const ok = (c, m) => { console.log((c ? 'ok   ' : 'FAIL ') + m); if (!c) bad++; };
setTimeout(() => { console.log('FAIL timeout'); app.exit(2); }, 200000);
app.whenReady().then(async () => {
  const agent = require('./app/src/agent.js'); const jobs = require('./app/src/jobs.js');
  fs.mkdirSync(app.getPath('userData'), { recursive: true }); jobs.allow(app, true);
  const page = path.join(out, 'chat.html');
  fs.writeFileSync(page, '<meta charset="utf-8"><title>Test chat</title><h1>Rahim</h1><div id="log"></div><input aria-label="Message" id="m"><button onclick="document.title=\'Sent \'+m.value;log.textContent=m.value;m.value=\'\'">Send</button>');
  const seen = [];
  const num = (b, re) => { const l = b.things.split('\n').find((x) => re.test(x)); return l ? Number(l.split(' ')[0]) || 0 : 0; };
  const base = { note: 'test', el: 0, x: 0, y: 0, text: '', clear: false, enter: false, key: '', ctrl: false, alt: false, shift: false, win: false, dir: 'down', amount: 0, target: '', sec: 1, risk: 'none', result: '' };
  const TEXT = 'কাল দেখা হবে 🙂';
  let typed = false; let n = 0;
  const call = async (b) => {
    n++; seen.push(b); fs.writeFileSync(path.join(out, `see-${n}.txt`), b.title + '\n' + b.windows + '\n\n' + b.things); if (b.image) fs.writeFileSync(path.join(out, `see-${n}.jpg`), Buffer.from(b.image, 'base64'));
    const st = (o) => ({ ok: true, ticket: 't', step: { ...base, ...o } });
    if (/^Sent /.test(b.title)) return st({ action: 'done', result: b.title });
    if (n > 14) return st({ action: 'fail', result: 'lost' });
    const box = num(b, /Edit "Message"/); const btn = num(b, /Button "Send"/);
    if (!box) { const w = b.windows.split('\n').find((x) => /Test chat/.test(x)); return n === 1 ? st({ action: 'open', target: page }) : w && !/Test chat/.test(b.title) ? st({ action: 'window', target: w.split(' ')[0] }) : st({ action: 'wait', sec: 2 }); }
    if (!typed) { typed = true; return st({ action: 'type', el: box, text: TEXT }); }
    return st({ action: 'click', el: btn, risk: 'send' });
  };
  const code = await agent.run(electron, { id: 'e', step: 0 }, { data: { entries: [{ id: 'e', title: 'Test', steps: [{ kind: 'ai', goal: 'g', sends: true }] }] }, listApps: async () => [], appName: 'A', call });
  console.log(seen[seen.length - 1].things.slice(0, 1500));
  const h = jobs.history(app)[0];
  console.log(JSON.stringify(h)); console.log(fs.readFileSync(path.join(app.getPath('userData'), 'agent-log.txt'), 'utf8'));
  ok(code === 0 && h.result.includes(TEXT), 'opened the page, typed the exact Bangla text, pressed Send');
  ok(seen.some((b) => b.image.length > 5000), 'pictures of the screen');
  ok(!seen.some((b) => /Pixenor|Stop/.test(b.things)), 'its own bar is not in the list');
  app.exit(bad ? 1 : 0);
});
