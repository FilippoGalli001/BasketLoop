"""Checks of the online demo through its proxy (deploy/Caddyfile), scenarios S1-S4 of the DEVLOG (8/12).

  s3  the proxy: paths outside the allowlist get 404 from Caddy itself and never reach the web gateway (also with ../
      and %2e%2e), the app's paths work, the image's admin password (SuperUser/SYS) is refused, the superserver and
      the web gateway listen on 127.0.0.1 only;
  s4  one visitor in Chrome: the page, "Sign in as Sam (demo)", the IRIS BI dashboard after its login: no request
      fails, no JS error, the six widget titles are there; screenshot of the dashboard;
  s1  five visitors at once in Chrome, each with its own cookies: page, tabs, next-lot lookup, dashboard; then one
      decision and one Reset demo; no response 5xx;
  s2  twelve dashboard logins as sam at once, each a new CSP session, with 20 REST calls; then the same counts after
      the session timeout of /csp/basketloop (300 s) to see whether IRIS recovers by itself;
  paths  the paths the page and the dashboard load (to write the allowlist), against any base URL.
After each scenario: connections of the web gateway (IRIS processes of user CSPSystem), license units in use, IRIS
state (iris qlist: ok, warn or alert), "License limit exceeded" lines in messages.log.

Usage, from the repository root, with the demo stack up (deploy/docker-compose.demo.yml), the demo user created
(scripts/demo_user.sh) and the admin password changed (deploy/nightly-reset.sh does both):
  python -P deploy/loadtest.py http://localhost:8080 [s3 s4 s1 s2 | paths]
Needs Google Chrome and the Python package websockets. Exit code 1 if a check fails.
"""
import asyncio
import base64
import concurrent.futures
import http.cookiejar
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

import websockets

BASE = sys.argv[1].rstrip("/")
SCENARIOS = sys.argv[2:] or ["s3", "s4", "s1", "s2"]
CONTAINER = os.environ.get("BL_CONTAINER", "basketloop")
GATEWAY = os.environ.get("BL_GATEWAY", "basketloop-webgateway")
OUT = os.environ.get("BL_LOADTEST_OUT", tempfile.gettempdir())
CHROME = os.environ.get("CHROME", r"C:\Program Files\Google\Chrome\Application\chrome.exe" if os.name == "nt" else "google-chrome")
DASH = "/csp/basketloop/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=BasketLoop/Warehouse.dashboard"
# Widget titles of BasketLoop.Setup.Dashboards (the pivot titles).
WIDGETS = ["Inventory value by shelf status", "Late sales orders by days late", "Shipped revenue by basket",
           "Supplier on-time delivery", "Sam's decisions", "Zone humidity, next 72 h"]
# 404 also without the proxy (8/12): the browser asks for /favicon.ico, the dashboard viewer for an image "none".
KNOWN_404 = {"/favicon.ico", "/csp/basketloop/none"}
FAIL = []


def env(key):
    for line in open(".env", encoding="utf-8"):
        if line.startswith(key + "="):
            return line.rstrip("\r\n").split("=", 1)[1]
    return ""


SAM = ("sam", env("BL_DEMO_PASSWORD"))


def ok(name, got, expected):
    if got == expected:
        print(f"PASS {name} ({got})")
    else:
        print(f"FAIL {name}: got {got!r}, expected {expected!r}")
        FAIL.append(name)


def stats(label):
    """Gateway connections, license units, IRIS state and license errors, printed and returned."""
    script = ('zn "%SYS"\nset rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM %SYS.ProcessQuery '
              'WHERE UserName = \'CSPSystem\'") do rs.%Next() write "=", rs.n, " ", $SYSTEM.License.LUConsumed(), !\nhalt\n')
    out = subprocess.run(["docker", "exec", "-i", CONTAINER, "iris", "session", "IRIS"], input=script,
                         capture_output=True, text=True).stdout
    line = next((l[1:] for l in out.splitlines() if l.startswith("=")), "refused refused")
    csp, lu = line.split()[:2]
    sh = subprocess.run(["docker", "exec", CONTAINER, "sh", "-c", "iris qlist IRIS | cut -d^ -f9; "
                         "grep -c 'License limit exceeded' /usr/irissys/mgr/messages.log"],
                        capture_output=True, text=True).stdout.split()
    s = {"CSPSystem": csp, "LU": lu, "state": sh[0] if sh else "?", "licenseExceeded": sh[1] if len(sh) > 1 else "?"}
    print(f"STATS {label}: " + ", ".join(f"{k} {v}" for k, v in s.items()))
    return s


