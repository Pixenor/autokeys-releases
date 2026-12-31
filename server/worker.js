// Pixenor Automate - AI server (Cloudflare Worker, free plan).
// POST /assistant      : Premium users (Firebase ID token) -> the AI provider the admin picked.
// GET|POST /admin/ai   : the admin (thepixenor@gmail.com) reads/sets provider, models and keys.
// /remote/*            : address book for the AutoKeys phone app (see remote() below).
// Keys are stored in this Worker's KV (binding AK) and never sent back to any app.
// One file with no npm imports, so it can be pasted into the Cloudflare dashboard editor;
// that is why the providers are called over plain HTTPS.

const PROJECT_ID = 'pixenor-autokeys';
const ADMIN_EMAIL = 'thepixenor@gmail.com';
const DAILY_LIMIT = 80;
const PROVIDERS = ['claude', 'gemini', 'openai', 'groq'];
const DEFAULT_MODELS = { claude: 'claude-opus-5-5', gemini: 'gemini-3.5-flash-lite', openai: 'gpt-5-mini', groq: 'openai/gpt-oss-120b' };

const str = { type: 'string' };
const bool = { type: 'boolean' };
const int = { type: 'integer' };
const obj = (properties) => ({ type: 'object', additionalProperties: false, required: Object.keys(properties), properties });

const STEP = obj({
  kind: { type: 'string', enum: ['open', 'wait', 'type', 'keys', 'click', 'scroll', 'close', 'shot', 'snap', 'rec', 'mail'] },
  target: str, sec: { type: 'number' }, text: str,
  key: str, ctrl: bool, alt: bool, shift: bool, win: bool,
  x: str, y: str, button: { type: 'string', enum: ['Left', 'Right', 'Middle'] }, count: int,
  dir: { type: 'string', enum: ['Up', 'Down'] },
  mode: { type: 'string', enum: ['active', 'app'] }, exe: str,
  to: str, subject: str, body: str,
});

const AUTOKEY = obj({
  title: str,
  trigger: str,
  mods: obj({ shift: bool, ctrl: bool, alt: bool, win: bool }),
  clicks: int,
  type: { type: 'string', enum: ['text', 'run', 'format', 'close', 'action', 'steps'] },
  text: str,
  runTargets: { type: 'array', items: str },
  format: str,
  closeAll: bool, closeBrowsers: bool, closeExplorer: bool,
  closeApps: { type: 'array', items: str },
  actionKind: { type: 'string', enum: ['none', 'click', 'media', 'tab', 'email'] },
  clickX: str, clickY: str, clickButton: { type: 'string', enum: ['Left', 'Right', 'Middle'] }, clickCount: int,
  mediaKey: { type: 'string', enum: ['Volume_Up', 'Volume_Down', 'Volume_Mute', 'Media_Play_Pause', 'Media_Next', 'Media_Prev'] },
  tabCmd: { type: 'string', enum: ['next', 'prev', 'new', 'close', 'reopen'] },
  mailTo: str, mailSubject: str, mailBody: str, mailSend: bool,
  steps: { type: 'array', items: STEP },
  schedule: obj({
    kind: { type: 'string', enum: ['off', 'once', 'daily', 'every'] },
    at: str, time: str, days: { type: 'array', items: int }, every: int,
    unit: { type: 'string', enum: ['sec', 'min', 'hour'] }, catchup: bool,
  }),
});

const SCHEMA = obj({ reply: str, autokeys: { type: 'array', items: AUTOKEY } });

