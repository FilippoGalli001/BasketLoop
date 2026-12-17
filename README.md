# BasketLoop

[Live demo](https://178-104-51-245.sslip.io/) · [Watch the video (3:29)](https://youtu.be/6fn5iaOuxkE) · [Quick start](#quick-start) · [Architecture](#architecture) · [Measured results](#measured-results) · [Bonus Table](#bonus-table)

**TL;DR** — I built BasketLoop on InterSystems Supply Chain Orchestrator (SCO) 2026.1 CE to help Sam, CrunchCo's warehouse manager, decide which gift baskets to assemble, which lots to use first, which deliveries to check and where to move stock before humidity rises.

It's Monday morning. Sam has **70 packs of candy canes**. Of the 202 baskets due by tonight, 75 need candy canes, and together they need **133 packs**. Serving the earliest requested ship dates first covers **39 baskets**, using all 70 packs. A different allocation covers **43 baskets with just 69 packs**, adding **$292.21 in margin** while leaving two more already-late baskets waiting.

What if the overdue truck is already at the dock? Confirming its arrival brings the available stock to 510 packs. SCO closes the shortage automatically.

**Try it online.** Open the [live demo](https://178-104-51-245.sslip.io/) and click **Sign in as Sam (demo)**. Compare options A and B on the shortage card. Before choosing either, check the overdue truck. Click **Choose** next to **Confirm at the dock** and watch SCO close the shortage automatically.

The demo is shared. **Reset demo** restores Monday morning for everyone. The server also resets nightly at 03:30 UTC.

![39 or 43 baskets with only 70 Candy Canes free. Sam confirms the overdue truck at the dock, SCO updates the stock from 70 to 510 and closes the shortage automatically](https://raw.githubusercontent.com/FilippoGalli001/BasketLoop/main/assets/basketloop-demo.gif)

## A Monday morning at CrunchCo

The data snapshot is from Friday, 11 December 2026. BasketLoop starts the following Monday at 07:30 with four decisions waiting for Sam.

![Monday at 07:30: tonight's baskets, the SCO KPIs, the Candy Canes shortage with options A, B and C, and the overdue truck that carries the missing units](https://raw.githubusercontent.com/FilippoGalli001/BasketLoop/main/assets/brief-monday.png)

| Decision | What Sam sees | What happens next |
| --- | --- | --- |
| Expiring stock | 93 Gingerbread Cookie packs worth $418.50 reach the 21-day shipping cutoff at 16:46. | **Pick today** reserves all the components for 47 complete baskets. The pick list groups them by lot. |
| Component shortage | The warehouse is 63 Candy Canes short. | SCO Scenario Analysis compares three options. Sam can prioritize due dates, maximize basket count or prioritize due dates and remind the supplier. |
| Overdue delivery | Truck `d9882c88` carries 440 Candy Canes, 370 units of Peppermint Bark and 60 of Chocolate Covered Pretzels. | Confirming the truck creates three inventory lots. If Sam receives it before allocating stock, the shortage disappears. |
| Humidity risk | The racks by the loading doors are expected to reach 62.4% relative humidity. | At the start of the shift, Sam can move 2,480 sensitive units worth $14,635 to the closed chocolate room. |

Each card is an SCO issue. The decisions share the same inventory and orders. If the truck hasn't arrived, start from Monday morning and try **Pick today** on the gingerbread card, then **C** on the shortage card. Option C reserves 39 more baskets and sends a reminder to the supplier. This time SCO closes the dock check because Sam has already contacted the supplier.

The **Baskets & BOM** tab shows the eight gift baskets. For every component, its bill of materials lists the free stock, what tonight's orders need, the stock on hand against SCO's min–max thresholds and the late trucks that carry it.

![The eight gift baskets, with the bill of materials of the Peppermint Lovers Basket open](https://raw.githubusercontent.com/FilippoGalli001/BasketLoop/main/assets/baskets-bom.png)

## Quick start

> **Use a dedicated demo instance.** Resetting BasketLoop deletes all SCO issues and issue analyses in `SC`, removes reservations and received lots, and clears inventory status and reservation fields.

### Docker

Use Docker with Compose v2.1.1 or later, about 8 GB of free disk, ports 52773 and 1972 available, and internet access during the build.

```bash
git clone https://github.com/FilippoGalli001/BasketLoop.git
cd BasketLoop
docker compose up -d --build --wait
```

Open [the Brief](http://localhost:52773/brief/) and sign in with the local account below. `--wait` returns once SCO is healthy and the gateway is running. SCO may still be analysing issues. The four decisions appeared about 20 seconds after container startup in my [local benchmark](#startup-reset-and-api-latency) and after 35 seconds on the two-vCPU demo server.

During the build, [fetch_dataset.sh](https://github.com/FilippoGalli001/BasketLoop/blob/main/scripts/fetch_dataset.sh) downloads 17 CrunchCo CSVs from [the pinned dataset](https://github.com/isc-chlangle/sc-developer-contest-setup) at commit `90f15b90705043aab2cd79092db925acc3604a62` and verifies the [SHA-256 manifest](https://github.com/FilippoGalli001/BasketLoop/blob/main/data/crunchco.sha256). [iris.script](https://github.com/FilippoGalli001/BasketLoop/blob/main/iris.script) and [Setup.Install](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Setup/Install.cls) load the data and configure SCO.

Set `BL_WEB_PORT` and `BL_SUPERSERVER_PORT` in `.env` to override the defaults.

| Service | URL | Credentials |
| --- | --- | --- |
| **BasketLoop UI** | `http://localhost:52773/brief/` | `SuperUser` / `SYS` |
| **Interactive API Docs (`DPI-I-767`)** | `http://localhost:52773/api/basketloop/v1/docs/` | No login to browse; `SuperUser` / `SYS` for Try it out |
| **IRIS BI Dashboard** | `http://localhost:52773/csp/basketloop/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=BasketLoop/Warehouse.dashboard` | `SuperUser` / `SYS` |
| **Workflow Inbox** | `http://localhost:52773/csp/sc/EnsPortal.WFWorklist.zen?$NAMESPACE=SC` | `SuperUser` / `SYS` |
| **Power BI report (ODBC)** | [`bi/BasketLoop-Inbound.pbix`](https://github.com/FilippoGalli001/BasketLoop/blob/main/bi/BasketLoop-Inbound.pbix): server `127.0.0.1`, port `1972` (superserver) | `bi` / `bi-readonly` (read-only, three views) |

Run `docker compose down` to stop and remove the containers.

### IPM

Start with a clean SCO CE 2026.1 instance and a configured web gateway.

The `supplychainorchestrator-community:2026.1-1.7.3` image does not ship IPM preinstalled, and installing IPM directly in the `SC` namespace fails on IRIS 2026.1 (`'Name' key value of 'zpm' was not found`). Install IPM in **`%SYS`** and map it globally first (this is what [`ipm.script`](https://github.com/FilippoGalli001/BasketLoop/blob/main/ipm.script) does):

```objectscript
// 1. In %SYS: install IPM 0.10.10 and map it to every namespace
zn "%SYS"
set p("Description") = "Outbound HTTPS"
do:'##class(Security.SSLConfigs).Exists("BasketLoop.SSL") ##class(Security.SSLConfigs).Create("BasketLoop.SSL", .p)
set r = ##class(%Net.HttpRequest).%New(), r.Server = "pm.community.intersystems.com", r.Https = 1, r.SSLConfiguration = "BasketLoop.SSL"
do r.Get("/packages/zpm/0.10.10/installer")
do $system.OBJ.LoadStream(r.HttpResponse.Data, "c")
zpm "enable -map -globally"

// 2. In SC: enable the public registry (a new IPM has none) and install basketloop from it
zn "SC"
zpm "repo -r -n registry -reset-defaults"
zpm "install basketloop"
```

To install from source instead, clone this repository into a directory the IRIS process can read and replace the last two commands with `zpm "load /path/to/BasketLoop"`. If SCO runs in a container, use the path inside that container.

The package creates four custom SCO objects before compiling the cubes. On activation it downloads and verifies the dataset, builds the cubes, KPIs and dashboard, and adds 11 hosts to SCO's Production. The loader skips the import if `SC` already contains products.

The installer pauses SCO's two scheduled tasks during installation and resumes them afterwards. It clears the "change password at next login" flag for `SuperUser`, `_SYSTEM` and `Admin` so REST clients can sign in. It also creates the `BasketLoop_API` resource, the `BasketLoop Sam` Workflow role, the read-only SQL user `bi` and three web applications under `/csp/basketloop`, `/api/basketloop/v1` and `/api/basketloop/v1/docs/`.

Open [the installed Brief](http://localhost:52773/csp/basketloop/index.html) through your gateway and sign in with your IRIS account. Adjust the host and port if needed. The four decisions appear without a restart.

**Verify the installation**

```objectscript
zn "SC"
// 1. basketloop 1.1.0 next to isc-supply-chain 1.7.3
zpm "list"
// 2. Run the unit tests of the package
zpm "test basketloop"
// Expected: "Methods: 69 total, 69 passed, 0 failed"
```

From the shell, check the API documentation and the first eligible lot.

```bash
curl -s http://localhost:52773/api/basketloop/v1/docs/openapi.json | grep '"DPI-I-767"'
curl -s -u SuperUser:SYS "http://localhost:52773/api/basketloop/v1/lots/next?item=PART004"
```

Expected: `7c6c1fec-05e8-4c04-864c-c1be8d6d942e` (`93` free units, pick by `2026-12-14 16:46:00`) with `5` skipped lots.

[The IPM end-to-end test](https://github.com/FilippoGalli001/BasketLoop/blob/main/tests/e2e/ipm.sh) runs the source install on a fresh SCO CE container with the standard gateway. It also checks the issues, the dashboard and the Brief page. The standard gateway serves the page as ISO-8859-1, so the test requires it to be plain ASCII.

## Architecture

SCO Business KPIs open an issue for each active warehouse risk. A business process analyses the issue and presents the options through Workflow. Once Sam chooses, the action updates the warehouse data and BasketLoop refreshes the risks. SCO can then close any other issue that has become obsolete (`noLongerValid`).

```mermaid
flowchart LR
    CSV["CrunchCo CSVs (pinned commit)<br/>+ BasketLoop dataset"] --> LOAD["Install + LoadBOM<br/>SC.Data.* + 4 custom scmodel objects"]
    OM["Open-Meteo HTTP<br/>(replay / historical / live)"] --> PROD["SCO Default Production<br/>Weather BS/BO · Risk Engine · Mock Portal"]
    LOAD --> CUBES["8 SCO Cubes + 5 Business-Clock Cubes"]
    PROD --> CUBES
    CUBES --> KPIS["11 SCO Business KPIs<br/>(7 display · 4 issueKpi)"]
    KPIS -->|"POST /kpiissues"| ISSUES["SCO Issue Management<br/>3 BPL+Workflow · 1 SAM (numpy)"]
    ISSUES -->|"completeissueworkflow / CallAction"| ACT["Reservations (whole BOM FEFO)<br/>Dock Receive · Zone Move · REST Reminder"]
    ACT -->|"Refresh + noLongerValid"| CUBES
    CUBES --> IRISBI["IRIS BI Dashboard<br/>BasketLoop/Warehouse"]
    LOAD --> VIEWS["SQL Views (BasketLoop_BI.*)<br/>read-only user bi"] -->|ODBC| PBI["External BI: Power BI<br/>Inbound: who to call"]
    ACT --> API["REST API /api/basketloop/v1<br/>+ AutoDocs /docs (DPI-I-767)"] --> UI["BasketLoop Web UI<br/>/brief/"]
```

### InterSystems technologies

| Component | Implementation | Source |
| --- | --- | --- |
| Supplier performance | SCO Business KPIs, the native `SupplyShipmentCube` and Power BI over ODBC | [KPIs](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Setup/Kpis.cls) · [SQL views](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Setup/BI.cls) |
| Inventory and lot selection | ProductInventory, custom reservations and a spec-first IRIS REST API | [Lots](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Lots.cls) · [Reservations](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Reservations.cls) · [API spec](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/API/spec.cls) |
| Basket allocation | SCO Scenario Analysis and an Embedded Python solver using NumPy | [Policies](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Setup/Scenarios.cls) · [Solver](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/SAM/Allocation.cls) |
| Humidity monitoring | Open-Meteo through an Interoperability Production, storage zones and hourly readings | [Weather](https://github.com/FilippoGalli001/BasketLoop/tree/main/src/BasketLoop/Weather) · [Humidity](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Humidity.cls) · [Analysis](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/BP/HumidityAnalysis.cls) |
| Decisions | SCO Issue Management, BPL processes and Workflow | [Risk engine](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Risk/Engine.cls) · [Processes](https://github.com/FilippoGalli001/BasketLoop/tree/main/src/BasketLoop/BP) |
| Analytics | Five custom IRIS BI cubes, the warehouse dashboard and the Brief | [Dashboard](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Setup/Dashboards.cls) · [Brief](https://github.com/FilippoGalli001/BasketLoop/blob/main/webgateway/brief/index.html) · [Power BI](https://github.com/FilippoGalli001/BasketLoop/tree/main/bi) |
| API documentation | A projection generates interactive docs on compile for spec-first and legacy REST classes | [AutoDocs](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Rest/AutoDocs.cls) · [Projection](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Rest/AutoDocsProjection.cls) |

### Design decisions

**Reserve a complete basket.** The inventory contains 16 components and no finished gift baskets. I use the bill of materials (BOM) to reserve every component of an order line in one transaction. BasketLoop picks the first eligible lot to expire (FEFO), deducting reservations and excluding clearance stock and lots with 21 days or less remaining.

**Use a business clock.** I built five cubes around [BasketLoop.Clock](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Clock.cls) so the same Monday shift can be replayed on any date. The native supplier cube still measures actual deliveries against promised and requested dates.

**Group risks by decision.** A single `SC.Data.RiskItem` can represent a shortage across many orders. Sam can act on that shortage once, while the **Baskets & BOM** tab shows the effect on each basket type. If the risk returns on a later day, the engine creates a new episode because [SCO suppresses repeat issues for a closed record](https://github.com/intersystems-community/sco-bug-reports/issues/9).

**Model humidity by zone.** I mix indoor and outdoor vapour pressures and calculate saturation with the Magnus formula. At the doors, equal shares of indoor air (18 °C, 40% RH) and outdoor air (1.2 °C, 100% RH) yield 9.6 °C and 62.4% RH. The [storage guidance for candy](https://www.gcca.org/wp-content/uploads/2024/07/Candy-2024.pdf) informs the watch and alarm thresholds of 50% and 60%.

## Measured results

### Monday at 07:30

| Indicator | Starting value | Definition |
| --- | ---: | --- |
| Expiring inventory | 51.2% | `$353,923` in unexpired lots with at most 21 days left, divided by `$691,458.25` in total stock including expired lots. |
| Late sales orders | 134 | Open or partially shipped orders due before Monday with units still to ship. Their order value is $13,622.28. Sixteen more `PartialShip` orders have no units left to ship. |
| Late supplier deliveries | 40.4% | 673 of 1,667 delivered shipments arrived after the promised date. |
| Peak zone humidity | 62.4% RH | Racks by the loading doors on Tuesday, 15 December at 08:00, within the next 72 hours. |

The integer SCO KPIs round the two percentages for stock and deliveries up to 52 and 41. The Brief shows one decimal place. See the [dashboard calculations](https://github.com/FilippoGalli001/BasketLoop/blob/main/scripts/reference_dashboard.py) and [humidity model](https://github.com/FilippoGalli001/BasketLoop/blob/main/scripts/reference_humidity.py).

### Picking rules

I simulated the 435 open lines due by 24 December. Each morning from 14 to 24 December at 07:30, the simulation tries to fill every outstanding line due by that day, earliest requested ship date first. It ships only complete baskets from snapshot stock, with no new orders or receipts.

| Lot rule | Baskets shipped | Units shipped with ≤21 days left | Stock lost (purchase cost) |
| --- | ---: | ---: | ---: |
| FEFO without the 21-day check (expired lots skipped) | 307 | 2,016 (`$9,665.50`) | `$108,701.50` |
| Any shippable lot (>21 days, mean of 30 seeded runs) | 282.9 (271–292) | 0 | `$106,815.61` |
| **BasketLoop (FEFO among lots with >21 days left)** | **307** | **0** | **`$103,497.75`** |

Stock lost is the purchase cost of units that were shippable on Monday morning, crossed the 21-day cutoff by 24 December at 07:30 and remained unpicked. The dataset lacks lot receipt dates, so I used random eligible lots as a baseline.

Applying the cutoff saved **$5,203.75** in stock value and avoided shipping 2,016 units with 21 days or less left at dispatch. Of the 93 Gingerbread Cookie packs in lot `7c6c1fec`, BasketLoop used all 93 on Monday. FEFO without the cutoff left 39, and random selection left 66.1 on average.

### Basket allocation

Of the 202 baskets due by Monday, 75 need Candy Canes. These are unreserved, unshipped quantities on open or partially shipped orders with a requested ship date on or before 14 December. The comparison below covers those 75 baskets only.

| Rule | Baskets today | Packs used | Margin | Late baskets left out |
| --- | ---: | ---: | ---: | ---: |
| First come, first served (order placed date) | 39 | 70 | `$1,134.86` | 27 |
| **A** Earliest requested ship date first (EDD) | 39 | 70 | `$1,134.86` | 23 |
| **B** Most baskets today, then most margin | **43** | **69** | `$1,427.07` | 25 |

The Gingerbread House Kit needs one pack of candy canes, while the other two affected basket types need two each. Option B covers all 17 Gingerbread House Kits. Every remaining basket needs two packs, so the last pack can't complete another basket.

Compared with first come, first served, option A leaves four fewer late baskets waiting. Option B adds four baskets and $292.21 in margin over A, while leaving two more late baskets waiting. A basket is late if its requested ship date is before Monday.

Margin is the basket list price minus the purchase cost of its BOM. I used the highest line value per unit for each basket and the unit purchase cost for each component. Margins range from `$3.24` for `PROD008` to `$41.74` for `PROD007`. [The allocation tests](https://github.com/FilippoGalli001/BasketLoop/blob/main/tests/BasketLoop/Test/Allocation.cls) check A and B against the [reference calculation](https://github.com/FilippoGalli001/BasketLoop/blob/main/scripts/reference_allocation.py).

### Startup, reset and API latency

One run of `bash scripts/benchmark.sh --build` on 6 Dec 2026, on Docker with 16 CPUs and 7.2 GiB of memory (`supplychainorchestrator-community:2026.1-1.7.3`, already pulled).

| Step | Measured |
| --- | ---: |
| Docker build from scratch (`--no-cache`, base image already pulled) | 82 s |
| New containers until the Brief API answers (`HTTP 200`) | 9 s |
| New containers until all 4 Monday issues wait for Sam | 20 s |
| `POST /reset` answer / all 4 issues back | 2.7 s / 33 s |
| `GET /api/basketloop/v1/brief` (median / p95 of 50 calls) | 18 ms / 22 ms |
| `GET /api/basketloop/v1/lots/next?item=PART004` (median / p95) | 9 ms / 14 ms |
| `GET /api/basketloop/v1/picklist` (median / p95) | 9 ms / 11 ms |
| Memory once the issues wait: IRIS / web gateway | 632 MiB / 40 MiB |

## Dashboards and API documentation

### IRIS BI

Open **Under the hood** to reach `BasketLoop/Warehouse.dashboard`. Its six widgets cover inventory, late orders, revenue, supplier performance, decisions and humidity.

- **IRIS BI dashboard:** the link in **Under the hood** asks for an IRIS login: `sam` and the demo password `BasketLoopDemo2026` (public on purpose, like the button).

On a local installation, a Management Portal user can also open **Workflow inbox** and **Messages and Visual Trace** to inspect tasks and supplier reminders. These links are hidden from the public demo user.

| Native IRIS BI dashboard (`BasketLoop/Warehouse.dashboard`) | Interactive API docs (`DPI-I-767`, `/api/basketloop/v1/docs/`) |
| --- | --- |
| ![Native IRIS BI dashboard](https://raw.githubusercontent.com/FilippoGalli001/BasketLoop/main/assets/iris-bi-dashboard.png) | ![Interactive OpenAPI docs for DPI-I-767](https://raw.githubusercontent.com/FilippoGalli001/BasketLoop/main/assets/autodocs-dpi-i-767.png) |

The humidity chart shows three hours above 60% at the loading doors in the recorded replay. The closed chocolate room stays at 40%.

![Humidity for the next 72 hours: the zone plan from the loading doors inwards, a summary per zone and the hourly chart](https://raw.githubusercontent.com/FilippoGalli001/BasketLoop/main/assets/humidity-72h.png)

### Power BI

Open [Inbound: who to call](https://github.com/FilippoGalli001/BasketLoop/blob/main/bi/BasketLoop-Inbound.pbix) in Power BI Desktop on Windows. The report includes the initial data and works offline without an ODBC driver. Pick a supplier in **Filter by supplier** and compare late deliveries against the promised and requested dates.

All six suppliers were late on 33.0%–44.4% of deliveries against their promises. Against CrunchCo's requested dates, Prairie Crunch Snacks (40.4%) and Golden Oven Bakery (36.3%) stand apart from the other four (2.6%–10.5%). See the [supplier calculations](https://github.com/FilippoGalli001/BasketLoop/blob/main/scripts/reference_bi.py).

![Power BI report Inbound: who to call](https://raw.githubusercontent.com/FilippoGalli001/BasketLoop/main/bi/inbound-preview.png)

To refresh from a running instance, install **InterSystems IRIS ODBC35** (64-bit) from [InterSystems](https://downloads.intersystems.com/components) or the [community driver distribution](https://github.com/intersystems-community/iris-driver-distribution/tree/main/ODBC/windows). In **Transform data → Edit parameters**, check `IrisHost` and `IrisPort` against the [local settings](#docker). Choose **Refresh**, select **Database** and use the read-only Power BI account listed there. After option C, the *Call first* table shows **Supplier reminded today**.

### Interactive REST documentation

Open the [API explorer](https://178-104-51-245.sslip.io/api/basketloop/v1/docs/) and use **Try it out** on `GET /api/basketloop/v1/lots/next` with `item=PART004`. At the start of the shift the API returns lot `7c6c1fec` with 93 free units and explains why it skipped five earlier lots. After **Pick today**, it returns `258f96f8` and marks the original lot `FULLY_RESERVED`.

## Testing and reproducibility

Run the tests on a fresh, dedicated instance. Some tests change data or recreate containers.

- [Unit tests](https://github.com/FilippoGalli001/BasketLoop/blob/main/tests/run.script) cover 69 methods. Run `zpm "test basketloop"` after a source install. Each test rolls back its transaction, and the risk and weather services pause during the suite.
- [Eleven end-to-end scripts](https://github.com/FilippoGalli001/BasketLoop/tree/main/tests/e2e) cover installation, startup, both Monday paths, Tuesday rollover, concurrent reservations, resets, dashboard data, access permissions and BI. The ODBC check in [bi.sh](https://github.com/FilippoGalli001/BasketLoop/blob/main/tests/e2e/bi.sh) requires the 64-bit Windows driver and otherwise skips that step.
- [Browser tests](https://github.com/FilippoGalli001/BasketLoop/blob/main/tests/page/decisions.mjs) run with `node tests/page/decisions.mjs` after installing Playwright and Chromium. A fake API simulates conflicts, another visitor's actions, network failures and delayed issue closure. The tests also cover keyboard focus and the phone layout, and serve the page as ISO-8859-1 like the standard gateway.
- [Load tests](https://github.com/FilippoGalli001/BasketLoop/blob/main/deploy/loadtest.py) exercise the online deployment. The [Compose override](https://github.com/FilippoGalli001/BasketLoop/blob/main/deploy/docker-compose.demo.yml) binds the gateway and superserver to loopback. [Caddy](https://github.com/FilippoGalli001/BasketLoop/blob/main/deploy/Caddyfile) restricts public routes. A [single Apache process](https://github.com/FilippoGalli001/BasketLoop/blob/main/webgateway/apache-mpm-worker.conf) makes the [gateway connection limit](https://github.com/FilippoGalli001/BasketLoop/blob/main/webgateway/CSP.ini) effective.

To reproduce the warehouse figures without IRIS, install Python with pandas, NumPy and SciPy, then run the [reference scripts](https://github.com/FilippoGalli001/BasketLoop/tree/main/scripts) from the repository root.

```bash
bash scripts/fetch_dataset.sh
python scripts/measure.py data/crunchco
python scripts/reference_allocation.py data/crunchco 2026-12-14
python scripts/reference_dashboard.py data/crunchco
python scripts/reference_humidity.py data
```

For startup and latency measurements run `bash scripts/benchmark.sh --build` on a disposable deployment. It recreates the containers and resets the data.

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `Bind for 0.0.0.0:52773 failed: port is already allocated` | Another IRIS or SCO container uses the port. Stop it, or set other ports in `.env` (`BL_WEB_PORT`, `BL_SUPERSERVER_PORT`) and use them in the URLs. |
| `unknown flag: --wait` | Docker Compose is older than v2.1.1. Update Docker, or run `docker compose up -d --build` and wait until `docker compose ps` shows `basketloop` as `healthy`. |
| The build stops while downloading the CrunchCo CSVs, or on a SHA-256 mismatch | The build downloads an archive of a pinned commit from `github.com`, redirected to `codeload.github.com` ([`scripts/fetch_dataset.sh`](https://github.com/FilippoGalli001/BasketLoop/blob/main/scripts/fetch_dataset.sh)). Check the network or proxy of Docker builds and build again. |
| `401 Unauthorized` with `SuperUser` / `SYS` | The image ships these passwords expired; the build clears the flag. On an instance you installed yourself (IPM), see [Quick start B](#ipm). |
| Pages answer `503`, IRIS logs `License limit exceeded` | The Community Edition license has 8 units. Many new browser sessions on the Management Portal or the IRIS BI portal can use them up. `docker compose restart sco` frees them. |
| The Brief shows fewer than four decisions right after a start or `Reset demo` | SCO raises and analyses the issues from its per-minute task: wait about 30 seconds and reload. |
| Start from scratch | `docker compose down`, then `docker compose up -d --build --wait`. |

## Limitations and declared assumptions

- **Two reference times.** The last recorded delivery was at 09:00 on Friday, 11 December. Of 110 undelivered shipments, 48 were past ETA then, 27 had an ETA after the requested date and 64 met at least one condition. Power BI distinguishes the two kinds of delay. The [dock analysis](https://github.com/FilippoGalli001/BasketLoop/blob/main/scripts/reference_dock.py) checks overdue trucks against Monday at 07:30. Stock changes only when Sam confirms delivery.
- **Weather and storage.** The [dataset notes](https://github.com/FilippoGalli001/BasketLoop/blob/main/data/README.md) document component placement and outdoor air shares of 50% at the doors, 10% at the central racks and 0% in the chocolate room. Replay shifts the recorded Harrisburg week of 20–26 November to 14–20 December. Live and historical Open-Meteo modes are also available.
- **Incoming lots.** Shipment lines lack expiration dates. I use the latest expiry of the same component in stock. For truck `d9882c88` this gives 722 days for Candy Canes, 44 for Peppermint Bark and 47 for Chocolate Covered Pretzels.
- **Mock supplier portal:** Option C's reminder calls a local mock HTTP endpoint inside the Production (`BasketLoop Mock Supplier Portal`) so the outbound REST call appears in Visual Trace without external credentials.
- **Scenario Analysis delta views on repeated resets:** each SCO Scenario Analysis run creates delta views and tables in schema `SAM` owned by `_Ensemble`; repeated `Reset demo` calls leave previous snapshot views behind. On the online demo, [`deploy/nightly-reset.sh`](https://github.com/FilippoGalli001/BasketLoop/blob/main/deploy/nightly-reset.sh) recreates the `sco` container every night so the instance starts clean.
- **Default local credentials:** `SuperUser/SYS` and `bi/bi-readonly` are local Docker defaults; change them (`.env`, `BasketLoop.Setup.BI.SetPassword`) before exposing the app. The online demo deploys behind [`deploy/Caddyfile`](https://github.com/FilippoGalli001/BasketLoop/blob/main/deploy/Caddyfile) with the admin passwords changed from the image's default (`BL_ADMIN_PASSWORD`), superserver port `1972` closed externally, and the least-privilege demo user `sam` (`BasketLoop_Sam` + REST application role `BasketLoop_App`).

## Bonus Table

| Bonus Title | Proof | Added |
| --- | --- | --- |
| Build Your Own Dataset | Warehouse storage zones, component placement, and Harrisburg weather dataset in [`data/basketloop/`](https://github.com/FilippoGalli001/BasketLoop/tree/main/data/basketloop), [`data/weather/`](https://github.com/FilippoGalli001/BasketLoop/tree/main/data/weather), and [`data/README.md`](https://github.com/FilippoGalli001/BasketLoop/blob/main/data/README.md), loaded into custom SCO objects `SC.Data.StorageZone` and `SC.Data.HumidityReading` ([`src/BasketLoop/Setup/Objects.cls`](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Setup/Objects.cls), [`src/BasketLoop/Humidity.cls`](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Humidity.cls)). | + |
| Business Intelligence Visualization | **Power BI** report *"Inbound: who to call"* on SCO data: [`bi/BasketLoop-Inbound.pbix`](https://github.com/FilippoGalli001/BasketLoop/blob/main/bi/BasketLoop-Inbound.pbix) (opens with the data imported) and its source project [`bi/powerbi/`](https://github.com/FilippoGalli001/BasketLoop/tree/main/bi/powerbi) (PBIP: TMDL model, PBIR report). Connects over ODBC (driver *InterSystems IRIS ODBC35*) as the read-only user `bi` to three SQL views ([`src/BasketLoop/Setup/BI.cls`](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Setup/BI.cls)). Pick a supplier to filter every visual, compare `% late vs promised` with `% late vs requested`, and see which overdue truck to call first for today's short component. Preview: [`bi/inbound-preview.png`](https://github.com/FilippoGalli001/BasketLoop/blob/main/bi/inbound-preview.png). Checked by [`tests/e2e/bi.sh`](https://github.com/FilippoGalli001/BasketLoop/blob/main/tests/e2e/bi.sh) against [`scripts/reference_bi.py`](https://github.com/FilippoGalli001/BasketLoop/blob/main/scripts/reference_bi.py). | + |
| Embedded Python | Exact joint basket-allocation solver using `numpy` in `BasketLoop.SAM.Allocation.Optimize` ([`src/BasketLoop/SAM/Allocation.cls`](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/SAM/Allocation.cls)), plus SHA-256-verified dataset fetcher in `BasketLoop.Setup.Install.FetchDatasetPy` ([`src/BasketLoop/Setup/Install.cls`](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Setup/Install.cls)). | + |
| Docker Container Usage | [`Dockerfile`](https://github.com/FilippoGalli001/BasketLoop/blob/main/Dockerfile) (based on `intersystems/supplychainorchestrator-community:2026.1-1.7.3`) and [`docker-compose.yml`](https://github.com/FilippoGalli001/BasketLoop/blob/main/docker-compose.yml); 3-command start in [Quick start](#quick-start). | + |
| IPM Package Deployment | [`basketloop` 1.1.0](https://pm.community.intersystems.com/packages/basketloop/latest/manifest) is in the public IPM registry, published through [Open Exchange](https://openexchange.intersystems.com/package/BasketLoop): `zpm "install basketloop"`. On 13 Dec 2026 I installed 1.0.0 from there on a fresh SCO CE container: the four decisions were waiting for Sam and all 69 unit tests passed. Commands and verification steps in [Quick start](#ipm). Package: [`module.xml`](https://github.com/FilippoGalli001/BasketLoop/blob/main/module.xml) (dependency `isc-supply-chain >=1.7.0`). The source install is checked end to end by [`tests/e2e/ipm.sh`](https://github.com/FilippoGalli001/BasketLoop/blob/main/tests/e2e/ipm.sh); for 1.1.0 it passed on 16 Dec 2026. | + |
| Online Demo | [https://178-104-51-245.sslip.io/](https://178-104-51-245.sslip.io/): click **Sign in as Sam (demo)**; the IRIS BI dashboard asks for `sam` / `BasketLoopDemo2026` (public on purpose). The Brief with `Reset demo`, `/docs/` and the IRIS BI dashboard, on a 2-vCPU, 4 GB Linux server. Deployed with [`deploy/`](https://github.com/FilippoGalli001/BasketLoop/tree/main/deploy): Caddy allowlist (404 before IRIS for everything else), admin passwords changed from the image's default, a fresh container every night at 03:30 UTC, single-process Apache + `Maximum_Server_Connections=6`. Checked from outside with [`deploy/loadtest.py`](https://github.com/FilippoGalli001/BasketLoop/blob/main/deploy/loadtest.py) on 10 Dec 2026: five visitors at once, then twelve new dashboard sessions with 20 REST calls; no request failed, at most 2 license units in use, no `License limit exceeded`. | + |
| Implement an InterSystems Community Idea | Implements [**DPI-I-767 — Automatically Expose Interactive API Documentation**](https://ideas.intersystems.com/ideas/DPI-I-767) (*Community Opportunity*): [`src/BasketLoop/Rest/AutoDocs.cls`](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Rest/AutoDocs.cls) + [`src/BasketLoop/Rest/AutoDocsProjection.cls`](https://github.com/FilippoGalli001/BasketLoop/blob/main/src/BasketLoop/Rest/AutoDocsProjection.cls) automatically expose interactive `/docs/` and `/docs/openapi.json` on compile for both spec-first and legacy `%CSP.REST` classes, letting CrunchCo's warehouse systems test the lot and reservation API live. Unit tests: [`tests/BasketLoop/Test/AutoDocs.cls`](https://github.com/FilippoGalli001/BasketLoop/blob/main/tests/BasketLoop/Test/AutoDocs.cls). | + |
| Find a Bug in Supply Chain Orchestrator | Bug 1: [intersystems-community/sco-bug-reports#15](https://github.com/intersystems-community/sco-bug-reports/issues/15) — KPI description >128 chars silently produces `newIssue: 0` ([`bugs/kpi-description-over-128/`](https://github.com/FilippoGalli001/BasketLoop/tree/main/bugs/kpi-description-over-128)). Bug 2: [intersystems-community/sco-bug-reports#16](https://github.com/intersystems-community/sco-bug-reports/issues/16) — SAM transformation returning an error status is logged as `"completed successfully"` and evaluated on the unchanged snapshot ([`bugs/sam-transformation-error/`](https://github.com/FilippoGalli001/BasketLoop/tree/main/bugs/sam-transformation-error)). | + |
| Complete the Survey | Submitted on 13 Dec 2026. | + |
| First Article on Developer Community | [39 or 43 Christmas Baskets? Building BasketLoop with InterSystems Supply Chain Orchestrator](https://community.intersystems.com/post/39-or-43-christmas-baskets-building-basketloop-intersystems-supply-chain-orchestrator) | + |
| Second Article on Developer Community | — | |
| Video | [Demo video on YouTube (3:29)](https://youtu.be/6fn5iaOuxkE), also as an [MP4 in the v1.1.0 release](https://github.com/FilippoGalli001/BasketLoop/releases/download/v1.1.0/basketloop-demo.mp4). The questions Sam starts with on Monday, what Sam checks and what Sam decides, recorded on the running app. | + |

## Credits and third-party licenses

- **BasketLoop** (internal package `BasketLoop.*`): [MIT License](https://github.com/FilippoGalli001/BasketLoop/blob/main/LICENSE), Copyright (c) 2026 Filippo Galli.
- **AI assistance:** AI coding assistants (Claude and Gemini) helped draft code, tests, and design reviews; I chose the problem and architecture, verified every SCO and IRIS API on the real container, and reviewed every change.
- **Web gateway configuration:** [`webgateway/CSP.conf`](https://github.com/FilippoGalli001/BasketLoop/blob/main/webgateway/CSP.conf) and [`webgateway/CSP.ini`](https://github.com/FilippoGalli001/BasketLoop/blob/main/webgateway/CSP.ini) start from the files in [`intersystems-community/sco-community-setup-example`](https://github.com/intersystems-community/sco-community-setup-example) (commit `6e01194`), MIT License, Copyright (c) 2026 InterSystems Developer Community ([`webgateway/LICENSE-sco-community-setup-example`](https://github.com/FilippoGalli001/BasketLoop/blob/main/webgateway/LICENSE-sco-community-setup-example)); I added the Brief page alias and the connection limits. [`tests/e2e/ipm/CSP.ini`](https://github.com/FilippoGalli001/BasketLoop/blob/main/tests/e2e/ipm/CSP.ini) is the example's file, unchanged (the web gateway of the IPM test).
- **CrunchCo contest dataset:** [`isc-chlangle/sc-developer-contest-setup`](https://github.com/isc-chlangle/sc-developer-contest-setup) (commit `90f15b90705043aab2cd79092db925acc3604a62`), MIT License, Copyright (c) 2026 InterSystems Corporation.
- **Weather data:** [Open-Meteo.com](https://open-meteo.com/), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- **Power BI report:** made with Microsoft Power BI Desktop, which is not shipped with BasketLoop; `bi/powerbi/BasketLoopInbound.Report/StaticResources/SharedResources/BaseThemes/CY26SU02.json` is Power BI's built-in base theme, saved by Power BI Desktop with the project.
- **Storage humidity guidance:** [GCCF Commodity Storage & Handling Manual, Candy (revised 2024)](https://www.gcca.org/wp-content/uploads/2024/07/Candy-2024.pdf), Global Cold Chain Alliance.
