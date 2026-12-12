// What the Brief page does when a decision does not go straight: SCO refuses it (409), analyses the issue again,
// somebody else decides or resets the shared demo, the network fails. The page runs in Chromium against a small fake
// API (no IRIS), so every case happens on demand. The answers in fixtures/ are the five GETs of the real API right
// after Reset demo (Monday 07:30).
//
//   npm install --no-save playwright && npx playwright install chromium
//   node tests/page/decisions.mjs [path of another index.html]
//
// PLAYWRIGHT_FROM = a file of another folder with playwright installed, instead of the first line.
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const { chromium } = createRequire(process.env.PLAYWRIGHT_FROM ? path.resolve(process.env.PLAYWRIGHT_FROM) : import.meta.url)('playwright');
const HTML = fs.readFileSync(process.argv[2] || path.join(HERE, '..', '..', 'webgateway', 'brief', 'index.html'), 'utf8');
const fixture = name => JSON.parse(fs.readFileSync(path.join(HERE, 'fixtures', name + '.json'), 'utf8'));
const SPEED = 20; // the page's timers run 20 times faster: 3 s between two reads become 150 ms
const LOT = 'LotsAtRiskToday', SHORT = 'ShortageToday', DOCK = 'DockCheckInToday';

let failed = 0;
function ok(what, got, expected = true) {
  const pass = JSON.stringify(got) === JSON.stringify(expected);
  console.log((pass ? 'PASS ' : 'FAIL ') + what + (pass ? '' : ': got ' + JSON.stringify(got) + ', expected ' + JSON.stringify(expected)));
  if (!pass) failed++;
}

// The fake API: its data, the POSTs it received, and two hooks (the answer to a decision, what changes before the
// n-th read of /brief after it).
function server() {
  const srv = {
    brief: fixture('brief'), baskets: fixture('baskets'), humidity: fixture('humidity'), picklist: fixture('picklist'), lots: fixture('lots-next'),
    posts: [], reads: 0, onDecide: () => [202, {}], onRead: () => {}, demo: true, delay: null,
    card: kpi => srv.brief.decisions.find(c => c.kpi === kpi),
    close(kpi, option) { Object.assign(srv.card(kpi), option ? { status: 'closed', resolutionType: 'bpl', analysisStatus: 'completed', actionTaken: String(option) } : { status: 'closed', resolutionType: 'noLongerValid' }); },
    analyse(kpi) { Object.assign(srv.card(kpi), { status: 'open', analysisStatus: 'in progress' }); },
    wait(kpi) { Object.assign(srv.card(kpi), { status: 'workflow', analysisStatus: 'workflow' }); },
    apply(kpi) { srv.card(kpi).status = 'workflow action triggered'; },
    // Somebody else clicked Reset demo: the same four issues with new ids.
    reset() { srv.brief = fixture('brief'); for (const c of srv.brief.decisions) c.issueId = 'NEW-' + c.issueId; },
    truckReceived() {
      const c = srv.baskets.components.find(c => c.id === 'PART001'); Object.assign(c, { free: 510, onHand: 510, short: false });
      Object.assign(srv.baskets.totals, { shortUnits: 0, shortLines: 0, readyUnits: 202, short: [] });
      for (const b of srv.baskets.baskets) if (b.status === 'short') Object.assign(b, { status: 'ready', short: [] });
    },
  };
  return srv;
}
async function route(srv, r) {
  const req = r.request(), p = new URL(req.url()).pathname;
  const json = (body, status = 200) => r.fulfill({ status, contentType: 'application/json', body: JSON.stringify(body) });
  if (p === '/brief/index.html') return r.fulfill({ contentType: 'text/html', body: HTML });
  if (p === '/brief/demo.json') return srv.demo ? json({ user: 'sam', password: 'test' }) : r.fulfill({ status: 404, body: '' });
  const api = p.replace('/api/basketloop/v1', '');
  if (req.method() === 'POST' && api.startsWith('/decisions/')) {
    const issueId = decodeURIComponent(api.slice(11)), option = JSON.parse(req.postData()).option;
    srv.posts.push(srv.brief.decisions.find(c => c.issueId === issueId)?.kpi + ' ' + option); srv.reads = 0;
    const answer = await srv.onDecide(issueId, option);
    return answer === 'abort' ? r.abort('connectionreset') : json(answer[1], answer[0]);
  }
  if (api === '/brief') { srv.reads++; await srv.onRead(srv.reads); const body = structuredClone(srv.brief); if (srv.delay) await srv.delay(); return json(body); }
  if (api === '/baskets') return json(srv.baskets);
  if (api === '/humidity') return json(srv.humidity);
  if (api === '/picklist') return json(srv.picklist);
  if (api === '/lots/next') return json(srv.lots);
  return r.fulfill({ status: 404, body: '' });
}

