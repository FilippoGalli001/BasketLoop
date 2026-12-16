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
const LOT = 'LotsAtRiskToday', SHORT = 'ShortageToday', DOCK = 'DockCheckInToday', HUM = 'HumidityRiskNext72h';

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
    log: [], basketsFail: false,
    card: kpi => srv.brief.decisions.find(c => c.kpi === kpi),
    comp: id => srv.baskets.components.find(c => c.id === id),
    // A decision reserved these baskets (as GET /baskets answers after it): due goes down, reserved up.
    reserve(byBasket) {
      const t = srv.baskets.totals;
      for (const [id, n] of Object.entries(byBasket)) {
        const b = srv.baskets.baskets.find(b => b.id === id);
        b.dueUnits -= n; b.dueLines -= n; b.reservedUnits += n; b.reservedLines += n;
        if (!b.dueUnits) b.status = 'nothing due';
        t.dueUnits -= n; t.dueLines -= n; t.reservedUnits += n; t.reservedLines += n;
        if (b.short.length) { t.shortUnits -= n; t.shortLines -= n; } else t.readyUnits -= n;
      }
    },
    // Reset demo, by this page or by somebody else: Monday 07:30 again, new issue ids.
    resetAll() { srv.reset(); srv.baskets = fixture('baskets'); srv.humidity = fixture('humidity'); srv.picklist = fixture('picklist'); },
    close(kpi, option) { Object.assign(srv.card(kpi), option ? { status: 'closed', resolutionType: 'bpl', analysisStatus: 'completed', actionTaken: String(option) } : { status: 'closed', resolutionType: 'noLongerValid' }); },
    analyse(kpi) { Object.assign(srv.card(kpi), { status: 'open', analysisStatus: 'in progress' }); },
    wait(kpi) { Object.assign(srv.card(kpi), { status: 'workflow', analysisStatus: 'workflow' }); },
    apply(kpi) { srv.card(kpi).status = 'workflow action triggered'; },
    // Somebody else clicked Reset demo: the same four issues with new ids.
    reset() { srv.brief = fixture('brief'); for (const c of srv.brief.decisions) c.issueId = 'NEW-' + c.issueId; },
    // What the real truck d9882c88 brings (local Docker run of 16/12): 440 Candy Canes, 370 Peppermint Bark, 60 pretzels.
    truckReceived() {
      const c = srv.baskets.components.find(c => c.id === 'PART001'); Object.assign(c, { free: 510, onHand: 510, short: false });
      for (const [id, units] of [['PART002', 370], ['PART015', 60]]) { const x = srv.comp(id); x.free += units; x.onHand += units; }
      Object.assign(srv.baskets.totals, { shortUnits: 0, shortLines: 0, readyUnits: 202, short: [] });
      for (const b of srv.baskets.baskets) if (b.status === 'short') Object.assign(b, { status: 'ready', short: [] });
    },
  };
  return srv;
}
async function route(srv, r) {
  const req = r.request(), p = new URL(req.url()).pathname;
  const json = (body, status = 200) => r.fulfill({ status, contentType: 'application/json', body: JSON.stringify(body) });
  // As the standard web gateway of an IPM install serves it (/csp/basketloop/index.html): ISO-8859-1, which wins over
  // the page's <meta charset>. Any byte above 127 in the page would show as "Â·" in every scenario.
  if (p === '/brief/index.html') return r.fulfill({ headers: { 'content-type': 'text/html; charset=ISO-8859-1' }, body: HTML });
  if (p === '/brief/demo.json') return srv.demo ? json({ user: 'sam', password: 'test' }) : r.fulfill({ status: 404, body: '' });
  const api = p.replace('/api/basketloop/v1', '');
  if (p.startsWith('/api/')) srv.log.push(req.method() + ' ' + api);
  if (req.method() === 'POST' && api === '/reset') { if (srv.resetGate) await srv.resetGate; srv.resetAll(); return json({}); }
  if (req.method() === 'POST' && api.startsWith('/decisions/')) {
    const issueId = decodeURIComponent(api.slice(11)), option = JSON.parse(req.postData()).option;
    srv.posts.push(srv.brief.decisions.find(c => c.issueId === issueId)?.kpi + ' ' + option); srv.reads = 0;
    const answer = await srv.onDecide(issueId, option);
    return answer === 'abort' ? r.abort('connectionreset') : json(answer[1], answer[0]);
  }
  if (api === '/brief') { srv.reads++; await srv.onRead(srv.reads); const body = structuredClone(srv.brief); if (srv.delay) await srv.delay(); return json(body); }
  if (api === '/baskets') return srv.basketsFail ? json({ error: 'busy' }, 503) : json(srv.baskets);
  if (api === '/humidity') return json(srv.humidity);
  if (api === '/picklist') return json(srv.picklist);
  if (api === '/lots/next') return json(srv.lots);
  return r.fulfill({ status: 404, body: '' });
}