def gateway_requests():
    """Lines in the web gateway's Apache access log (every request that reached it)."""
    out = subprocess.run(["docker", "exec", GATEWAY, "sh", "-c", "cat /var/log/apache2/access.log | wc -l"],
                         capture_output=True, text=True).stdout.strip()
    return int(out or 0)


def curl(path, user=None):
    """(status, Server header, Location) of one request sent as is (no path cleaning, no redirect)."""
    args = ["curl", "-s", "--path-as-is", "-o", os.devnull, "-D", "-", "-m", "30", BASE + path]
    if user:
        args[1:1] = ["-u", f"{user[0]}:{user[1]}"]
    head = subprocess.run(args, capture_output=True, text=True).stdout
    m = re.match(r"HTTP/[\d.]+ (\d+)", head)
    server = re.search(r"^server: *(.*?)\r?$", head, re.I | re.M)
    loc = re.search(r"^location: *(.*?)\r?$", head, re.I | re.M)
    return (m.group(1) if m else "none"), (server.group(1) if server else ""), (loc.group(1) if loc else "")


def s3():
    print("== S3: allowlist of the proxy")
    before, n0 = stats("before"), gateway_requests()
    blocked = ["/csp/sys/UtilHome.csp", "/csp/sys/%25CSP.Portal.Home.zen", "/csp/sc/EnsPortal.WFWorklist.zen?$NAMESPACE=SC",
               "/csp/bin/Systems/Module.cxw", "/csp/documatic/%25CSP.Documatic.cls", "/api/atelier/", "/api/mgmnt/",
               "/api/SC/scbi/v1/kpi/definitions", "/csp/basketloop/_DeepSee.UI.Architect.zen",
               "/csp/basketloop/_DeepSee.UI.Analyzer.zen", "/csp/basketloop/EnsPortal.Production.zen",
               "/csp/basketloop/_DeepSee.UserPortal.Home.zen", "/brief/../csp/sys/UtilHome.csp",
               "/brief/%2e%2e/csp/sys/UtilHome.csp", "/api/basketloop/v1/../../atelier/",
               "/api/basketloop/v1/%2e%2e/%2e%2e/atelier/", "/csp/broker/../sys/UtilHome.csp", "/webgateway-shared/CSP.ini"]
    for path in blocked:
        status, server, _ = curl(path)
        ok(f"blocked {path}", f"{status} {server}", "404 Caddy")
    ok("blocked paths never reached the web gateway (new lines in its access log)", gateway_requests() - n0, 0)
    # Caddy redirects to the page itself, with a relative Location (no plain-HTTP hop through Apache, 10/12).
    for path in ("/", "/brief", "/brief/"):
        ok(f"{path} redirects to the page", curl(path)[::2], ("302", "/brief/index.html"))
    for path, user, expected in [("/brief/index.html", None, "200"), ("/brief/demo.json", None, "200"),
                                 ("/api/basketloop/v1/brief", SAM, "200"), ("/api/basketloop/v1/docs/", None, "200"),
                                 ("/api/basketloop/v1/docs/openapi.json", SAM, "200"), (DASH, None, "200"),
                                 ("/api/basketloop/v1/brief", ("SuperUser", "SYS"), "401"),
                                 ("/api/basketloop/v1/brief", ("_SYSTEM", "SYS"), "401")]:
        ok(f"{path} as {user[0] if user else 'nobody'}", curl(path, user)[0], expected)
    for c, port in [(CONTAINER, "1972/tcp"), (GATEWAY, "80/tcp")]:
        hosts = sorted({l.rsplit(":", 1)[0] for l in subprocess.run(["docker", "port", c, port], capture_output=True,
                                                                    text=True).stdout.split()})
        ok(f"{c} {port} published on", " ".join(hosts), "127.0.0.1")
    after = stats("after")
    ok("IRIS state after the probes", after["state"] in ("ok", "warn"), True)
    ok("no new 'License limit exceeded'", after["licenseExceeded"], before["licenseExceeded"])