const browser = await chromium.launch();
const only = process.env.ONLY;
async function scenario(title, run) {
  if (only && !title.includes(only)) return;
  console.log('== ' + title);
  const srv = server(), context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
  const page = await context.newPage(), toasts = [], errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.exposeFunction('sawToast', t => { toasts.push(t); });
  await page.addInitScript(speed => {
    const st = window.setTimeout, si = window.setInterval;
    window.setTimeout = (f, ms, ...a) => st(f, (ms || 0) / speed, ...a); window.setInterval = (f, ms, ...a) => si(f, (ms || 0) / speed, ...a);
    const now = Date.now.bind(Date), t0 = now(); Date.now = () => t0 + (now() - t0) * speed;
    addEventListener('DOMContentLoaded', () => new MutationObserver(() => window.sawToast(document.getElementById('toast').textContent)).observe(document.getElementById('toast'), { childList: true }));
  }, SPEED);
  await page.route('**/*', r => route(srv, r));
  await page.goto('http://brief.test/brief/index.html');
  if (srv.demo) await page.locator('#demoLogin').click();
  await page.locator('#headline', { hasText: '4 decisions wait' }).waitFor();
  const titleOf = Object.fromEntries(srv.brief.decisions.map(c => [c.kpi, c.title]));
  const t = {
    srv, page, toasts, card: kpi => page.locator('.card', { has: page.locator('h3', { hasText: titleOf[kpi] }) }),
    button: (kpi, text) => kpi === SHORT ? t.card(kpi).locator('button', { hasText: 'Choose ' + text }) : t.card(kpi).locator('.option', { hasText: text }).locator('button'),
    status: kpi => t.card(kpi).locator('.status').innerText(),
    enabled: () => page.locator('#cards button:not([disabled])').count(),
    // Waits up to 8 s of real time (160 s for the page).
    until: async f => { for (let i = 0; i < 160; i++) { if (await f()) return true; await new Promise(r => setTimeout(r, 50)); } return false; },
    said: text => toasts.some(x => x.includes(text)),
    pause: ms => new Promise(r => setTimeout(r, ms)),
  };
  try { await run(t); } catch (e) { ok(title + ' runs', e.message.split('\n')[0], 'no error'); }
  ok('no script error', errors, []);
  await context.close();
}

// The tab icon is inside the page (a data URI): one character wrong and the browser shows no icon, with no error.
if (!only) {
  const page = await browser.newPage();
  await page.setContent(HTML.match(/<link rel="icon"[^>]*>/)?.[0] || '');
  ok('the tab icon draws', await page.evaluate(() => new Promise(done => {
    const i = new Image(); i.onload = () => done(i.naturalWidth > 0); i.onerror = () => done(false);
    i.src = document.querySelector('link[rel=icon]')?.href || 'data:,';
  })));
  await page.close();
}

const GONE = 'demo has changed. The latest decisions are now on screen.', READY = 'The options are ready. Review the latest numbers before choosing.';
const UNKNOWN = 'The outcome is still unknown. Refresh the page to check the latest decision.';
const COVERED = 'The delivery covers demand. SCO closed the shortage automatically.';

await scenario('accepted', async ({ srv, button, status, until, said, pause, enabled }) => {
  srv.onDecide = () => { srv.apply(SHORT); return [202, {}]; };
  srv.onRead = n => { if (n === 3) { srv.close(SHORT, 2); } };
  await button(SHORT, 'B').dblclick();
  ok('the other options wait', await enabled(), 0);
  ok('closed', await until(async () => (await status(SHORT)).startsWith('Decided: B')));
  ok('one POST for a double click', srv.posts, [SHORT + ' 2']);
  ok('says done', await until(() => said('Done: B')));
  await pause(300);
  ok('the other cards are free again', await enabled() > 0);
});

await scenario('refused while SCO analyses the issue again', async ({ srv, button, status, until, said, pause, enabled, card }) => {
  srv.onDecide = () => { srv.analyse(SHORT); return [409, { error: 'Issue is not in workflow stage' }]; };
  srv.onRead = n => { if (n === 8) { srv.wait(SHORT); srv.card(SHORT).scenario.options[1].christmasBaskets = 41; } };
  await button(SHORT, 'C').click();
  ok('says SCO is updating the decision', await until(async () => (await status(SHORT)).startsWith('SCO is updating this decision after the last change.')));
  ok('no button while SCO analyses', await enabled(), 0);
  ok('no spinner on the refused choice', await card(SHORT).locator('.btn-spin').count(), 0);
  ok('options back', await until(() => said(READY)));
  ok('with the new numbers', await card(SHORT).locator('td.num', { hasText: /^41$/ }).count(), 1);
  ok('the choice was not sent again', srv.posts, [SHORT + ' 3']);
  ok('no false success', said('Done'), false);
  ok('waiting for Sam', await status(SHORT), 'Waiting for Sam');
  srv.onDecide = () => { srv.apply(SHORT); return [202, {}]; }; srv.onRead = n => { if (n === 2) srv.close(SHORT, 3); };
  await button(SHORT, 'C').click();
  ok('a new click decides', await until(async () => (await status(SHORT)).startsWith('Decided: C')));
  ok('two clicks, two POSTs', srv.posts.length, 2);
});