const browser = await chromium.launch();
const only = process.env.ONLY;
// opts: viewport, reducedMotion, before (changes the data before the page opens).
async function scenario(title, run, opts = {}) {
  if (only && !title.includes(only)) return;
  console.log('== ' + title);
  const srv = server();
  if (opts.before) opts.before(srv);
  const context = await browser.newContext({ viewport: opts.viewport || { width: 1280, height: 900 }, reducedMotion: opts.reducedMotion || 'no-preference' });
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
  // Without demo.json (local Docker, IPM) the page offers only the form: what the sign-in box shows is kept for the test.
  let atLogin = null;
  if (srv.demo) await page.locator('#demoLogin').click();
  else {
    await page.waitForTimeout(300);
    atLogin = { demo: await page.locator('#demoLogin').isVisible(), or: await page.locator('#loginOr').isVisible(), form: await page.locator('#user').isVisible() };
    await page.locator('#user').fill('SuperUser'); await page.locator('#pass').fill('SYS');
    await page.locator('#loginForm button[type=submit]').click();
  }
  await page.locator('#headline', { hasText: '4 decisions are waiting' }).waitFor();
  const titleOf = Object.fromEntries(srv.brief.decisions.map(c => [c.kpi, c.title]));
  const t = {
    srv, page, toasts, atLogin, card: kpi => page.locator('.card', { has: page.locator('h3', { hasText: titleOf[kpi] }) }),
    button: (kpi, text) => kpi === SHORT ? t.card(kpi).locator('button', { hasText: 'Choose ' + text }) : t.card(kpi).locator('.option', { hasText: text }).locator('button'),
    status: kpi => t.card(kpi).locator('.status').innerText(),
    enabled: () => page.locator('#cards button:not([disabled])').count(),
    // Waits up to 8 s of real time (160 s for the page).
    until: async f => { for (let i = 0; i < 160; i++) { if (await f()) return true; await new Promise(r => setTimeout(r, 50)); } return false; },
    said: text => toasts.some(x => x.includes(text)),
    // The three numbers of the basket bar legend (ready, short, reserved) and the text of the shortage-truck link.
    legend: () => page.locator('#barLegend b').allTextContents(),
    link: () => page.locator('#link').innerText(),
    pause: ms => new Promise(r => setTimeout(r, ms)),
  };
  try { await run(t); } catch (e) { ok(title + ' runs', e.message.split('\n')[0], 'no error'); }
  ok('no script error', errors, []);
  await context.close();
}

// The tab icon is inside the page (a data URI): one character wrong and the browser shows no icon, with no error.
if (!only) {
  ok('the page is plain ASCII (entities in the HTML, \\u escapes in the script)', [...HTML].filter(c => c.charCodeAt(0) > 127).length, 0);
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
const AUTO = 'Closed automatically by SCO'; // the status of an issue SCO closed as no longer valid
const shiftTotal = t => t.readyUnits + t.shortUnits + t.reservedUnits; // the baskets of the shift, as the page counts them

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
  ok('the difference too', (await card(SHORT).locator('#delta span').allTextContents())[1], '2 more baskets.');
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
  ok('shown as closed by itself', await until(async () => (await status(SHORT)) === AUTO));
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
  ok('the shortage closes on the page without a reload', await until(async () => (await status(SHORT)) === AUTO));
  ok('says why', await until(() => said(COVERED)));
  const headline = await page.locator('#headline').innerText();
  ok('headline without the shortage', headline.includes('All ' + shiftTotal(srv.baskets.totals) + ' baskets due tonight have enough stock.') && !/short/.test(headline));
  ok('nothing reserved, one POST', srv.posts, [DOCK + ' 1']);
});

await scenario('truck confirmed, both closed in the same read', async ({ srv, button, status, until, said }) => {
  srv.onDecide = () => { srv.apply(DOCK); return [202, {}]; };
  srv.onRead = n => { if (n === 2) { srv.close(DOCK, 1); srv.truckReceived(); srv.close(SHORT); } };
  await button(DOCK, 'Confirm at the dock').click();
  ok('says done and why', await until(() => said('Done: Confirm at the dock. ' + COVERED)));
  ok('closed by itself', await status(SHORT), AUTO);
});