const SYSTEM = `You are the assistant inside Pixenor Automate, a Windows app where people make "AutoKeys": small automations started by a trigger.
The user tells you what they want, often in Banglish (Bangla written in English letters), Bangla, or simple English. Reply in the same style they write in, short and friendly.

Every answer is JSON: "reply" (what you say) and "autokeys" (the AutoKeys you propose; empty when you only answer or ask a question). Each AutoKey you return is added for the user right away (they can Edit or Undo it after), so only return complete, working ones, and in "reply" say it is done, never ask them to press Add. If something essential is missing (for example the text to type, or which site to open), ask in "reply" and propose nothing yet. Only invent a trigger when the user didn't give one; then pick a short, unusual word (like "@@", "sig1", ";date") or a free shortcut, and say which one you picked.

How an AutoKey works:
- Trigger, one of:
  - A typed word: trigger = the word (no spaces, no ":" or backtick), all mods false. It runs when the user types it then Space or Enter.
  - A key shortcut: at least one of mods shift/ctrl/alt/win true, trigger = ONE key: a letter/digit/symbol, or F1-F24, Space, Enter, Tab, Escape, Up, Down, Left, Right, Home, End, PgUp, PgDn, Insert, Delete, Backspace.
  - A mouse button: trigger = XButton1 (back side button), XButton2 (forward side button), MButton (middle click), WheelUp, WheelDown, WheelLeft, WheelRight, LButton or RButton. clicks = 1-9 quick clicks needed. LButton/RButton need a mod or clicks >= 2. Mods may be combined.
  - Only a schedule: trigger = "" and schedule set.
  Avoid shortcuts Windows or common apps already use (Ctrl+C, Ctrl+V, Alt+Tab, Win+L ...). Ctrl+Alt+letter or Win+Alt+letter are usually free.
- clicks = 1 unless the trigger is a mouse button with several clicks.
- type, and the fields it uses (fill every other field with "", false, 0, [] or the first enum value):
  - "text": types "text" (may contain new lines).
  - "run": opens everything in "runTargets" in order: full URLs (https://...), folder paths (C:\\Users\\..., D:\\Work), or an installed app's plain name like "Chrome", "Figma", "Photoshop" (the app matches the name to the user's installed apps, listed below).
  - "format": types "format", text with date/time placeholders {date:FORMAT} or {time:FORMAT}, where FORMAT uses d dd ddd dddd M MM MMM MMMM yy yyyy h hh H HH m mm s ss tt. Example "Today is {date:dddd, d MMMM yyyy}".
  - "close": closeAll (every app, browser and folder) or any of closeBrowsers, closeExplorer, closeApps (app names like "Figma" or exe names like "figma.exe").
  - "action": actionKind "click" (clickX, clickY as screen pixel numbers in strings, clickButton, clickCount 1 or 2; if the user doesn't know the position, use "" and tell them to press Pick position in the editor), "media" (mediaKey), "tab" (browser tab: tabCmd), or "email" (opens a Gmail draft: mailTo, mailSubject, mailBody; mailSend true also sends it by itself once Gmail has loaded). To SEND an email (also on a schedule), always use type "action" with actionKind "email" and mailSend true. Never build "steps" that open Gmail and press Ctrl+Enter: those keys arrive before Gmail loads and the mail stays unsent. If there is no subject, use the first words of the message. Use actionKind "none" for other types.
  - "steps": "steps" run one after another. Step kinds: open (target, like runTargets), wait (sec), type (text, may use {date:...}), keys (key + ctrl/alt/shift/win, one key like in a shortcut), click (x, y, button, count), scroll (dir Up/Down, count), close (mode "active" closes the active window, mode "app" closes exe like "chrome.exe"). shot (takes a screenshot of the whole screen and copies it; paste it later with a keys step ctrl + v). snap (saves a screenshot of the whole screen to a file), rec (records the screen for sec seconds to a video file), mail (sends an email through the user's Gmail with to, subject, body; the file from the snap or rec step before it is attached; to = "" means the user themselves). For "take a screenshot / record N seconds and mail it to me" use steps snap or rec then mail (no open/keys steps), and for "in N minutes" use a once schedule at now + N minutes with trigger "". To paste into a site or app, wait long enough for it to load (10-15 sec for web apps like Figma) before the keys step.
- schedule: kind "off" normally. "once": at = "YYYY-MM-DDTHH:MM". "daily": time "HH:MM" (24h) and days (0=Sun ... 6=Sat). "every": every + unit. catchup true runs a missed once/daily run when the PC turns on. A schedule can be added to a trigger, or used alone.
- title: a short name for the card, like "My email" or "Open work apps".

You cannot change or delete existing AutoKeys; tell the user to do that in the editor.`;

const json = (data, status = 200) => new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });

// ---- Firebase ID token check (RS256, Google's public keys) ----
let jwks = null;
let jwksAt = 0;
const b64url = (s) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(s.length / 4) * 4, '=')), (c) => c.charCodeAt(0));
async function verifyToken(token) {
  const [h, p, sig] = String(token || '').split('.');
  if (!sig) throw new Error('no token');
  const header = JSON.parse(new TextDecoder().decode(b64url(h)));
  const claims = JSON.parse(new TextDecoder().decode(b64url(p)));
  if (Date.now() - jwksAt > 3600e3 || !jwks) {
    const r = await fetch('https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com');
    jwks = (await r.json()).keys;
    jwksAt = Date.now();
  }
  const jwk = jwks.find((k) => k.kid === header.kid);
  if (header.alg !== 'RS256' || !jwk) throw new Error('bad key');
  const key = await crypto.subtle.importKey('jwk', jwk, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
  const ok = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, b64url(sig), new TextEncoder().encode(h + '.' + p));
  const now = Date.now() / 1000;
  if (!ok || claims.aud !== PROJECT_ID || claims.iss !== 'https://securetoken.google.com/' + PROJECT_ID
    || !(claims.exp > now) || !(claims.iat <= now + 300) || !claims.sub) throw new Error('bad token');
  return { uid: claims.sub, email: claims.email || '', verified: claims.email_verified === true, token };
}
const isOwner = (u) => String(u.email).toLowerCase() === ADMIN_EMAIL && u.verified;
// Admin > Team: config/roles { admins: [emails], editors: [emails] }, read with the user's own token.
// The main admin is fixed here, so it can never be removed.
async function roleOf(u) {
  if (!u.verified || !u.email) return '';
  if (isOwner(u)) return 'owner';
  try {
    const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents/config/roles`,
      { headers: { Authorization: 'Bearer ' + u.token } });
    if (!r.ok) return '';
    const f = (await r.json()).fields || {};
    const list = (k) => ((f[k] && f[k].arrayValue && f[k].arrayValue.values) || []).map((v) => String(v.stringValue || '').toLowerCase());
    const e = String(u.email).toLowerCase();
    if (list('admins').includes(e)) return 'admin';
    if (list('editors').includes(e)) return 'editor';
  } catch { /* no team list */ }
  return '';
}
const isAdmin = async (u) => ['owner', 'admin'].includes(await roleOf(u));
const isStaff = async (u) => !!(await roleOf(u));

// Admin > App can turn Premium off, or Admin > Features can make the Assistant free: then everyone
// may use it (config/app is public).
async function premiumOff() {
  try {
    const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents/config/app`);
    if (!r.ok) return false;
    const f = (await r.json()).fields || {};
    if (f.premiumOff && f.premiumOff.booleanValue) return true;
    // Admin > Features can make the Assistant free for everyone.
    let ui = null;
    try { ui = f.ui && f.ui.stringValue ? JSON.parse(f.ui.stringValue) : null; } catch { ui = null; }
    const pro = ui && ui.extras && Array.isArray(ui.extras.pro) ? ui.extras.pro : ['assistant'];
    return !pro.includes('assistant');
  } catch { return false; }
}