await scenario('refused, still waiting for Sam', async ({ srv, button, status, until, said, enabled }) => {
  srv.onDecide = () => [409, { error: 'Option not valid' }];
  await button(SHORT, 'A').click();
  ok('says why', await until(() => said('Option not valid')));
  ok('waiting for Sam', await status(SHORT), 'Waiting for Sam');
  ok('can choose again', await until(async () => await enabled() > 0));
  ok('one POST', srv.posts.length, 1);
});

await scenario('decided by somebody else first', async ({ srv, button, status, until, said, toasts }) => {
  srv.onDecide = () => { srv.close(SHORT, 1); return [409, { error: 'Issue is not in workflow stage' }]; };
  await button(SHORT, 'B').click();
  ok("shows the other user's choice", await until(async () => (await status(SHORT)).startsWith('Decided: A')));
  await until(() => toasts.length > 0);
  ok('no false success', said('Done'), false);
});

await scenario('reset by somebody else before the choice', async ({ srv, button, status, until, said }) => {
  srv.onDecide = () => { srv.reset(); return [409, { error: 'Issue not found' }]; };
  await button(SHORT, 'B').click();
  ok('says the demo has changed', await until(() => said(GONE)));
  ok('no false success', said('Done'), false);
  ok('the new issue waits for Sam', await status(SHORT), 'Waiting for Sam');
});

await scenario('reset by somebody else while SCO applies the choice', async ({ srv, button, status, until, said }) => {
  srv.onDecide = () => { srv.apply(SHORT); return [202, {}]; };
  srv.onRead = n => { if (n === 3) srv.reset(); };
  await button(SHORT, 'B').click();
  ok('says the demo has changed', await until(() => said(GONE)));
  ok('no false success', said('Done'), false);
  ok('the new issue waits for Sam', await status(SHORT), 'Waiting for Sam');
});

await scenario('closed by SCO before the choice was applied', async ({ srv, button, status, until, said, toasts }) => {
  srv.onDecide = () => { srv.apply(SHORT); return [202, {}]; };
  srv.onRead = n => { if (n === 2) srv.close(SHORT); };
  await button(SHORT, 'B').click();
  ok('shown as closed by itself', await until(async () => (await status(SHORT)) === 'Closed by itself: no longer valid'));
  await until(() => toasts.length > 0);
  ok('no false success', said('Done'), false);
});

await scenario('network error, the choice arrived', async ({ srv, button, status, until, said }) => {
  srv.onDecide = () => { srv.apply(SHORT); return 'abort'; };
  srv.onRead = n => { if (n === 3) srv.close(SHORT, 2); };
  await button(SHORT, 'B').click();
  ok('success only once SCO shows it', await until(() => said('Done: B')));
  ok('decided', (await status(SHORT)).startsWith('Decided: B'));
  ok('one POST', srv.posts.length, 1);
});

await scenario('network error, the choice did not arrive', async ({ srv, button, status, until, said, enabled }) => {
  srv.onDecide = () => 'abort';
  await button(SHORT, 'B').click();
  ok('options back after some reads', await until(() => said(READY)));
  ok('more than one read before that', srv.reads >= 3);
  ok('no false success', said('Done'), false);
  ok('waiting for Sam', await status(SHORT), 'Waiting for Sam');
  ok('can choose again', await enabled() > 0);
});

await scenario('analysis longer than 90 s', async ({ srv, button, status, until, said, enabled, pause }) => {
  srv.onDecide = () => { srv.analyse(SHORT); return [409, { error: 'Issue is not in workflow stage' }]; };
  await button(SHORT, 'C').click();
  ok('says the outcome is unknown', await until(() => said(UNKNOWN)));
  ok('no false success', said('Done'), false);
  await pause(200);
  ok('the other issues can be decided', await enabled() > 0);
  srv.wait(SHORT);
  ok('the card comes back by itself', await until(async () => (await status(SHORT)) === 'Waiting for Sam'));
  ok('one POST', srv.posts.length, 1);
});