await scenario('a slow read from before the decision', async ({ srv, page, card, button, status, until, pause }) => {
  // One card is being analysed, so the page polls; that read is slow and answers with the state before the choice.
  srv.analyse(LOT); await page.reload();
  await page.locator('#headline', { hasText: '3 decisions are waiting' }).waitFor();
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

// ---- The redesigned page: the basket bar, the comparison, the link between the shortage and the truck ----------------

const PICKED = { referenceTime: '2026-12-14 07:30:00', count: 2, lots: [
  { lotId: '7c6c1fec-05e8-4c04-864c-c1be8d6d942e', componentName: 'Gingerbread Cookies (10 ct)', units: 93, lotAtRisk: true, pickBy: '2026-12-14 16:46:00', orderLines: 47, baskets: { PROD001: 24, PROD008: 23 }, decisions: [LOT] },
  { lotId: 'test-lot-0002', componentName: 'Shortbread Tin', units: 24, lotAtRisk: false, pickBy: '2026-12-14 23:59:00', orderLines: 24, baskets: { PROD001: 24 }, decisions: [LOT] }],
  lines: [{ pickBy: '2026-12-14 16:46:00', lotAtRisk: true, componentName: 'Gingerbread Cookies (10 ct)', lotId: '7c6c1fec-05e8-4c04-864c-c1be8d6d942e', quantity: 2, basketId: 'PROD001', salesOrderLineId: 'test-line-0001', decisionType: 'LotAtRisk', decisionId: 'set by picked()' },
    { pickBy: '2026-12-14 23:59:00', lotAtRisk: false, componentName: 'Shortbread Tin', lotId: 'test-lot-0002', quantity: 1, basketId: 'PROD001', salesOrderLineId: 'test-line-0001', decisionType: 'LotAtRisk', decisionId: 'set by picked()' }] };
// The pick list after a decision: each line names the decision that reserved it (BasketLoop.Reservations.ReserveLine).
const picked = (decisionType, decisionId) => Object.assign(structuredClone(PICKED), { lines: PICKED.lines.map(l => Object.assign({}, l, { decisionType, decisionId })) });
const n = v => Number(v).toLocaleString('en-US');
const dollars = v => '$' + Number(v).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const B_PLAN = { PROD002: 2, PROD004: 17, PROD007: 24 }, A_PLAN = { PROD002: 14, PROD004: 8, PROD007: 17 }; // scripts/reference_allocation.py, 14/12
const confirmTruck = button => button(DOCK, 'Confirm at the dock').click();
function truckThenShortage(srv, sameRead) {
  srv.onDecide = () => { srv.apply(DOCK); return [202, {}]; };
  srv.onRead = r => {
    if (r === 2) { srv.close(DOCK, 1); srv.card(DOCK).riskStatus = 'Resolved'; srv.truckReceived(); }
    if (r === (sameRead ? 2 : 5)) { srv.close(SHORT); srv.card(SHORT).riskStatus = 'Resolved'; }
  };
}

await scenario('basket bar at the start, one read of each resource', async ({ srv, page, legend, pause }) => {
  const t = srv.baskets.totals, total = shiftTotal(t), parts = [t.readyUnits, t.shortUnits, t.reservedUnits];
  ok('legend: ready, short, reserved', await legend(), parts.map(n));
  ok('the bar counts ready + short + reserved', await page.locator('#barTotal').innerText(), n(total) + ' due by tonight');
  ok('segments in proportion', await page.evaluate(() => [...document.querySelectorAll('#track .seg')].map(s => Number(s.style.flexGrow).toFixed(4))), parts.map(v => (v / total).toFixed(4)));
  ok('the bar in words', (await page.locator('#track').getAttribute('aria-label')).startsWith(n(total) + ' baskets due tonight: ' + n(t.readyUnits) + ' ready'));
  ok('one chip per basket, in order', await page.locator('#manifest .pchip').evaluateAll(els => els.map(e => e.dataset.id)), srv.baskets.baskets.map(b => b.id));
  ok('short baskets marked', await page.locator('#manifest .pchip[data-state="short"]').evaluateAll(els => els.map(e => e.dataset.id)), srv.baskets.baskets.filter(b => b.status === 'short').map(b => b.id));
  await pause(400);
  const gets = path => srv.log.filter(x => x === 'GET ' + path).length;
  ok('one read of each resource', ['/brief', '/baskets', '/humidity', '/picklist'].map(gets), [1, 1, 1, 1]);
  ok('nothing moves while idle', await page.evaluate(() => document.getAnimations().filter(a => a.playState === 'running').length), 0);
});

await scenario('Scenario Analysis options, the bars and the difference', async ({ srv, card }) => {
  const opts = srv.card(SHORT).scenario.options, cohort = srv.baskets.totals.shortUnits, rows = card(SHORT).locator('table.compare tbody tr');
  ok('one row per option', await rows.count(), opts.length);
  for (let i = 0; i < opts.length; i++) {
    const o = opts[i], L = String.fromCharCode(65 + i);
    ok('numbers of ' + L, await rows.nth(i).locator('td.num').allTextContents(), [n(o.christmasBaskets), dollars(o.christmasMargin), n(o.lateBasketsLeftOut)]);
    ok('baskets still waiting in ' + L, await rows.nth(i).locator('.obar-cap').innerText(), n(cohort - o.christmasBaskets) + ' of ' + n(cohort) + ' keep waiting');
    ok('button ' + L, await rows.nth(i).locator('button').innerText(), 'Choose ' + L);
  }
  ok('SCO recommends only where SCO says so', await rows.evaluateAll(rs => rs.map(r => r.textContent.includes('SCO recommends'))), opts.map(o => !!o.recommended));
  ok('B against A', await card(SHORT).locator('#delta span').allTextContents(), ['B vs A', '4 more baskets.', '$292.21 more margin.', '2 more already-late baskets left waiting.']);
  ok('the link: free, need, truck', (await card(SHORT).page().locator('#link').innerText()).replace(/\s+/g, ' ').includes('70 free · 133 needed tonight'));
});

await scenario('other data: numbers from the answers, no recommendation, an unknown basket', async ({ page, card, legend, srv }) => {
  ok('legend', await legend(), ['125', '75', '5']);
  ok('total', await page.locator('#barTotal').innerText(), '205 due by tonight');
  ok('difference', await card(SHORT).locator('#delta span').allTextContents(), ['B vs A', '5 more baskets.', '$100.50 more margin.', '2 more already-late baskets left waiting.']);
  ok('no recommendation shown', await card(SHORT).locator('text=SCO recommends').count(), 0);
  ok('caption', await card(SHORT).locator('.obar-cap').first().innerText(), '45 of 75 keep waiting');
  ok('the guide does not apply', await page.locator('details.guide summary').innerText(), 'How to read the current shift');
  ok('a plain gift box for an unknown basket', await page.locator('#manifest .pchip[data-id="PROD009"] use').getAttribute('href'), '#art-generic');
  ok('known baskets keep their own', await page.locator('#manifest .pchip[data-id="PROD003"] use').getAttribute('href'), '#art-PROD003');
}, { before: srv => {
  const o = srv.card(SHORT).scenario.options;
  Object.assign(o[0], { christmasBaskets: 30, christmasMargin: 900, lateBasketsLeftOut: 10, recommended: false });
  Object.assign(o[1], { christmasBaskets: 35, christmasMargin: 1000.5, lateBasketsLeftOut: 12, recommended: false });
  Object.assign(o[2], { christmasBaskets: 30, christmasMargin: 900, lateBasketsLeftOut: 10, recommended: false });
  srv.reserve({ PROD001: 5 });
  srv.baskets.baskets.push({ id: 'PROD009', name: 'New Year Tin', margin: 9.99, dueUnits: 3, dueLines: 3, reservedUnits: 0, reservedLines: 0, short: [], components: [{ id: 'PART016', per: 1 }], status: 'ready' });
  Object.assign(srv.baskets.totals, { baskets: 9, dueUnits: srv.baskets.totals.dueUnits + 3, dueLines: srv.baskets.totals.dueLines + 3, readyUnits: srv.baskets.totals.readyUnits + 3 });
} });

await scenario('option B: reserved baskets on the bar, what is still short', async ({ srv, page, button, status, until, said, card, legend, link }) => {
  srv.onDecide = () => { srv.apply(SHORT); return [202, {}]; };
  srv.onRead = r => { if (r === 2) { srv.close(SHORT, 2); srv.card(SHORT).riskStatus = 'AwaitingSupply'; srv.reserve(B_PLAN); Object.assign(srv.comp('PART001'), { free: 1, need: 64 }); } };
  await button(SHORT, 'B').click();
  ok('decided', await until(async () => (await status(SHORT)).startsWith('Decided: B')));
  ok('bar: 127 ready, 32 short, 43 reserved', await until(async () => JSON.stringify(await legend()) === JSON.stringify(['127', '32', '43'])));
  const text = await link();
  ok('the link says what is left', text.includes("Decided: B · 43 baskets in SCO's plan.") && text.includes('32 baskets still wait for Candy Canes.'));
  ok('the truck is still to check', text.includes('Candy Canes on board') && !text.includes('Received'));
  ok('chosen row, no buttons left', [await card(SHORT).locator('tr.chosen').count(), await card(SHORT).locator('table.compare button').count()], [1, 0]);
  ok('reserved share on a basket', await page.locator('#manifest .pchip[data-id="PROD007"] .rbar').isVisible());
  ok('says done', await until(() => said('Done: B')));
});

await scenario('option C: the dock check closes by itself, nothing received', async ({ srv, button, status, until, said, legend, link, card }) => {
  srv.onDecide = () => { srv.apply(SHORT); return [202, {}]; };
  srv.onRead = r => {
    if (r === 2) { srv.close(SHORT, 3); srv.card(SHORT).riskStatus = 'AwaitingSupply'; srv.reserve(A_PLAN); Object.assign(srv.comp('PART001'), { free: 0, need: 63 }); }
    if (r === 4) { srv.close(DOCK); srv.card(DOCK).riskStatus = 'Reminded'; }
  };
  await button(SHORT, 'C').click();
  ok('decided', await until(async () => (await status(SHORT)).startsWith('Decided: C')));
  ok('the dock check closes later', await until(async () => (await status(DOCK)) === AUTO));
  ok('says why', await until(() => said('SCO closed the dock check automatically: the supplier was reminded today.')));
  const text = await link();
  ok('the link: reminded, still overdue', text.includes('Dock check closed automatically by SCO: the supplier was reminded today.') && text.includes('Nothing received yet: the truck is still overdue.'));
  ok('no receipt anywhere', [text.includes('Received'), await card(DOCK).locator('.received').count()], [false, 0]);
  ok('no empty value printed', /\bnull\b|undefined/.test(text), false);
  ok('bar: 127 ready, 36 short, 39 reserved', await legend(), ['127', '36', '39']);
  ok('no buttons on the closed dock card', await card(DOCK).locator('button').count(), 0);
});

await scenario('truck confirmed: the link, the receipt and the baskets change from the answers', async ({ srv, page, button, until, link, card }) => {
  truckThenShortage(srv, false);
  const short = srv.baskets.baskets.filter(b => b.status === 'short').map(b => b.id);
  const chip = id => page.locator('#manifest .pchip[data-id="' + id + '"]').getAttribute('data-state');
  await page.evaluate(() => { window.flips = new Set(); new MutationObserver(ms => ms.forEach(m => m.target.classList && m.target.classList.contains('flip') && window.flips.add(m.target.dataset.id))).observe(document.getElementById('manifest'), { attributes: true, subtree: true, attributeFilter: ['class'] }); });
  await confirmTruck(button);
  ok('received', await until(async () => (await link()).includes('Received')));
  ok('free stock before and after', (await link()).replace(/\s+/g, ' ').includes('70 → 510'));
  ok('the shortage is re-evaluated, not yet closed', await until(async () => (await link()).includes('The stock changed: SCO re-evaluates the shortage on the new stock.')));
  ok('then closed by SCO', await until(async () => { const t = await link(); return t.includes('Shortage closed automatically by SCO.') && t.includes('All 202 baskets now have enough stock.'); }));
  ok('no empty value printed', /\bnull\b|undefined/.test(await link()), false);
  ok('the receipt, by component', (await card(DOCK).locator('.received').innerText()).replace(/\s+/g, ' ').includes('Truck d9882c88 received at the dock. +440 Candy Canes'));
  ok('the three baskets turn ready', await Promise.all(short.map(chip)), short.map(() => 'ready'));
  ok('each of them moves once', await page.evaluate(() => [...window.flips].sort()), short.slice().sort());
  ok('the tiles too', await page.locator('#baskets .ptile[data-state="short"]').count(), 0);
  ok('same illustration', await page.locator('#manifest .pchip[data-id="PROD002"] use').getAttribute('href'), '#art-PROD002');
});

await scenario('truck confirmed, the baskets read fails: no claim on the stock until it is read', async ({ srv, page, button, until, link, card, status }) => {
  truckThenShortage(srv, true);
  srv.basketsFail = true;
  await confirmTruck(button);
  ok('decided', await until(async () => (await status(DOCK)).startsWith('Decided: Confirm at the dock')));
  const text = await link();
  ok('received and closed, from the brief', text.includes('Received') && text.includes('Shortage closed automatically by SCO.'));
  ok('no claim about the baskets', text.includes('baskets now have enough stock'), false);
  ok('no stock numbers on the receipt', (await card(DOCK).locator('.received').innerText()).includes('Reading the new stock'));
  // The stock of the last read is from before the truck: never shown as the stock now, next to "Shortage closed".
  const left = page.locator('#linkL');
  ok('the old stock is marked as the last reading', [await left.getAttribute('class').then(c => /\bstale\b/.test(c)), (await left.innerText()).includes('Reading the new stock'), await page.locator('#link .meter').isVisible()], [true, true, false]);
  const headline = await page.locator('#headline').innerText();
  ok('the headline waits for the stock too', [headline.includes('75 of'), headline.includes('Reading the new stock')], [false, true]);
  ok('the bar says it is the last reading', [(await page.locator('#barTotal').innerText()).includes('reading the new stock'), await page.locator('#bbar.stale').count()], [true, 1]);
  srv.basketsFail = false;
  ok('then, with the stock read', await until(async () => (await link()).includes('All 202 baskets now have enough stock.')));
  ok('and the receipt', await until(async () => (await card(DOCK).locator('.received').innerText()).includes('+440')));
  ok('nothing marked old any more', [await page.locator('#linkL.stale').count(), await page.locator('#bbar.stale').count()], [0, 0]);
});

await scenario('refused truck: no receipt shown', async ({ srv, button, until, said, link, card }) => {
  srv.onDecide = () => [409, { error: 'Option not valid' }];
  await confirmTruck(button);
  ok('says why', await until(() => said('Option not valid')));
  const text = await link();
  ok('still on board, not received', [text.includes('Candy Canes on board'), text.includes('Received'), await card(DOCK).locator('.received').count()], [true, false, 0]);
});

await scenario('Pick today fills the pick list', async ({ srv, page, button, status, until, legend, card, pause }) => {
  srv.onDecide = () => { srv.apply(LOT); return [202, {}]; };
  srv.onRead = r => { if (r === 2) { srv.close(LOT, 1); srv.card(LOT).riskStatus = 'Resolved'; srv.reserve({ PROD001: 24, PROD008: 23 }); srv.picklist = picked('LotAtRisk', srv.card(LOT).issueId); } };
  const before = srv.log.length;
  await button(LOT, 'Pick today').click();
  ok('decided', await until(async () => (await status(LOT)).startsWith('Decided: Pick today')));
  ok('bar: 80 ready, 75 short, 47 reserved', await until(async () => JSON.stringify(await legend()) === JSON.stringify(['80', '75', '47'])));
  ok('the tab counts the lots', await until(async () => (await page.locator('#count-picklist').innerText()) === PICKED.lots.length + ' lots'));
  ok('the closed card links to it', await card(LOT).locator('a', { hasText: 'pick list (' + PICKED.lots.length + ' lots)' }).count(), 1);
  await page.locator('#tab-picklist').click();
  ok('one row per lot', await page.locator('#picklist tbody tr').count(), PICKED.lots.length);
  await pause(300);
  ok('one pick list read after the decision', srv.log.slice(before).filter(x => x === 'GET /picklist').length, 1);
});

await scenario('stock moved out of the humid zone', async ({ srv, page, button, status, until, card }) => {
  const zone = id => srv.humidity.series.find(s => s.zone === id), doors = zone('ZONE-DOORS'), units = doors.sensitiveUnits, choc = zone('ZONE-CHOC').sensitiveUnits;
  srv.onDecide = () => { srv.apply(HUM); return [202, {}]; };
  srv.onRead = r => { if (r === 2) { srv.close(HUM, 1); srv.card(HUM).riskStatus = 'Resolved'; zone('ZONE-CHOC').sensitiveUnits += units; doors.sensitiveUnits = 0; } };
  await button(HUM, 'Move to').click();
  ok('decided', await until(async () => (await status(HUM)).startsWith('Decided: Move to')));
  ok('the card says how many units left', (await card(HUM).innerText()).includes(n(units) + ' sensitive units left “' + doors.name + '”'));
  await page.locator('#tab-humidity').click();
  const cells = await page.locator('.zcell').allInnerTexts();
  ok('the zone plan shows before and after', [cells.some(t => t.includes(n(units) + ' → 0')), cells.some(t => t.includes(n(choc) + ' → ' + n(choc + units)))], [true, true]);
  ok('with the move drawn', await page.locator('.plan .flowline').count(), 1);
});

await scenario('Reset demo', async ({ srv, page, button, status, until, said, legend }) => {
  srv.onDecide = () => { srv.close(SHORT, 2); srv.reserve(B_PLAN); return [202, {}]; };
  await button(SHORT, 'B').click();
  await until(async () => (await status(SHORT)).startsWith('Decided: B'));
  page.once('dialog', d => d.accept());
  await page.locator('#reset').click();
  ok('back to Monday', await until(() => said('Back to Monday 07:30')));
  ok('four decisions wait', (await page.locator('#headline').innerText()).startsWith('4 decisions are waiting for Sam.'));
  ok('the bar is back', await legend(), ['127', '75', '0']);
  ok('the shortage waits again', await status(SHORT), 'Waiting for Sam');
  ok('one reset', srv.log.filter(x => x === 'POST /reset').length, 1);
});

await scenario('Reset demo that SCO does not finish: no success message, the page keeps reading', async ({ srv, page, until, said }) => {
  const reset = srv.reset;
  srv.reset = () => { reset(); srv.analyse(HUM); };
  page.once('dialog', d => d.accept());
  await page.locator('#reset').click();
  // 60 reads of the brief, 3 s apart (sped up): longer than one until().
  let told = false;
  for (let i = 0; i < 4 && !told; i++) told = await until(() => said('only 3 of the 4 issues are ready for Sam'));
  ok('the page says how far SCO got', told);
  ok('no false success', said('four issues waiting for Sam'), false);
  ok('the message stays on screen', await page.locator('#toastBox').evaluate(b => b.classList.contains('show')));
  ok('the headline counts three', (await page.locator('#headline').innerText()).startsWith('3 decisions are waiting for Sam.'));
  srv.wait(HUM);
  ok('the fourth arrives without a reload', await until(async () => (await page.locator('#headline').innerText()).startsWith('4 decisions are waiting for Sam.')));
});

await scenario('decided by another visitor while the page follows', async ({ srv, button, status, until, said, legend }) => {
  srv.onDecide = () => { srv.close(LOT, 1); srv.reserve({ PROD001: 24, PROD008: 23 }); return [202, {}]; };
  srv.onRead = r => { if (r === 3) { srv.close(SHORT, 2); srv.reserve(B_PLAN); } };
  await button(LOT, 'Pick today').click();
  ok('the other decision appears', await until(async () => (await status(SHORT)).startsWith('Decided: B')));
  ok('with its reservations', await until(async () => (await legend())[2] === '90'));
  ok('mine said done, the other did not', [said('Done: Pick today'), said('Done: B')], [true, false]);
});

await scenario('reset by another visitor after the truck', async ({ srv, button, status, until, link }) => {
  truckThenShortage(srv, true);
  await confirmTruck(button);
  ok('received', await until(async () => (await link()).includes('Received')));
  srv.resetAll();
  ok('the new issues come back', await until(async () => (await status(DOCK)) === 'Waiting for Sam'));
  const text = await link();
  ok('the old receipt is gone', [text.includes('Received'), text.includes('Candy Canes on board')], [false, true]);
});

await scenario('phone 360 px: no sideways scroll, every button named and inside the screen', async ({ page, button, status, srv, until }) => {
  ok('no horizontal overflow', await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), 0);
  const bad = await page.evaluate(() => [...document.querySelectorAll('button')].filter(b => b.offsetParent).filter(b => {
    const r = b.getBoundingClientRect(), name = (b.getAttribute('aria-label') || b.innerText || '').trim();
    return !name || r.left < 0 || r.right > innerWidth || r.height < 24;
  }).map(b => b.outerHTML.slice(0, 90)));
  ok('buttons', bad, []);
  ok('the header keeps its padding', (await page.locator('.brand').boundingBox()).y >= 6);
  srv.onDecide = () => { srv.close(SHORT, 2); return [202, {}]; };
  await button(SHORT, 'B').click();
  ok('a decision works on a phone', await until(async () => (await status(SHORT)).startsWith('Decided: B')));
}, { viewport: { width: 360, height: 800 } });

await scenario('reduced motion', async ({ srv, page, button, until }) => {
  ok('the bar does not slide', parseFloat(await page.evaluate(() => getComputedStyle(document.querySelector('#track .seg')).transitionDuration)) < 0.01);
  srv.onDecide = () => { srv.apply(DOCK); return [202, {}]; };
  srv.onRead = r => { if (r === 4) { srv.close(DOCK, 2); } };
  await confirmTruck(button);
  ok('SCO works', await until(() => page.locator('#link.busy').count().then(c => c > 0)));
  ok('the loop does not turn', parseFloat(await page.evaluate(() => getComputedStyle(document.querySelector('#link .k-stripe')).animationDuration)) < 0.01);
  await page.locator('#tab-baskets').click();
  await page.locator('#baskets .bomBtn[aria-expanded="true"]').click();
  ok('the bill of materials closes at once', await page.locator('#baskets .bom').count(), 0);
}, { reducedMotion: 'reduce' });

await scenario('no permanent polling', async ({ srv, button, status, until, pause }) => {
  srv.onDecide = () => { srv.close(SHORT, 2); return [202, {}]; };
  await button(SHORT, 'B').click();
  await until(async () => (await status(SHORT)).startsWith('Decided: B'));
  await pause(3400); // the minute of following, at 20 times the speed
  const reads = srv.log.filter(x => x === 'GET /brief').length;
  await pause(1500); // 30 s of page time
  ok('no read while nothing happens', srv.log.filter(x => x === 'GET /brief').length - reads, 0);
  ok('one POST', srv.posts.length, 1);
});

// ---- Review of 16/12: what the truck brought, clearance, the messages, the keyboard, the first screen ----------------

await scenario('the receipt keeps what the truck brought, after a later reservation', async ({ srv, button, status, until, card }) => {
  truckThenShortage(srv, true);
  await confirmTruck(button);
  const receipt = async () => (await card(DOCK).locator('.received').innerText()).replace(/\s+/g, ' ');
  ok('the receipt, by component', await until(async () => { const t = await receipt(); return t.includes('+440 Candy Canes') && t.includes('+370 Peppermint Bark') && t.includes('+60 Chocolate Covered Pretzels'); }));
  // Pick today next: its baskets take free pretzels, the stock on hand does not change.
  srv.onDecide = () => { srv.apply(LOT); return [202, {}]; };
  srv.onRead = r => { if (r === 2) { srv.close(LOT, 1); srv.reserve({ PROD001: 24, PROD008: 23 }); srv.comp('PART015').free -= 2; srv.picklist = picked('LotAtRisk', srv.card(LOT).issueId); } };
  await button(LOT, 'Pick today').click();
  ok('decided', await until(async () => (await status(LOT)).startsWith('Decided: Pick today')));
  const t = await receipt();
  ok('the receipt has not changed', [t.includes('+60 Chocolate Covered Pretzels'), t.includes('+58')], [true, false]);
});

await scenario('Send to clearance: nothing said about reservations', async ({ srv, button, status, until, card }) => {
  srv.picklist = picked('API', 'another decision'); // lines reserved by another decision are already on the pick list
  srv.onDecide = () => { srv.apply(LOT); return [202, {}]; };
  srv.onRead = r => { if (r === 2) { srv.close(LOT, 2); srv.card(LOT).riskStatus = 'Resolved'; } };
  await button(LOT, 'Send to clearance').click();
  ok('decided', await until(async () => (await status(LOT)).startsWith('Decided: Send to clearance')));
  const text = await card(LOT).locator('.outcome').innerText();
  ok('says what the option does', text.includes(srv.card(LOT).options[1].description));
  ok('no word about the pick list or reservations', /pick list|reserv/i.test(text), false);
});

await scenario('Pick today counts only the lots of its own reservations', async ({ srv, button, status, until, card }) => {
  srv.onDecide = () => { srv.apply(LOT); return [202, {}]; };
  srv.onRead = r => { if (r === 2) { srv.close(LOT, 1); srv.card(LOT).riskStatus = 'Resolved'; srv.picklist = picked('API', 'another decision'); } };
  await button(LOT, 'Pick today').click();
  ok('decided', await until(async () => (await status(LOT)).startsWith('Decided: Pick today')));
  ok('no lots claimed for it', /pick list \(/.test(await card(LOT).locator('.outcome').innerText()), false);
});

await scenario('messages: success in the card, errors in a message that closes and lets clicks through', async ({ srv, page, button, status, until, said, card }) => {
  truckThenShortage(srv, true);
  await confirmTruck(button);
  ok('announced', await until(() => said('Done: Confirm at the dock. ' + COVERED)));
  const area = () => page.evaluate(() => { const r = document.getElementById('toastBox').getBoundingClientRect(); return r.width * r.height; });
  ok('nothing floats over the receipt', await area() <= 1);
  ok('the truck card says what else SCO did', (await card(DOCK).locator('.result').innerText()).includes(COVERED));
  srv.onDecide = () => [409, { error: 'Option not valid' }];
  await button(LOT, 'Pick today').click();
  ok('an error shows', await until(async () => said('Option not valid') && await area() > 1));
  ok('clicks go through it', await page.evaluate(() => getComputedStyle(document.getElementById('toastBox')).pointerEvents), 'none');
  await page.locator('#toastClose').click();
  ok('and it closes', await area() <= 1);
});

await scenario('the sign in box and the busy overlay keep the keyboard', async ({ srv, page, until, said }) => {
  await page.locator('#signout').click();
  ok('the sign in box opens', await page.locator('#login').isVisible());
  ok('with the focus in it', await page.evaluate(() => document.getElementById('login').contains(document.activeElement)));
  const outside = [];
  for (let i = 0; i < 12; i++) {
    await page.keyboard.press('Tab');
    outside.push(await page.evaluate(() => { const a = document.activeElement; return !!a && a !== document.body && !document.getElementById('login').contains(a) ? a.outerHTML.slice(0, 60) : ''; }));
  }
  ok('Tab never reaches the dashboard', outside.filter(Boolean), []);
  await page.locator('#demoLogin').click();
  ok('signed in again', await until(async () => !(await page.locator('#login').isVisible())));
  ok('the dashboard answers again', await page.evaluate(() => [document.getElementById('main').inert, document.querySelector('.masthead').inert]), [false, false]);
  let release; srv.resetGate = new Promise(r => release = r);
  page.once('dialog', d => d.accept());
  await page.locator('#reset').click();
  ok('while SCO works the page under the overlay is out of reach', await until(() => page.evaluate(() => document.getElementById('main').inert && document.querySelector('.masthead').inert)));
  release();
  ok('back to Monday', await until(() => said('Back to Monday 07:30')));
  ok('the focus goes back to Reset demo', await page.evaluate(() => document.activeElement && document.activeElement.id), 'reset');
});

await scenario('no demo account (local Docker, IPM): only the form, no button that does nothing', async ({ page, atLogin }) => {
  ok('the sign-in box: the form, no demo button, no divider', atLogin, { demo: false, or: false, form: true });
  ok('signed in with the form', (await page.locator('#headline').innerText()).startsWith('4 decisions are waiting'));
  ok('nothing marked hidden is shown', await page.evaluate(() => [...document.querySelectorAll('[hidden]')].filter(e => getComputedStyle(e).display !== 'none').map(e => e.id || e.className)), []);
}, { before: srv => { srv.demo = false; } });

await scenario('the bill of materials slides open and shut, and shows where it was', async ({ page, until }) => {
  await page.locator('#tab-baskets').click();
  const open = page.locator('#baskets .bomBtn[aria-expanded="true"]');
  const id = await open.evaluate(b => b.closest('.ptile').dataset.id);
  await open.click();
  ok('it slides shut, not at once', await page.evaluate(() => { const b = document.querySelector('#baskets .bom'); return !!b && b.getAnimations().length > 0; }));
  ok('then it is gone', await until(async () => (await page.locator('#baskets .bom').count()) === 0));
  ok('its basket lights up', await page.locator('#baskets .ptile[data-id="' + id + '"]').evaluate(t => t.classList.contains('hl')));
  ok('the focus stays on its button', await page.evaluate(() => document.activeElement && document.activeElement.textContent), 'Bill of materials');
  const other = page.locator('#baskets .ptile').nth(2), otherId = await other.getAttribute('data-id');
  await other.locator('.bomBtn').click();
  ok('another one slides open', await page.evaluate(() => { const b = document.querySelector('#baskets .bom'); return !!b && b.getAnimations().length > 0; }));
  ok('with the focus on its button', await page.evaluate(() => document.activeElement && document.activeElement.getAttribute('aria-expanded')), 'true');
  await page.locator('#bom-' + otherId + ' .close').click();
  ok('Close shuts it too', await until(async () => (await page.locator('#baskets .bom').count()) === 0));
  ok('and the focus goes back to the basket', await page.evaluate(() => document.activeElement && document.activeElement.closest('.ptile') && document.activeElement.closest('.ptile').dataset.id), otherId);
});

const bottomOf = async loc => { const b = await loc.boundingBox(); return b ? Math.round(b.y + b.height) : 99999; };
await scenario('laptop 1366x768: A, B and the truck in the first screen', async ({ page, card }) => {
  ok('Choose A and Choose B', [await bottomOf(card(SHORT).locator('button', { hasText: 'Choose A' })) <= 768, await bottomOf(card(SHORT).locator('button', { hasText: 'Choose B' })) <= 768], [true, true]);
  ok('Confirm at the dock', await bottomOf(card(DOCK).locator('.option', { hasText: 'Confirm at the dock' }).locator('button')) <= 768);
}, { viewport: { width: 1366, height: 768 } });

await scenario('phone 390x844: the question and the shortage in the first screen', async ({ page }) => {
  ok('the question', await bottomOf(page.locator('details.guide summary')) <= 844);
  ok('free stock and the truck below it', await bottomOf(page.locator('#linkL .big')) <= 844);
}, { viewport: { width: 390, height: 844 } });

await browser.close();
console.log(failed ? `PAGE TEST FAILED (${failed})` : 'PAGE TEST PASSED');
process.exit(failed ? 1 : 0);