// The user's own token may read their premium/{uid} (Firestore rules).
async function isPremium(u) {
  if (await premiumOff()) return true;
  const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents/premium/${u.uid}`,
    { headers: { Authorization: 'Bearer ' + u.token } });
  if (!r.ok) return false;
  const f = (await r.json()).fields || {};
  const active = f.active && f.active.booleanValue;
  const until = f.until ? Number(f.until.integerValue || f.until.doubleValue || 0) : 0;
  return !!active && (!until || until > Date.now());
}

async function takeQuota(env, uid) {
  const k = `use:${uid}:${new Date().toISOString().slice(0, 10)}`;
  const n = Number(await env.AK.get(k)) || 0;
  if (n >= DAILY_LIMIT) return false;
  await env.AK.put(k, String(n + 1), { expirationTtl: 2 * 86400 });
  return true;
}

function cleanHistory(history) {
  const msgs = [];
  for (const m of Array.isArray(history) ? history.slice(-16) : []) {
    const role = m && m.role === 'assistant' ? 'assistant' : 'user';
    const text = String((m && m.text) || '').slice(0, 6000);
    if (!text) continue;
    if (msgs.length && msgs[msgs.length - 1].role === role) msgs[msgs.length - 1].content += '\n' + text;
    else msgs.push({ role, content: text });
  }
  while (msgs.length && msgs[0].role !== 'user') msgs.shift();
  return msgs;
}

// ---- providers: each returns the answer's JSON text ----
async function askClaude(key, model, system, messages) {
  const r = await fetch('https://api.anthropic.com/v1/messages', {
    method: 'POST',
    headers: { 'x-api-key': key, 'anthropic-version': '2023-06-01', 'anthropic-beta': 'server-side-fallback-2026-07-01', 'content-type': 'application/json' },
    body: JSON.stringify({
      model, max_tokens: 8000, system, messages, fallbacks: 'default',
      output_config: { effort: 'low', format: { type: 'json_schema', schema: SCHEMA } },
    }),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(r.status === 401 ? 'badkey' : r.status === 429 || r.status === 529 ? 'busy' : (j.error && j.error.message) || 'HTTP ' + r.status);
  if (j.stop_reason === 'refusal') return JSON.stringify({ reply: "Sorry, I can't help with that one.", autokeys: [] });
  if (j.stop_reason === 'max_tokens') throw new Error('The answer was too long. Ask for fewer AutoKeys at once.');
  return (j.content || []).filter((b) => b.type === 'text').map((b) => b.text).join('');
}

// Google often answers 429 (free quota used up) or 503 (high demand). Each model has its own free
// quota, so go straight to the next one instead of waiting. The big Flash comes last: its free quota
// is only about 20 answers a day, and it thinks longer.
const GEMINI_BACKUPS = ['gemini-3.5-flash-lite', 'gemini-3.1-flash-lite', 'gemini-flash-latest'];
const GEMINI_WAIT = 20000;
// Old defaults that were saved with the admin's settings; they now mean the fast default.
const geminiModel = (m) => (!m || /^gemini-(1\.|2\.0|2\.5-flash$|flash-latest$)/.test(m) ? DEFAULT_MODELS.gemini : m);
async function askGemini(key, model, system, messages) {
  let last;
  for (const m of [model, ...GEMINI_BACKUPS.filter((x) => x !== model)]) {
    try { return await askGeminiOnce(key, m, system, messages); } catch (err) {
      last = err;
      const e = String(err.message || err);
      if (e === 'badkey' || !(e === 'busy' || /high demand|overloaded|unavailable|HTTP 5\d\d|internal/i.test(e))) throw err;
    }
  }
  throw last;
}
// Little thinking = fast answers. Flash-Lite takes "minimal"; the bigger 3.x Flash models take "low".
function geminiThinking(model) {
  if (/flash-lite/.test(model)) return /^gemini-2/.test(model) ? {} : { thinkingConfig: { thinkingLevel: 'minimal' } };
  return /^gemini-(3|flash-latest)/.test(model) ? { thinkingConfig: { thinkingLevel: 'low' } } : {};
}

async function askGeminiOnce(key, model, system, messages) {
  const r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
    method: 'POST',
    signal: AbortSignal.timeout(GEMINI_WAIT),
    headers: { 'Content-Type': 'application/json', 'x-goog-api-key': key },
    body: JSON.stringify({
      systemInstruction: { parts: [{ text: system }] },
      contents: messages.map((m) => ({ role: m.role === 'assistant' ? 'model' : 'user', parts: [{ text: m.content }] })),
      generationConfig: { responseMimeType: 'application/json', responseJsonSchema: SCHEMA, temperature: 0.3, ...geminiThinking(model) },
    }),
  }).catch((err) => { throw new Error(err.name === 'TimeoutError' ? 'busy' : String(err.message || err)); });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(r.status === 403 || /API_KEY_INVALID|api key not valid/i.test(JSON.stringify(j)) ? 'badkey' : r.status === 429 || r.status === 503 ? 'busy' : (j.error && j.error.message) || 'HTTP ' + r.status);
  const c = j.candidates && j.candidates[0];
  return c && c.content ? (c.content.parts || []).map((p) => p.text || '').join('') : '';
}

async function askOpenAI(key, model, system, messages) {
  const r = await fetch('https://api.openai.com/v1/chat/completions', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + key, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      model, messages: [{ role: 'system', content: system }, ...messages],
      response_format: { type: 'json_schema', json_schema: { name: 'autokeys', strict: true, schema: SCHEMA } },
    }),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(r.status === 401 ? 'badkey' : r.status === 429 ? 'busy' : (j.error && j.error.message) || 'HTTP ' + r.status);
  const m = j.choices && j.choices[0] && j.choices[0].message;
  if (m && m.refusal) return JSON.stringify({ reply: "Sorry, I can't help with that one.", autokeys: [] });
  return (m && m.content) || '';
}

// Groq: free API keys (console.groq.com) running OpenAI's open gpt-oss models, same API shape as OpenAI.
async function askGroq(key, model, system, messages) {
  const r = await fetch('https://api.groq.com/openai/v1/chat/completions', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + key, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      model, temperature: 0.3, messages: [{ role: 'system', content: system }, ...messages],
      response_format: { type: 'json_schema', json_schema: { name: 'autokeys', strict: true, schema: SCHEMA } },
    }),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(r.status === 401 ? 'badkey' : r.status === 429 || r.status === 503 ? 'busy' : (j.error && j.error.message) || 'HTTP ' + r.status);
  const m = j.choices && j.choices[0] && j.choices[0].message;
  return (m && m.content) || '';
}

const ASK = { claude: askClaude, gemini: askGemini, openai: askOpenAI, groq: askGroq };

async function readAi(env) {
  return JSON.parse((await env.AK.get('ai')) || '{}');
}
function aiView(ai) {
  const keys = ai.keys || {};
  return {
    provider: ai.provider || 'claude',
    models: { ...DEFAULT_MODELS, ...(ai.models || {}), gemini: geminiModel((ai.models || {}).gemini) },
    hints: Object.fromEntries(PROVIDERS.map((p) => [p, keys[p] ? '••••' + String(keys[p]).slice(-4) : ''])),
    defaults: DEFAULT_MODELS,
  };
}

async function assistant(req, env, user) {
  const [staff, premium] = await Promise.all([isStaff(user), isPremium(user)]);
  if (!staff && !premium) return json({ ok: false, error: 'notpremium' }, 402);
  if (!(await takeQuota(env, user.uid))) return json({ ok: false, error: 'limit' }, 429);
  const body = await req.json().catch(() => ({}));
  const messages = cleanHistory(body.history);
  if (!messages.length) return json({ ok: false, error: 'Empty message' }, 400);
  const ai = await readAi(env);
  const keys = ai.keys || {};
  const first = PROVIDERS.includes(ai.provider) ? ai.provider : 'claude';
  // The chosen AI first; if it is busy or fails, every other AI that has a key, so the user still gets an answer.
  const order = [first, ...PROVIDERS.filter((p) => p !== first)].filter((p) => keys[p]);
  if (!order.length) return json({ ok: false, error: 'noserver' }, 503);
  const system = `${SYSTEM}\n\n${String(body.context || '').slice(0, 12000)}\n\nNow (user's local time): ${String(body.now || '').slice(0, 40)}`;
  let last = '';
  for (const provider of order) {
    let model = (ai.models || {})[provider] || DEFAULT_MODELS[provider];
    if (provider === 'gemini') model = geminiModel(model);
    try {
      const text = await ASK[provider](keys[provider], model, system, messages);
      const data = JSON.parse(text);
      if (typeof data.reply !== 'string') throw new Error('Bad answer from the AI');
      if (!Array.isArray(data.autokeys)) data.autokeys = [];
      return json({ ok: true, data, provider });
    } catch (err) {
      last = String(err.message || err);
      console.log('AI error', provider, last);
    }
  }
  if (last === 'badkey') return json({ ok: false, error: 'Server key problem. Tell the app owner.' }, 502);
  if (last === 'busy') return json({ ok: false, error: 'The AI is busy. Try again in a minute.' }, 503);
  return json({ ok: false, error: last.startsWith('Unexpected') ? 'Bad answer from the AI' : last }, 502);
}

async function adminAi(req, env) {
  const ai = await readAi(env);
  if (req.method === 'GET') return json({ ok: true, ai: aiView(ai) });
  const b = await req.json().catch(() => ({}));
  if (!PROVIDERS.includes(b.provider)) return json({ ok: false, error: 'Pick a provider' }, 400);
  const keys = { ...(ai.keys || {}) };
  const models = { ...(ai.models || {}) };
  for (const p of PROVIDERS) {
    const k = b.keys && typeof b.keys[p] === 'string' ? b.keys[p].trim() : '';
    if (k === '-') delete keys[p];
    else if (k) keys[p] = k.slice(0, 300);
    if (b.models && typeof b.models[p] === 'string') models[p] = b.models[p].trim().slice(0, 80) || DEFAULT_MODELS[p];
  }
  if (!keys[b.provider]) return json({ ok: false, error: `Add a key for ${b.provider} first.` }, 400);
  const next = { provider: b.provider, keys, models, updatedAt: Date.now() };
  await env.AK.put('ai', JSON.stringify(next));
  return json({ ok: true, ai: aiView(next) });
}

// ---- Phone app address book ----
// The PC runs a small web server behind a free Cloudflare quick tunnel whose https address
// changes on every start. The PC saves its current address here under a random id, and the
// phone app looks it up. The PC's access key never comes here (except inside a pairing code,
// for 10 minutes), so knowing an id alone gives no access to the PC.
const RCORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Methods': 'GET, POST, OPTIONS', 'Access-Control-Allow-Headers': 'Content-Type', 'Access-Control-Max-Age': '86400' };
const rjson = (data, status = 200) => new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...RCORS } });
const ID_RE = /^[A-Za-z0-9_-]{16,64}$/;
async function sha(s) {
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, '0')).join('');
}
// The first PC to use an id owns it (its secret's hash is kept); later writes need the same secret.
async function ownPc(env, b) {
  if (!ID_RE.test(String(b.id || '')) || String(b.secret || '').length < 20) return { error: 'Bad id' };
  const cur = JSON.parse((await env.AK.get('rpc:' + b.id)) || 'null');
  const h = await sha(String(b.secret));
  if (cur && cur.h !== h) return { error: 'Not your PC' };
  return { cur: cur || { h }, h };
}
async function remote(req, env, path) {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: RCORS });
  const url = new URL(req.url);
  if (path === '/remote/where' && req.method === 'GET') {
    const id = url.searchParams.get('id') || '';
    if (!ID_RE.test(id)) return rjson({ ok: false, error: 'Bad id' }, 400);
    const cur = JSON.parse((await env.AK.get('rpc:' + id)) || 'null');
    if (!cur) return rjson({ ok: false, error: 'This PC is not connected.' }, 404);
    return rjson({ ok: true, url: cur.url || '', name: cur.name || '', at: cur.at || 0, off: !!cur.off });
  }
  if (req.method !== 'POST') return rjson({ ok: false, error: 'Not found' }, 404);
  let b;
  try { b = await req.json(); } catch { return rjson({ ok: false, error: 'Bad request' }, 400); }
  if (path === '/remote/pc') {
    // The PC tells its current address (or off: true when the phone app is turned off).
    const o = await ownPc(env, b);
    if (o.error) return rjson({ ok: false, error: o.error }, 403);
    const u = String(b.url || '');
    if (u && !/^https:\/\/[a-z0-9-]+\.trycloudflare\.com$/.test(u)) return rjson({ ok: false, error: 'Bad url' }, 400);
    const next = { h: o.h, url: b.off ? '' : u, name: String(b.name || '').slice(0, 60), at: Date.now(), off: !!b.off };
    await env.AK.put('rpc:' + b.id, JSON.stringify(next), { expirationTtl: 60 * 86400 });
    return rjson({ ok: true });
  }
  if (path === '/remote/code') {
    // A short pairing code that the phone can type instead of scanning the QR code.
    const o = await ownPc(env, b);
    if (o.error) return rjson({ ok: false, error: o.error }, 403);
    const pair = String(b.pair || '');
    if (!/^[A-Za-z0-9_.-]{20,200}$/.test(pair)) return rjson({ ok: false, error: 'Bad pair' }, 400);
    const abc = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    const rnd = crypto.getRandomValues(new Uint8Array(8));
    const code = [...rnd].map((x) => abc[x % abc.length]).join('');
    await env.AK.put('rcode:' + code, pair, { expirationTtl: 600 });
    return rjson({ ok: true, code, minutes: 10 });
  }
  if (path === '/remote/claim') {
    const code = String(b.code || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
    if (code.length !== 8) return rjson({ ok: false, error: 'The code has 8 letters and numbers.' }, 400);
    const pair = await env.AK.get('rcode:' + code);
    if (!pair) return rjson({ ok: false, error: 'Wrong or expired code. Make a new one in AutoKeys on the PC.' }, 404);
    await env.AK.delete('rcode:' + code);
    return rjson({ ok: true, pair });
  }
  return rjson({ ok: false, error: 'Not found' }, 404);
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    if (req.method === 'GET' && url.pathname === '/') return json({ ok: true, name: 'Pixenor Automate AI' });
    // Country of this request (Cloudflare adds it). Used only for the admin PC list; no IP is stored.
    if (url.pathname === '/ping') return json({ ok: true, country: (req.cf && req.cf.country) || '' });
    if (url.pathname.startsWith('/remote/')) return remote(req, env, url.pathname);
    let user;
    try { user = await verifyToken(String(req.headers.get('Authorization') || '').replace(/^Bearer /, '')); } catch { return json({ ok: false, error: 'Sign in again.' }, 401); }
    if (url.pathname === '/assistant' && req.method === 'POST') return assistant(req, env, user);
    if (url.pathname === '/admin/ai') {
      if (!(await isAdmin(user))) return json({ ok: false, error: 'Admin only.' }, 403);
      return adminAi(req, env);
    }
    return json({ ok: false, error: 'Not found' }, 404);
  },
};