await scenario('session expired', async ({ srv, button, page, until, said, enabled }) => {
  srv.onDecide = () => [401, {}];
  await button(SHORT, 'B').click();
  ok('asks to sign in', await until(() => page.locator('#login').isVisible()));
  ok('no false success', said('Done'), false);
  await page.locator('#demoLogin').click();
  ok('back to the options', await until(async () => !(await page.locator('#login').isVisible()) && await enabled() > 0));
});

await scenario('truck confirmed, SCO closes the shortage some seconds later', async ({ srv, button, status, until, said, page }) => {
  srv.onDecide = () => { srv.apply(DOCK); return [202, {}]; };
  // As BasketLoop.BP.DockCheckInAnalysis does: the truck's issue closes first, the shortage at the end of the refresh.
  srv.onRead = n => { if (n === 2) { srv.close(DOCK, 1); srv.truckReceived(); } if (n === 6) srv.close(SHORT); };
  await button(DOCK, 'Confirm at the dock').click();
  ok('truck decided', await until(async () => (await status(DOCK)).startsWith('Decided: Confirm at the dock')));
  ok('the shortage closes on the page without a reload', await until(async () => (await status(SHORT)) === 'Closed by itself: no longer valid'));
  ok('says why', await until(() => said(COVERED)));
  ok('headline without the shortage', (await page.locator('#headline').innerText()).includes('every component they need is free in stock'));
  ok('nothing reserved, one POST', srv.posts, [DOCK + ' 1']);
});

await scenario('truck confirmed, both closed in the same read', async ({ srv, button, status, until, said }) => {
  srv.onDecide = () => { srv.apply(DOCK); return [202, {}]; };
  srv.onRead = n => { if (n === 2) { srv.close(DOCK, 1); srv.truckReceived(); srv.close(SHORT); } };
  await button(DOCK, 'Confirm at the dock').click();
  ok('says done and why', await until(() => said('Done: Confirm at the dock. ' + COVERED)));
  ok('closed by itself', await status(SHORT), 'Closed by itself: no longer valid');
});

await scenario('a slow read from before the decision', async ({ srv, page, card, button, status, until, pause }) => {
  // One card is being analysed, so the page polls; that read is slow and answers with the state before the choice.
  srv.analyse(LOT); await page.reload();
  await page.locator('#headline', { hasText: '3 decisions wait' }).waitFor();
  let free; const gate = new Promise(r => free = r); let held = 0;
  srv.card(LOT).rootCause = 'old read';
  srv.delay = () => { if (held++) return null; return gate; };
  await until(() => held > 0);
  srv.onDecide = () => { srv.close(SHORT, 2); srv.card(LOT).rootCause = 'new read'; return [202, {}]; };
  await button(SHORT, 'B').click();
  ok('decided', await until(async () => (await status(SHORT)).startsWith('Decided: B')));
  // Every text the card shows from now on (the page would correct itself some seconds later).
  await card(SHORT).evaluate(() => { window.seen = []; new MutationObserver(() => window.seen.push(document.getElementById('cards').textContent.includes('old read'))).observe(document.getElementById('cards'), { childList: true, subtree: true }); });
  free(); await pause(600);
  ok('the old read never comes back on the page', (await page.evaluate(() => window.seen)).includes(true), false);
  ok('still decided', (await status(SHORT)).startsWith('Decided: B'));
});

await scenario('guide', async ({ srv, page, button, status, until }) => {
  const guide = page.locator('details.guide');
  ok('question, guide closed', await guide.locator('summary').innerText(), '39 or 43 baskets? Check the truck before you choose.');
  ok('four steps with the numbers of the page', await guide.locator('li').allTextContents(), [
    'Find the Candy Canes shortage. Sam has 70 units for 75 baskets that need 133 in total.',
    'Compare A and B without choosing either. A reserves 39 baskets in requested ship date order. B reserves 43 and adds $292.21 in margin, but leaves 2 more already-late baskets waiting.',
    'Suppose truck d9882c88 is at the dock. On the truck card, click Choose next to Confirm at the dock.',
    'Watch the shortage card. The truck adds 440 Candy Canes, bringing the total to 510. SCO closes the shortage automatically.']);
  srv.onDecide = () => { srv.close(SHORT, 2); return [202, {}]; };
  await button(SHORT, 'B').click();
  await until(async () => (await status(SHORT)).startsWith('Decided: B'));
  ok('after a decision: how to read the shift', await until(async () => (await guide.locator('summary').innerText()) === 'How to read the current shift'));
  ok('and that the demo is shared', await page.locator('#guideBody').textContent(), "This demo is shared. Check the open decisions and the pick list to see what's changed. Reset demo restarts Monday morning for everyone.");
});

await browser.close();
console.log(failed ? `PAGE TEST FAILED (${failed})` : 'PAGE TEST PASSED');
process.exit(failed ? 1 : 0);