class Browser:
    """Headless Chrome over CDP; each visitor is a browser context (its own cookies) with one tab."""

    def __init__(self, port=9341):
        self.port, self.n, self.pending, self.handlers = port, 0, {}, {}
        self.profile = tempfile.mkdtemp(prefix="bl-chrome-")
        self.proc = subprocess.Popen([CHROME, "--headless=new", f"--remote-debugging-port={port}",
                                      f"--user-data-dir={self.profile}", "--no-first-run", "--disable-gpu", "--lang=en-US",
                                      "--window-size=1400,1000", "about:blank"],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    async def start(self):
        for _ in range(100):
            try:
                url = json.load(urllib.request.urlopen(f"http://127.0.0.1:{self.port}/json/version"))["webSocketDebuggerUrl"]
                break
            except Exception:
                await asyncio.sleep(0.2)
        self.ws = await websockets.connect(url, max_size=100_000_000)
        self.reader = asyncio.create_task(self.read())

    async def read(self):
        async for raw in self.ws:
            msg = json.loads(raw)
            if "id" in msg:
                fut = self.pending.pop(msg["id"], None)
                if fut and not fut.done():
                    fut.set_result(msg)
            elif msg.get("sessionId") in self.handlers:
                self.handlers[msg["sessionId"]](msg)

    async def call(self, method, params=None, session=None):
        self.n += 1
        fut = asyncio.get_running_loop().create_future()
        self.pending[self.n] = fut
        msg = {"id": self.n, "method": method, "params": params or {}}
        if session:
            msg["sessionId"] = session
        await self.ws.send(json.dumps(msg))
        r = await asyncio.wait_for(fut, 120)
        if "error" in r:
            raise RuntimeError(f"{method}: {r['error']}")
        return r.get("result", {})

    async def visitor(self, name):
        ctx = (await self.call("Target.createBrowserContext"))["browserContextId"]
        tid = (await self.call("Target.createTarget", {"url": "about:blank", "browserContextId": ctx}))["targetId"]
        sid = (await self.call("Target.attachToTarget", {"targetId": tid, "flatten": True}))["sessionId"]
        v = Visitor(self, sid, name)
        self.handlers[sid] = v.event
        for m in ("Runtime.enable", "Network.enable", "Page.enable"):
            await v.call(m)
        await v.call("Emulation.setDeviceMetricsOverride", {"width": 1400, "height": 1000, "deviceScaleFactor": 1, "mobile": False})
        return v

    async def close(self):
        try:
            await self.ws.close()
        finally:
            self.proc.terminate()
            self.proc.wait(10)
            shutil.rmtree(self.profile, ignore_errors=True)


class Visitor:
    def __init__(self, browser, session, name):
        self.b, self.s, self.name = browser, session, name
        self.urls, self.responses, self.failed, self.errors = {}, [], [], []

    def event(self, msg):
        m, p = msg.get("method"), msg.get("params", {})
        if m == "Network.requestWillBeSent":
            self.urls[p["requestId"]] = p["request"]["url"]
        elif m == "Network.responseReceived":
            self.responses.append((p["response"]["status"], p["response"]["url"]))
        elif m == "Network.loadingFailed" and not p.get("canceled"):
            self.failed.append((self.urls.get(p["requestId"], "?"), p.get("errorText")))
        elif m == "Runtime.exceptionThrown":
            d = p["exceptionDetails"]
            self.errors.append(d.get("exception", {}).get("description") or d.get("text"))
        elif m == "Runtime.consoleAPICalled" and p["type"] == "error":
            self.errors.append(" ".join(str(a.get("value", a.get("description"))) for a in p["args"]))

    async def call(self, method, params=None):
        return await self.b.call(method, params, self.s)

    async def js(self, expr):
        r = await self.call("Runtime.evaluate", {"expression": expr, "awaitPromise": True, "returnByValue": True})
        return r.get("result", {}).get("value")

    async def until(self, expr, seconds=60):
        for _ in range(int(seconds * 2)):
            try:
                if await self.js(expr):
                    return True
            except Exception:
                pass
            await asyncio.sleep(0.5)
        return False

    async def goto(self, url):
        await self.call("Page.navigate", {"url": url})
        await asyncio.sleep(1)
        await self.until("document.readyState === 'complete'", 60)

    async def page(self):
        """The page, signed in with "Sign in as Sam (demo)". True when the headline is there."""
        await self.goto(BASE + "/brief/")
        if not await self.until("!document.getElementById('demoLogin').hidden", 30):
            return False
        await self.js("document.getElementById('demoLogin').click()")
        return await self.until("document.getElementById('login').style.display === 'none' && "
                                "document.getElementById('headline').textContent.length > 20", 90)

    async def tabs(self):
        for tab in ("humidity", "picklist", "api"):
            await self.js(f"document.getElementById('tab-{tab}').click()")
            await asyncio.sleep(1)
        await self.js("document.getElementById('nextLot').click()")
        return await self.until("document.getElementById('lotResult').textContent.includes('Next lot')", 60)

    async def dashboard(self):
        """The IRIS BI dashboard after the IRIS login as sam. True when the six widget titles are on the page."""
        await self.goto(BASE + DASH)
        if not await self.until("!!document.querySelector('input[name=IRISUsername]')", 30):
            return False
        await self.js(f"document.querySelector('input[name=IRISUsername]').value = {json.dumps(SAM[0])};"
                      f"document.querySelector('input[name=IRISPassword]').value = {json.dumps(SAM[1])};"
                      "document.querySelector('input[name=IRISLogin]').click()")
        await asyncio.sleep(2)
        titles = " && ".join(f"document.body.innerText.includes({json.dumps(t)})" for t in WIDGETS)
        found = await self.until("document.readyState === 'complete' && " + titles, 90)
        await asyncio.sleep(5)  # the charts load their data after the titles
        return found

    async def screenshot(self, name):
        r = await self.call("Page.captureScreenshot", {"format": "png"})
        path = os.path.join(OUT, name)
        open(path, "wb").write(base64.b64decode(r["data"]))
        return path

    def bad(self):
        """Responses 4xx/5xx and failed loads (the IRIS login page answers 200, not 401)."""
        return ([f"{s} {u}" for s, u in self.responses
                 if s >= 400 and not (s == 404 and urllib.parse.urlsplit(u).path in KNOWN_404)]
                + [f"failed {u} ({e})" for u, e in self.failed])


async def s4(paths_only=False):
    print("== S4: one visitor, page and IRIS BI dashboard" if not paths_only else "== paths loaded by page and dashboard")
    b = Browser()
    await b.start()
    try:
        v = await b.visitor("v1")
        page_ok = await v.page()
        dash_ok = await v.dashboard()
        shot = await v.screenshot("loadtest-s4-dashboard.png")
        if paths_only:
            for p in sorted({urllib.parse.urlsplit(u).path for _, u in v.responses if u.startswith(BASE)}):
                print(p)
            for line in v.bad():
                print("BAD", line)
            return
        ok("page signed in as sam", page_ok, True)
        ok("dashboard: the six widget titles", dash_ok, True)
        ok("no failed request (known 404s aside)", v.bad(), [])
        ok("no JS error", v.errors, [])
        print(f"screenshot: {shot}")
        stats("after S4")
    finally:
        await b.close()


async def sampler(peak, stop):
    while not stop.is_set():
        s = await asyncio.to_thread(stats, "during")
        for k in ("CSPSystem", "LU"):
            if s[k].isdigit():
                peak[k] = max(peak.get(k, 0), int(s[k]))
        peak.setdefault("states", set()).add(s["state"])
        try:
            await asyncio.wait_for(stop.wait(), 3)
        except asyncio.TimeoutError:
            pass


async def s1():
    print("== S1: five visitors at once")
    before = stats("before")
    b = Browser()
    await b.start()
    peak, stop = {}, asyncio.Event()
    task = asyncio.create_task(sampler(peak, stop))
    try:
        vs = [await b.visitor(f"v{i}") for i in range(1, 6)]

        async def visit(v):
            return (await v.page(), await v.tabs(), await v.dashboard())

        t = time.time()
        results = await asyncio.gather(*(visit(v) for v in vs))
        ok("five visitors: page, tabs and next lot, dashboard", results, [(True, True, True)] * 5)
        print(f"five visits in {time.time() - t:.0f} s")
        # One decision (first card, first option), then Reset demo, from the page as two of the visitors.
        await vs[0].page()
        await vs[0].js("window.confirm = () => true; document.querySelectorAll('#cards .card')[0].querySelectorAll('button')[0].click()")
        await asyncio.sleep(2)
        ok("decision done", await vs[0].until("deciding === null", 120), True)
        await vs[1].page()
        await vs[1].js("window.confirm = () => true; document.getElementById('reset').click()")
        ok("reset done, four issues waiting for Sam",
           await vs[1].until("state.decisions.filter(waitingForSam).length === 4", 180), True)
        errors = [e for v in vs for e in v.bad() if e.split()[0].startswith("5") or e.startswith("failed")]
        ok("no 5xx and no failed load for any visitor", errors, [])
        ok("no JS error for any visitor", [e for v in vs for e in v.errors], [])
    finally:
        stop.set()
        await task
        await b.close()
    after = stats("after S1")
    print(f"PEAK S1: CSPSystem {peak.get('CSPSystem')}, LU {peak.get('LU')}, states {sorted(peak.get('states', []))}")
    ok("IRIS never in alert during S1", "alert" in peak.get("states", set()), False)
    ok("no new 'License limit exceeded' in S1", after["licenseExceeded"], before["licenseExceeded"])


def dashboard_session():
    """A new CSP session: the dashboard's login page, then the login as sam. True when the viewer comes back."""
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
    try:
        html = opener.open(BASE + DASH, timeout=60).read().decode("utf-8", "replace")
        token = re.search(r'name="IRISSessionToken" value="([^"]*)"', html)
        data = urllib.parse.urlencode({"IRISSessionToken": token.group(1) if token else "", "IRISUsername": SAM[0],
                                       "IRISPassword": SAM[1], "IRISLogin": "Login"}).encode()
        r = opener.open(BASE + DASH, data, timeout=60)
        body = r.read().decode("utf-8", "replace")
        return r.status, "IRISUsername" not in body
    except urllib.error.HTTPError as e:
        return e.code, False
    except Exception as e:
        return type(e).__name__, False


def rest_brief():
    req = urllib.request.Request(BASE + "/api/basketloop/v1/brief")
    req.add_header("Authorization", "Basic " + base64.b64encode(f"{SAM[0]}:{SAM[1]}".encode()).decode())
    try:
        return urllib.request.urlopen(req, timeout=60).status
    except urllib.error.HTTPError as e:
        return e.code
    except Exception as e:
        return type(e).__name__


def s2(wait=330):
    print("== S2: twelve new dashboard sessions and 20 REST calls at once")
    before = stats("before")
    with concurrent.futures.ThreadPoolExecutor(32) as pool:
        dash = [pool.submit(dashboard_session) for _ in range(12)]
        rest = [pool.submit(rest_brief) for _ in range(20)]
        dash, rest = [f.result() for f in dash], [f.result() for f in rest]
    print("dashboard logins:", dash)
    print("REST /brief:", rest)
    ok("REST /brief always 200", sorted(set(rest)), [200])
    peak = stats("right after S2")
    ok("dashboard logins that reached the viewer", sum(1 for _, v in dash if v), 12)
    ok("no new 'License limit exceeded' in S2", peak["licenseExceeded"], before["licenseExceeded"])
    ok("IRIS not in alert after S2", peak["state"] == "alert", False)
    if wait:
        print(f"waiting {wait} s (session timeout of /csp/basketloop: 300 s)")
        time.sleep(wait)
        later = stats(f"{wait} s after S2")
        ok("a new dashboard login after the timeout", dashboard_session(), (200, True))
        ok("REST /brief after the timeout", rest_brief(), 200)
        stats("end of S2")


for scenario in SCENARIOS:
    if scenario == "s3":
        s3()
    elif scenario == "s4":
        asyncio.run(s4())
    elif scenario == "paths":
        asyncio.run(s4(paths_only=True))
    elif scenario == "s1":
        asyncio.run(s1())
    elif scenario == "s2":
        s2(int(os.environ.get("BL_S2_WAIT", "330")))
print("LOADTEST " + ("PASSED" if not FAIL else f"FAILED ({len(FAIL)}): " + "; ".join(FAIL)))
sys.exit(1 if FAIL else 0)
