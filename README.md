# BasketLoop

> **TL;DR** — It's Monday at 07:30. Sam has 70 Candy Canes. Of the 202 gift baskets due by tonight, 75 need Candy Canes, and together they need 133 units.
>
> I built BasketLoop on InterSystems Supply Chain Orchestrator 2026.1 CE to help Sam decide which baskets to reserve. Serving the earliest requested ship dates first covers **39 baskets**. Maximizing the basket count covers **43** and adds **$292.21 in margin**, but two more already-late baskets have to wait.
>
> What if the overdue truck is already at the dock? Confirming its arrival brings the stock to **510 Candy Canes**. SCO closes the shortage automatically.

[Try the live demo](https://178-104-51-245.sslip.io/) · [Watch the demo (3:18)](https://youtu.be/hODNpmxNHRM) · [Run locally](#quick-start) · [Measured results](#measured) · [Technology bonuses](#bonus-table) · [Architecture](#architecture)

**Try the delivery first.** Click **Sign in as Sam (demo)**. Compare A and B on the Candy Canes card without choosing either. On the truck card, click **Choose** next to **Confirm at the dock**. Watch the shortage close as SCO updates the stock.

The demo is shared. These numbers describe the start of Monday's shift. **Reset demo** restarts the shift for everyone.

![Sam's Monday briefing with four SCO decisions and the components needed for each gift basket](assets/brief-monday.png)

The shortage and the truck are two of four SCO issues on the page. The other two are a gingerbread lot that reaches the 21-day shelf-life cutoff at 16:46 and humid air ahead for the racks by the loading doors. Behind the page, on `2026.1-1.7.3` with the CrunchCo dataset: custom SCO objects, Business KPIs, BPL issue analysis with Workflow, Scenario Analysis with Embedded Python (`numpy`), an Interoperability Production, IRIS BI, a REST API with automatic interactive docs (Community Idea `DPI-I-767`) and a Power BI report.

---

## Bonus Table

| Bonus Title | Proof | Added |
| --- | --- | --- |
| Build Your Own Dataset | Warehouse storage zones, component placement, and Harrisburg weather dataset in [`data/basketloop/`](data/basketloop/), [`data/weather/`](data/weather/), and [`data/README.md`](data/README.md), loaded into custom SCO objects `SC.Data.StorageZone` and `SC.Data.HumidityReading` ([`src/BasketLoop/Setup/Objects.cls`](src/BasketLoop/Setup/Objects.cls), [`src/BasketLoop/Humidity.cls`](src/BasketLoop/Humidity.cls)). | + |
| Business Intelligence Visualization | **Power BI** report *"Inbound: who to call"* on SCO data: [`bi/BasketLoop-Inbound.pbix`](bi/BasketLoop-Inbound.pbix) (opens with the data imported) and its source project [`bi/powerbi/`](bi/powerbi/) (PBIP: TMDL model, PBIR report). Connects over ODBC (driver *InterSystems IRIS ODBC35*) as the read-only user `bi` to three SQL views ([`src/BasketLoop/Setup/BI.cls`](src/BasketLoop/Setup/BI.cls)). Pick a supplier to filter every visual, compare `% late vs promised` with `% late vs requested`, and see which overdue truck to call first for today's short component. Preview: [`bi/inbound-preview.png`](bi/inbound-preview.png). Checked by [`tests/e2e/bi.sh`](tests/e2e/bi.sh) against [`scripts/reference_bi.py`](scripts/reference_bi.py). | + |
| Embedded Python | Exact joint basket-allocation solver using `numpy` in `BasketLoop.SAM.Allocation.Optimize` ([`src/BasketLoop/SAM/Allocation.cls`](src/BasketLoop/SAM/Allocation.cls)), plus SHA-256-verified dataset fetcher in `BasketLoop.Setup.Install.FetchDatasetPy` ([`src/BasketLoop/Setup/Install.cls`](src/BasketLoop/Setup/Install.cls)). | + |
| Docker Container Usage | [`Dockerfile`](Dockerfile) (based on `intersystems/supplychainorchestrator-community:2026.1-1.7.3`) and [`docker-compose.yml`](docker-compose.yml); 3-command start in [Quick start](#quick-start). | + |
| IPM Package Deployment | [`module.xml`](module.xml) (`basketloop 1.0.0`, dependency `isc-supply-chain >=1.7.0`), install command and verification steps in [Quick start](#b-ipm-zpm-package-on-a-clean-sco-ce-20261-instance), verified end to end on a fresh SCO CE container by [`tests/e2e/ipm.sh`](tests/e2e/ipm.sh). | |
| Online Demo | [https://178-104-51-245.sslip.io/](https://178-104-51-245.sslip.io/): click **Sign in as Sam (demo)**; the IRIS BI dashboard asks for `sam` / `BasketLoopDemo2026` (public on purpose). The Brief with `Reset demo`, `/docs/` and the IRIS BI dashboard, on a 2-vCPU, 4 GB Linux server. Deployed with [`deploy/`](deploy/): Caddy allowlist (404 before IRIS for everything else), admin passwords changed from the image's default, a fresh container every night at 03:30 UTC, single-process Apache + `Maximum_Server_Connections=6`. Checked from outside with [`deploy/loadtest.py`](deploy/loadtest.py) on 10 Dec 2026: five visitors at once, then twelve new dashboard sessions with 20 REST calls; no request failed, at most 2 license units in use, no `License limit exceeded`. | + |
| Implement an InterSystems Community Idea | Implements [**DPI-I-767 — Automatically Expose Interactive API Documentation**](https://ideas.intersystems.com/ideas/DPI-I-767) (*Community Opportunity*): [`src/BasketLoop/Rest/AutoDocs.cls`](src/BasketLoop/Rest/AutoDocs.cls) + [`src/BasketLoop/Rest/AutoDocsProjection.cls`](src/BasketLoop/Rest/AutoDocsProjection.cls) automatically expose interactive `/docs/` and `/docs/openapi.json` on compile for both spec-first and legacy `%CSP.REST` classes, letting CrunchCo's warehouse systems test Task 2's lot/reservation API live. Unit tests: [`tests/BasketLoop/Test/AutoDocs.cls`](tests/BasketLoop/Test/AutoDocs.cls). | + |
| Find a Bug in Supply Chain Orchestrator | Bug 1: [intersystems-community/sco-bug-reports#15](https://github.com/intersystems-community/sco-bug-reports/issues/15) — KPI description >128 chars silently produces `newIssue: 0` ([`bugs/kpi-description-over-128/`](bugs/kpi-description-over-128/)). Bug 2: [intersystems-community/sco-bug-reports#16](https://github.com/intersystems-community/sco-bug-reports/issues/16) — SAM transformation returning an error status is logged as `"completed successfully"` and evaluated on the unchanged snapshot ([`bugs/sam-transformation-error/`](bugs/sam-transformation-error/)). | + |
| Complete the Survey | — | |
| First Article on Developer Community | — | |
| Second Article on Developer Community | — | |
| Video | [Demo video on YouTube (3:18)](https://youtu.be/hODNpmxNHRM), also as an [MP4 in the v1.0.0 release](https://github.com/FilippoGalli001/BasketLoop/releases/download/v1.0.0/basketloop-demo.mp4). The questions Sam starts with on Monday, what Sam checks and what Sam decides, recorded on the running app. | + |

---

## For judges: two minutes

### Option 1 — Online demo (no install)

- **URL:** [https://178-104-51-245.sslip.io/](https://178-104-51-245.sslip.io/) (opens the Brief page). The data go back to Monday 07:30 every night at 03:30 UTC; `Reset demo` does the same at any time.
- **Sign in:** click **Sign in as Sam (demo)** on the login box. The demo user `sam` can use BasketLoop's API (read, decide, Reset demo) and open the IRIS BI dashboard, nothing else: no Management Portal, no SQL, no SCO API.
- **Interactive API docs (`DPI-I-767`):** [https://178-104-51-245.sslip.io/api/basketloop/v1/docs/](https://178-104-51-245.sslip.io/api/basketloop/v1/docs/)
- **IRIS BI dashboard:** the link in **Under the hood** asks for an IRIS login: `sam` and the demo password `BasketLoopDemo2026` (public on purpose, like the button).
- **Power BI report:** a desktop file, so it is not part of the online demo: open [`bi/BasketLoop-Inbound.pbix`](bi/BasketLoop-Inbound.pbix) in Power BI Desktop (data included) or see the preview below.

### Option 2 — Local Docker (three commands)

Requires Docker with Compose v2.1.1 or later, about 8 GB of free disk (`docker images` on Docker Desktop: 6.93 GB for the BasketLoop image, which includes SCO's, and 0.48 GB for the web gateway), free ports 52773 and 1972, and internet access during the build (IPM and the CrunchCo CSVs are downloaded). Once the issues are ready, the two containers use 632 MiB (IRIS) and 40 MiB (web gateway) of memory (`scripts/benchmark.sh`). Tested on Docker Desktop for Windows and on Linux: the online demo server (Ubuntu 24.04, Docker 27.5 with Compose v2.32, 2 vCPUs, 3.7 GiB for Docker), where `scripts/benchmark.sh --build` measured 192 s for the build from scratch and 35 s from the start until the 4 issues wait for Sam.

```bash
git clone https://github.com/FilippoGalli001/BasketLoop.git
cd BasketLoop
docker compose up -d --build --wait
```

`--wait` (Docker Compose v2.1.1 or later) returns once SCO is healthy and the web gateway is running. SCO then analyses the four Monday issues: they reach Sam about 20 seconds after the start (35 s on the 2-vCPU demo server); open **`http://localhost:52773/brief/`** and sign in with **`SuperUser` / `SYS`**.

Power BI report (Windows, Power BI Desktop): [`bi/BasketLoop-Inbound.pbix`](bi/BasketLoop-Inbound.pbix) opens and filters **without any driver**, with the data of a fresh start already inside. The ODBC driver is needed only to **Refresh** from your running instance: *InterSystems IRIS ODBC35* (64-bit) from the [InterSystems components download page](https://downloads.intersystems.com/components), or, without an InterSystems account, from the courtesy copy in [`intersystems-community/iris-driver-distribution`](https://github.com/intersystems-community/iris-driver-distribution/tree/main/ODBC/windows). Open `bi/BasketLoop-Inbound.pbix`, verify **Transform data → Edit parameters** (`IrisHost` `127.0.0.1`, `IrisPort` `1972` or your `BL_SUPERSERVER_PORT`), then click **Refresh**; when prompted for credentials, choose **Database** and enter `bi` / `bi-readonly`.

### Six steps to test the closed loop

The sentence at the top of the page is built from the live state. After `Reset demo` it reads: *"4 decisions wait for you. 202 baskets are due by tonight; 75 of them need Candy Canes (12 ct), which is short. Humidity in "Racks by the loading doors" goes above 60% on Tue 15 Dec 08:00 (peak 62.4%), with 2,480 sensitive units stored there."* It changes after every decision.

1. **Read the four KPIs at the top:** they come from SCO KPIs evaluated on the **business clock** (Monday 14 Dec 2026, 07:30; dataset snapshot is Friday 11 Dec 2026):
   - **51.2%** expiring inventory (`$353,923.00` of `$691,458.25`: lots not yet expired with 21 days of shelf life or less, against all lots including `$34,520.50` already expired; SCO's integer KPI rounds this up to `52`),
   - **134** late sales orders (open or partly shipped, units still to ship, requested ship date before Monday; order value `$13,622.28`; 16 more orders still say `PartialShip` although every line has shipped, so they are not counted; `scripts/reference_dashboard.py`),
   - **40.4%** supplier late deliveries vs promised date (`673` of `1,667` delivered shipments; SCO rounds up to `41`),
   - **62.4% RH** peak zone humidity in the next 72 hours (racks by the loading doors).
2. **First path, the truck is at the dock:** compare **A** and **B** on the shortage card without choosing either, then click **Choose** next to **Confirm at the dock** on the truck card. The app receives the 3 lots of truck `d9882c88` (`440` Candy Canes, `370` Peppermint Bark, `60` Chocolate Covered Pretzels) and closes the truck issue. Shippable Candy Canes go from `70` to `510` against `133` needed, and at the KPI update that follows SCO closes the shortage issue **by itself** (`resolutionType = noLongerValid`). Nothing is reserved. Then click **Reset demo**: the second path starts again from Monday `07:30`.
3. **Second path, the truck is not there:** decide on the cards in this order:
   - **Lots leaving the 21-day window:** 93 units of Gingerbread Cookies (`PART004`, lot `7c6c1fec`, `$418.50`) reach the 21-day cutoff at **16:46 today**. Click **Pick today** → the BPL resumes from the Workflow task, reserves **47** open `PROD001`/`PROD008` lines, each with its whole BOM in one transaction, and closes the issue. The **Next-lot API** tab switches automatically from `7c6c1fec` to `258f96f8` (marking `7c6c1fec` as `FULLY_RESERVED`), and the **Pick list** tab lists what to take from the shelf, lot by lot, with a **Print pick list** button.
   - **Components short for today (Scenario Analysis):** orders due by Monday need **133** Candy Canes (`PART001`) against **70** shippable on hand. SCO's Scenario Analysis compares three actionable options on isolated snapshots: **A** oldest orders first (`39` baskets, `$1,134.86` margin, `23` late baskets left out), **B** most baskets & margin (`43` baskets, `$1,427.07` margin, `25` late baskets left out — computed with Embedded Python + `numpy`), and **C** oldest first + REST reminder to the nearest overdue truck (`d9882c88`, Cocoa Ridge Chocolatiers, 440 Candy Canes). Pick **B** or **C** — the call action writes real reservations (and, for C, sends a REST call to the mock supplier portal visible in **Visual Trace**). After **C**, SCO closes the truck issue by itself too: its supplier was reminded today.
   - **Humid zones in the next 72 hours:** racks by the loading doors hit **62.4% RH** on Tuesday at `08:00` (above the 60% GCCA limit). Click **Move to Chocolate room (closed)** → moves `2,480` sensitive shippable units (`70` Candy Canes + `2,410` Peppermint Bark, `$14,635.00`) to the closed room (max `40.0% RH`) and closes the issue. (On the first path, the Candy Canes and Peppermint Bark received from the truck are stored in the same racks and move with them.)
4. **Open the tabs under the cards:**
   - **Baskets & BOM:** the 8 gift baskets with the units due by tonight, their margin and status; click a basket for its BOM. *Due by tonight* = order lines of open or partially shipped orders with requested ship date ≤ Monday 14 Dec, not yet shipped and not reserved (the same lines as the shortage issue). After `Reset demo`: `202` due, `75` of them short of Candy Canes (`70` free shippable units, `133` needed; `70` on hand, below SCO's inventory threshold of `700`–`2,430`), with `9` overdue trucks carrying `2,198` Candy Canes, the nearest `d9882c88` expected Wed 16 Dec 07:30 with the supplier's usual delay (`scripts/reference_baskets.py`).
   - **Humidity, next 72 h:** hourly relative humidity of the outdoor air and the three storage zones, with the 50% and 60% lines; the racks by the loading doors go above 60% for `3` hours, peak `62.4%` on Tue 15 Dec 08:00 (`scripts/reference_humidity.py`). Arrow keys move along the hours; the readings are also available as a table.

![Humidity next 72 hours chart and zone summary](assets/humidity-72h.png)

5. **Check the native IRIS tools** from the **Under the hood** row, **and the Power BI report**:
   - **IRIS BI dashboard:** `BasketLoop/Warehouse.dashboard` (6 widgets on business-clock cubes + SCO's `SupplyShipmentCube`).
   - **API docs (`DPI-I-767`):** `/api/basketloop/v1/docs/` — interactive OpenAPI explorer generated automatically on compile, with live **Try it out**.
   - **Workflow inbox** and **Messages and Visual Trace** (local Docker, Management Portal login; hidden for users without `%Ens_Portal:U` such as `sam`): verify that every decision is a standard SCO Workflow task and every weather fetch / supplier reminder is traced in the Production.
   - **Power BI (`bi/BasketLoop-Inbound.pbix`):** pick a supplier in *Filter by supplier*, inspect the disjoint late-truck categories (`Both`, `Past ETA only`, `Expected late only`) and compare `% late vs promised` against `% late vs requested`. After a decision in the page, click **Refresh**: the *Call first* table updates with Sam's decision (for example `Supplier reminded today`).
6. **Click `Reset demo`:** reservations, received lots, Workflow tasks, weather mode and the 4 SCO issues go back to Monday `07:30`; the 4 issues are ready again after about 30 seconds (`scripts/benchmark.sh`).

### Views at a glance

| Native IRIS BI dashboard (`BasketLoop/Warehouse.dashboard`) | Interactive API docs (`DPI-I-767`, `/api/basketloop/v1/docs/`) |
| --- | --- |
| ![Native IRIS BI dashboard](assets/iris-bi-dashboard.png) | ![Interactive OpenAPI docs for DPI-I-767](assets/autodocs-dpi-i-767.png) |

**External BI — Power BI Desktop (`bi/BasketLoop-Inbound.pbix`):**

![Power BI report Inbound: who to call](bi/inbound-preview.png)

---

## How this maps to the contest tasks and judging criteria

### Contest tasks

| Task | SCO / IRIS features used | Where to check |
| --- | --- | --- |
| **1. Supplier Performance KPI** | `SupplyShipmentCube` (native SCO cube), Business KPIs (`SupplierLateVsCommitted`, `SupplierLateVsRequested`, `InboundNotArrivedLateVsRequested`), SQL views (`BasketLoop_BI.*`) | [`src/BasketLoop/Setup/Kpis.cls`](src/BasketLoop/Setup/Kpis.cls), IRIS BI widget `Suppliers`, Power BI report `Inbound: who to call` ([`bi/`](bi/)) |
| **2. Next-Expiring Lot API** | `SC.Data.ProductInventory`, custom `SC.Data.Reservation`, spec-first IRIS REST (`%REST.Spec`), automatic `/docs` (`DPI-I-767`) | [`src/BasketLoop/Lots.cls`](src/BasketLoop/Lots.cls), [`src/BasketLoop/API/spec.cls`](src/BasketLoop/API/spec.cls), `GET /api/basketloop/v1/lots/next`, `/api/basketloop/v1/docs/` |
| **3. Humidity Alerts** | Interoperability Production (`BasketLoop Weather` BS + `BasketLoop Open-Meteo` BO), custom SCO objects (`HumidityReading`, `StorageZone`, `RiskItem`) via `scmodel`, `BLHumidityCube`, Business KPIs (`ZoneHumidityNext72h`, `HumidityRiskNext72h`), BPL + Workflow | [`src/BasketLoop/Weather/`](src/BasketLoop/Weather/), [`src/BasketLoop/Humidity.cls`](src/BasketLoop/Humidity.cls), [`src/BasketLoop/BP/HumidityAnalysis.cls`](src/BasketLoop/BP/HumidityAnalysis.cls) |
| **4. Warehouse Dashboard** | Custom business-clock cubes (`BLInventoryCube`, `BLOrderCube`, `BLRevenueCube`, `BLRiskCube`, `BLHumidityCube`), SCO Business KPIs, native IRIS BI dashboard, Brief operational UI, external BI in Power BI | [`src/BasketLoop/Setup/Dashboards.cls`](src/BasketLoop/Setup/Dashboards.cls), [`webgateway/brief/index.html`](webgateway/brief/index.html), [`bi/BasketLoop-Inbound.pbix`](bi/BasketLoop-Inbound.pbix) |

### Judging criteria

| Criterion | Evidence in this repository |
| --- | --- |
| **Complexity** | Full native SCO closed loop: 4 custom objects created via `scmodel`, 5 custom analytics cubes, 11 Business KPIs (4 issue-generating), 11 Production hosts, 4 BPL issue-analysis processes, Scenario Analysis (SAM) template with Embedded Python (`numpy`) optimization and live call action, Workflow approvals, self-closing `noLongerValid` issues + episode rollover working around SCO bug #9, automatic `/docs` via `%Projection.AbstractProjection` (`DPI-I-767`), and a Power BI report over ODBC on read-only SQL views. |
| **Clarity of Instructions** | Identical TL;DR on GitHub and Open Exchange, 3-command Docker start, documented IPM install in `%SYS` with explicit verification steps, and a 2-minute judge walkthrough above. |
| **Developer Experience** | Zero API keys needed; CrunchCo CSVs fetched automatically from a pinned commit with SHA-256 verification (`data/crunchco.sha256`); interactive `/docs` explorer; **69** `%UnitTest` methods + **11** end-to-end test scripts (`tests/e2e/*.sh`); every public number backed by versioned scripts (`scripts/measure.py`, `scripts/reference_*.py`, `scripts/benchmark.sh`). |
| **Applicability** | BOM-driven assemble-to-order model using real unit costs (`purchaseOrderLines`) and basket prices (`salesOrderLines`) from the dataset; `BasketLoop.Rest.AutoDocs` + `AutoDocsProjection` tested on a spec-first REST application (this one) and on a legacy `%CSP.REST` class (unit tests). |
| **Usability** | One Monday morning screen: a sentence that sums up the live state, 4 aggregate decisions instead of 27 per-shipment alerts, the baskets with their BOM, a 72-hour humidity chart, a printable pick list by lot (with line-level toggle), per-card progress while SCO applies choices, light and dark themes, and one-click `Reset demo`. |

---

## Architecture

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

In words: the install loads the CSVs and my dataset into SCO; the risk engine and the weather service turn them into risk records and cubes; SCO's KPIs open one issue per risk; a BPL (or Scenario Analysis) writes cause, impact and options and waits for Sam in Workflow; Sam's choice runs an action, the engine recomputes, and SCO closes the issue. Power BI reads three SQL views over ODBC as a read-only user; the Brief page calls the REST API.

### Why the design looks the way it does

- **BOM at the center:** `productInventory.csv` holds zero finished gift baskets (`PROD001`–`PROD008`), only the 16 raw components (`PART001`–`PART016`). Every reservation (`BasketLoop.Reservations`) reserves the **entire BOM** of an order line in one transaction (`TSTART`/`TCOMMIT`), so half-assembled baskets are never created and the same unit is never reserved twice across decisions.
- **Business clock (`BasketLoop.Clock`):** the CrunchCo snapshot ends Friday 11 Dec 2026 (`09:00` last delivery) and SCO's built-in cubes compare dates against `$HOROLOG` (system date) with a 7-day expiry bucket. I built five custom cubes evaluated at **Monday 14 Dec 2026, 07:30** with the contest's **21-day** shelf-life rule, while keeping SCO's native `SupplyShipmentCube` for historical supplier delivery rates.
- **Aggregate risk objects instead of per-record alert floods:** an issue KPI on raw shipments generates one issue per shipment: 27 issues for the 27 shipments expected later than requested (`scripts/reference_bi.py`). The engine computes aggregate `SC.Data.RiskItem` records (`LotAtRisk`, `ComponentShortage`, `DockCheckIn`, `HumidityRisk`), so SCO's native `KPI → Issue → Analysis → Workflow → noLongerValid` pipeline still drives everything, but Sam faces **4 decisions** on Monday morning. When a risk reopens on a later day after its issue was closed, the engine opens a new episode (`DOCK-PART001~2`) to work around SCO's closed-issue suppression ([`sco-bug-reports#9`](https://github.com/intersystems-community/sco-bug-reports/issues/9)).
- **Real costs and real supplier signal from the CSVs:** `purchaseOrderLines.Value / Quantity` gives one unit purchase cost per component (`$2.50`–`$12.00`) and `salesOrderLines.Value / Quantity` the basket list prices (`$29.99`–`$89.99`; margins from `$3.24` on `PROD008` to `$41.74` on `PROD007`, [`scripts/reference_allocation.py`](scripts/reference_allocation.py)). On delivered supply shipments, all six suppliers are 33.0%–44.4% late against their *promised* date, whereas against CrunchCo's *requested* date **Prairie Crunch Snacks (40.4%)** and **Golden Oven Bakery (36.3%)** stand apart from the other four (**2.6%–10.5%**, [`scripts/reference_bi.py`](scripts/reference_bi.py)): they promise dates without a buffer before the requested date.
- **Humidity physics and thresholds:** mixing heated indoor air (`18 °C`, `40% RH`) with cold saturated outdoor air (`1.2 °C`, `100% RH`) near loading doors (50% outdoor air share) yields `9.6 °C` and **`62.4% RH`** (vapour pressures mixed, saturation from the Magnus formula with WMO coefficients; [`scripts/reference_humidity.py`](scripts/reference_humidity.py)). Thresholds follow the [GCCF Commodity Storage & Handling Manual, Candy (revised 2024)](https://www.gcca.org/wp-content/uploads/2024/07/Candy-2024.pdf), which keeps candy preferably at 40 to 50% RH and at no time above 60%: watching above `50% RH`, alarm above `60% RH` (packaging excluded).
- **External BI (Power BI over ODBC):** the report connects as a dedicated read-only user `bi` with `SELECT` granted **only** on the three `BasketLoop_BI.*` views (`LateInbound`, `CallFirst`, `SupplierScorecard`); every number in the report comes from these views, and each view's definition sits next to it in `BasketLoop.Setup.BI`. The connection uses two Power Query parameters (`IrisHost`, `IrisPort`), so the same file works against any instance. Power BI's ODBC connector imports the data: **Refresh** reloads it after Sam's decisions.
- **Automatic Interactive API Documentation (`DPI-I-767`):** `BasketLoop.Rest.AutoDocs` + `BasketLoop.Rest.AutoDocsProjection` implement [InterSystems Idea DPI-I-767](https://ideas.intersystems.com/ideas/DPI-I-767) (*Community Opportunity*). Adding one `Projection` line to a REST class automatically enables a read-only `/docs/` explorer and `/docs/openapi.json` whenever the class compiles (and cleans up on delete), using `%REST.Spec` for spec-first apps and IRIS's built-in OpenAPI generator for legacy `%CSP.REST` apps. For CrunchCo, this gives warehouse IT and scanner/WMS integrators a zero-setup interactive page to test Task 2's lot and reservation endpoints live without reading IRIS classes.

---

## Measured

Every number below is produced by a versioned script in this repository on the CrunchCo dataset (snapshot Friday 11 Dec 2026, business clock Monday 14 Dec 2026, 07:30). Run `python scripts/measure.py data/crunchco` for Tables 1 and 2, and `bash scripts/benchmark.sh --build` for Table 3 (it recreates the containers, so the data go back to Monday 07:30).

### 1. Picking rule: Monday 14 to Thursday 24 Dec (`435` open lines due by 24 Dec)

Every morning at `07:30`, open lines (`Open` or `PartialShip`, unshipped residual) due by that day are picked, oldest first; a line ships only when every component of its BOM is available. Only the stock on hand at the snapshot counts (in the app a truck becomes stock once Sam confirms it at the dock) and no new orders come in: the same for every rule.

| Lot rule | Baskets shipped | Units shipped with ≤21 days left | Stock lost (purchase cost) |
| --- | ---: | ---: | ---: |
| FEFO without the 21-day check (expired lots skipped) | 307 | 2,016 (`$9,665.50`) | `$108,701.50` |
| Any shippable lot (>21 days, mean of 30 seeded runs) | 282.9 (271–292) | 0 | `$106,815.61` |
| **BasketLoop (FEFO among lots with >21 days left)** | **307** | **0** | **`$103,497.75`** |

- *Stock lost:* units shippable on Monday `07:30` that drop to ≤21 days by Thursday 24 Dec `07:30` and were never picked (valued at purchase order unit cost). The CSVs have no lot receipt date, so random shippable lot replaces FIFO as the order baseline.
- Without the 21-day check, FEFO ships `2,016` units with 21 days of shelf life or less left on the day they are picked (against CrunchCo's 3-week shipping rule), leaving lots in the 21–31 day band untouched until they also cross the 21-day line (`$5,203.75` more stock lost).
- The 93 Gingerbread Cookie packs crossing the 21-day line on Monday at `16:46` (`7c6c1fec`): **0 left** under BasketLoop (all used Monday morning), **39 left** under FEFO without the 21-day check, and **66.1 left** on average under random shippable lot. About `$103k` still crosses the 21-day line before Christmas regardless of picking order — for that stock, the decision is clearance, not picking.

### 2. Allocation of Monday's Candy Canes (`75` lines due by Monday: `133` wanted, `70` shippable)

Scope: unshipped open lines with requested ship date ≤ Monday 14 Dec 2026 (`scripts/reference_allocation.py`). Options **A** and **B** match what SCO's Scenario Analysis computes in the app (verified by unit test `BasketLoop.Test.Allocation`).

| Rule | Baskets today | Margin | Late baskets left out |
| --- | ---: | ---: | ---: |
| First come, first served (order placed date) | 39 | `$1,134.86` | 27 |
| **A:** oldest requested ship date first (EDD) | 39 | `$1,134.86` | 23 |
| **B:** most baskets today, then most margin | 43 | `$1,427.07` | 25 |

- *Late:* requested ship date before Monday 14 Dec. *Margin:* basket list price minus BOM purchase cost.
- Option **A** matches FCFS in baskets and margin while leaving **4 fewer** already-late baskets out. Option **B** ships **4 more** baskets and **`$292.21`** more margin at the cost of **2 more** late baskets waiting for the overdue trucks. Sam chooses.

### 3. Startup, reset, and API latency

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

---

## Quick start

### A. Docker (recommended)

```bash
git clone https://github.com/FilippoGalli001/BasketLoop.git
cd BasketLoop
docker compose up -d --build --wait
```

During the build, [`scripts/fetch_dataset.sh`](scripts/fetch_dataset.sh) downloads the 17 CrunchCo CSVs from commit `90f15b90705043aab2cd79092db925acc3604a62` of [`isc-chlangle/sc-developer-contest-setup`](https://github.com/isc-chlangle/sc-developer-contest-setup), checks every file against [`data/crunchco.sha256`](data/crunchco.sha256); then [`iris.script`](iris.script) and `BasketLoop.Setup.Install` load the dataset (including `BOM.csv`), build all 13 cubes (8 SCO + 5 business-clock), configures the Production, Scenario Analysis template, 11 KPIs, IRIS BI dashboard, and `/docs`.

Default local ports (override via `.env` with `BL_WEB_PORT`, `BL_SUPERSERVER_PORT`; the scripts in `tests/e2e/` and `scripts/` read the same variables):

| Service | URL | Credentials |
| --- | --- | --- |
| **BasketLoop UI** | `http://localhost:52773/brief/` | `SuperUser` / `SYS` |
| **Interactive API Docs (`DPI-I-767`)** | `http://localhost:52773/api/basketloop/v1/docs/` | No login to browse; `SuperUser` / `SYS` for Try it out |
| **IRIS BI Dashboard** | `http://localhost:52773/csp/basketloop/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=BasketLoop/Warehouse.dashboard` | `SuperUser` / `SYS` |
| **Workflow Inbox** | `http://localhost:52773/csp/sc/EnsPortal.WFWorklist.zen?$NAMESPACE=SC` | `SuperUser` / `SYS` |
| **Power BI report (ODBC)** | [`bi/BasketLoop-Inbound.pbix`](bi/BasketLoop-Inbound.pbix): server `127.0.0.1`, port `1972` (superserver) | `bi` / `bi-readonly` (read-only, three views) |

To stop and remove the containers:

```bash
docker compose down
```

### B. IPM (ZPM) package on a clean SCO CE 2026.1 instance

The `supplychainorchestrator-community:2026.1-1.7.3` image does not ship IPM preinstalled, and installing IPM directly in the `SC` namespace fails on IRIS 2026.1 (`'Name' key value of 'zpm' was not found`). Install IPM in **`%SYS`** and map it globally first (this is what [`ipm.script`](ipm.script) does):

```objectscript
// 1. In %SYS: install IPM 0.10.10 and map it to every namespace
zn "%SYS"
set p("Description") = "Outbound HTTPS"
do:'##class(Security.SSLConfigs).Exists("BasketLoop.SSL") ##class(Security.SSLConfigs).Create("BasketLoop.SSL", .p)
set r = ##class(%Net.HttpRequest).%New(), r.Server = "pm.community.intersystems.com", r.Https = 1, r.SSLConfiguration = "BasketLoop.SSL"
do r.Get("/packages/zpm/0.10.10/installer")
do $system.OBJ.LoadStream(r.HttpResponse.Data, "c")
zpm "enable -map -globally"

// 2. In SC: install basketloop from a clone of this repository that the IRIS process can read (inside the container)
zn "SC"
zpm "load /path/to/BasketLoop"
```

Before compiling the cubes, the package creates the 4 custom SCO objects; on activation it fetches the CrunchCo CSVs and checks them against their SHA-256 (`BasketLoop.Setup.Install.EnsureDataset`), then builds the cubes, KPIs and dashboard, adds its hosts to SCO's running production and copies the Brief page to `/csp/basketloop/index.html`. Open the page through your web gateway; it asks for the IRIS user and password. The 4 issues of Monday reach Sam by themselves once the install ends, without a restart.

The package expects a clean instance: it loads the CrunchCo dataset only if `SC` holds no products, and its numbers and tests are CrunchCo's. What it changes on the instance:
- SCO's two scheduled tasks are suspended during the install and resumed after it;
- the "change password at next login" flag of `SuperUser`, `_SYSTEM` and `Admin` is cleared (with the flag set, REST calls with the default password answer 401);
- web applications `/csp/basketloop`, `/api/basketloop/v1` and `/api/basketloop/v1/docs/`, the resource `BasketLoop_API`, the Workflow role `BasketLoop Sam`, the read-only SQL user `bi`;
- 11 hosts in SCO's production;
- **Reset demo** (the button, `POST /api/basketloop/v1/reset`) deletes every SCO issue and issue analysis in `SC`, every reservation and received lot, and clears the reservation and status fields of the inventory: use it on a demo instance only.

**How to verify the IPM installation succeeded:**

```objectscript
zn "SC"
// 1. basketloop 1.0.0 next to isc-supply-chain 1.7.3
zpm "list"
// 2. Run the unit tests of the package
zpm "test basketloop"
// Expected: "Methods: 69 total, 69 passed, 0 failed"
```

And from the shell (adjust host/port to your SCO web gateway):

```bash
curl -s http://localhost:52773/api/basketloop/v1/docs/openapi.json | grep '"DPI-I-767"'
curl -s -u SuperUser:SYS "http://localhost:52773/api/basketloop/v1/lots/next?item=PART004"
```

Expected: `7c6c1fec-05e8-4c04-864c-c1be8d6d942e` (`93` free units, pick by `2026-12-14 16:46:00`) with `5` skipped lots.

[`tests/e2e/ipm.sh`](tests/e2e/ipm.sh) runs all of the above on a fresh SCO CE container with the standard web gateway (none of the Docker setup of this repository), then checks the 4 issues waiting for Sam, the Brief page and the IRIS BI dashboard.

---

## Testing and reproducibility

- **Unit tests (69 methods):** [`tests/run.script`](tests/run.script) (or `zpm "test basketloop"`), covering allocation (`Allocation`), reservations & no-double-count (`Reservations`), next-expiring lot API (`Lots`), the baskets view and the 72-hour humidity series (`Baskets`), dock arrivals, risk episodes and issues closed by mistake (`Dock`), humidity psychrometrics (`Humidity`), IRIS BI pivots & KPIs (`Dashboard`), BI SQL views & least-privilege `bi` user (`BI`), automatic `/docs` on both spec-first and legacy `%CSP.REST` classes (`AutoDocs`), and setup invariants (`Setup`). They run on the live data, each test in a transaction that is rolled back, so run them on a fresh container or after `Reset demo`; while they run, the risk and weather services pause.
- **End-to-end scripts (11 scripts in [`tests/e2e/`](tests/e2e/)):** `flows.sh` (both Monday paths + Tuesday episode rollover), `api.sh` (Task 2 + AutoDocs, including two simultaneous reservations of the same line), `humidity.sh`, `dashboard.sh`, `reset.sh` (including 40 consecutive `GET /brief` checks after Reset), `start.sh` (5 fresh starts in a row, each with the 4 issues waiting for Sam), `livetests.sh` (the unit tests on the running app leave Sam's issues alone), `ipm.sh` (the IPM install of the Quick start on a fresh SCO CE container), `baskets.sh` (`/baskets` and `/humidity` against `scripts/reference_baskets.py` and `scripts/reference_humidity.py`, then a decision), `sam.sh` (the demo user: what he cannot open, then the whole loop including reservations as `sam` with the same results as `SuperUser`) and `bi.sh` (the three views read as `bi` through the superserver and through the ODBC driver of the Power BI report, against `scripts/reference_bi.py`, including the supplier filter; the Power BI project files and the `.pbix`).
- **Page test ([`tests/page/decisions.mjs`](tests/page/decisions.mjs)):** the Brief page in Chromium (Playwright) against a small fake API that replays the answers of the real one after `Reset demo`. 15 cases that are hard to provoke on a live instance: SCO refuses a choice with `409` while it analyses the issue again, another visitor decides or resets the shared demo first, the network fails, the session expires, SCO closes the shortage some seconds after the truck. In every case the choice is sent once, and the page reports only what SCO shows.
- **Online demo hardening & load test ([`deploy/`](deploy/)):** [`deploy/Caddyfile`](deploy/Caddyfile) allows only the demo routes (returning `404` before IRIS for Management Portal, SCO/IRIS APIs, and traversal encodings), [`deploy/docker-compose.demo.yml`](deploy/docker-compose.demo.yml) binds the superserver and web gateway to `127.0.0.1` only, [`deploy/nightly-reset.sh`](deploy/nightly-reset.sh) recreates the `sco` container nightly and changes the `SuperUser`/`_SYSTEM`/`Admin` passwords from the image's default before opening Caddy, and [`webgateway/apache-mpm-worker.conf`](webgateway/apache-mpm-worker.conf) + [`webgateway/CSP.ini`](webgateway/CSP.ini) keep Community Edition connections capped at 6 (verified by [`deploy/loadtest.py`](deploy/loadtest.py) under 5 concurrent visitors and 12 uncached dashboard sessions with zero `License limit exceeded` errors).
- **Reference scripts ([`scripts/`](scripts/)):** run `bash scripts/fetch_dataset.sh` once locally, then run `scripts/measure.py` and `scripts/reference_*.py` to reproduce every number independently of IRIS.

---

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `Bind for 0.0.0.0:52773 failed: port is already allocated` | Another IRIS or SCO container uses the port. Stop it, or set other ports in `.env` (`BL_WEB_PORT`, `BL_SUPERSERVER_PORT`) and use them in the URLs. |
| `unknown flag: --wait` | Docker Compose is older than v2.1.1. Update Docker, or run `docker compose up -d --build` and wait until `docker compose ps` shows `basketloop` as `healthy`. |
| The build stops while downloading the CrunchCo CSVs, or on a SHA-256 mismatch | The build downloads an archive of a pinned commit from `github.com`, redirected to `codeload.github.com` ([`scripts/fetch_dataset.sh`](scripts/fetch_dataset.sh)). Check the network or proxy of Docker builds and build again. |
| `401 Unauthorized` with `SuperUser` / `SYS` | The image ships these passwords expired; the build clears the flag. On an instance you installed yourself (IPM), see [Quick start B](#b-ipm-zpm-package-on-a-clean-sco-ce-20261-instance). |
| Pages answer `503`, IRIS logs `License limit exceeded` | The Community Edition license has 8 units. Many new browser sessions on the Management Portal or the IRIS BI portal can use them up. `docker compose restart sco` frees them. |
| The Brief shows fewer than four decisions right after a start or `Reset demo` | SCO raises and analyses the issues from its per-minute task: wait about 30 seconds and reload. |
| Start from scratch | `docker compose down`, then `docker compose up -d --build --wait`. |

---

## Limitations and declared assumptions

- **Snapshot on Friday, decisions on Monday:** CrunchCo's dataset ends Friday 11 Dec 2026 (last recorded delivery at `09:00`) and 110 supply shipments are not delivered: 48 have their ETA before that last delivery, 27 have an ETA after the date CrunchCo requested, 64 are one or the other (`scripts/reference_bi.py`). BasketLoop treats a truck as stock only once Sam confirms it at the dock, and the Power BI report shows the two kinds of lateness apart (`Past ETA only`, `Expected late only`, `Both`).
- **Declared dataset extensions (`data/basketloop/`, `data/weather/`):** storage zones (`ZONE-DOORS` 50% outdoor air, `ZONE-CENTRAL` 10%, `ZONE-CHOC` 0%), indoor baseline (`18 °C`, `40% RH`), component-to-zone placement, and the recorded Harrisburg week (`20–26 Nov 2026`, shifted to `14–20 Dec` in `replay` mode) are explicitly declared assumptions documented in [`data/README.md`](data/README.md). Live Open-Meteo forecasts (`live`) and archived forecasts (`historical`) are also selectable in the UI.
- **New lot shelf life on dock confirmation:** `supplyShipmentLines.csv` has no expiration date; confirming a truck at the dock gives each new lot the expiration date of the latest-expiring lot in stock of the same component (on truck `d9882c88`: 722 days of shelf life for the Candy Canes, 44 for the Peppermint Bark, 47 for the Chocolate Covered Pretzels; [`scripts/reference_dock.py`](scripts/reference_dock.py)).
- **Mock supplier portal:** Option C's reminder calls a local mock HTTP endpoint inside the Production (`BasketLoop Mock Supplier Portal`) so the outbound REST call appears in Visual Trace without external credentials.
- **Scenario Analysis delta views on repeated resets:** each SCO Scenario Analysis run creates delta views and tables in schema `SAM` owned by `_Ensemble`; repeated `Reset demo` calls leave previous snapshot views behind. On the online demo, [`deploy/nightly-reset.sh`](deploy/nightly-reset.sh) recreates the `sco` container every night so the instance starts clean.
- **Default local credentials:** `SuperUser/SYS` and `bi/bi-readonly` are local Docker defaults; change them (`.env`, `BasketLoop.Setup.BI.SetPassword`) before exposing the app. The online demo deploys behind [`deploy/Caddyfile`](deploy/Caddyfile) with the admin passwords changed from the image's default (`BL_ADMIN_PASSWORD`), superserver port `1972` closed externally, and the least-privilege demo user `sam` (`BasketLoop_Sam` + REST application role `BasketLoop_App`).

---

## Credits and third-party licenses

- **BasketLoop** (internal package `BasketLoop.*`): [MIT License](LICENSE), Copyright (c) 2026 Filippo Galli.
- **AI assistance:** AI coding assistants (Claude and Gemini) helped draft code, tests, and design reviews; I chose the problem and architecture, verified every SCO and IRIS API on the real container, and reviewed every change.
- **Web gateway configuration:** [`webgateway/CSP.conf`](webgateway/CSP.conf) and [`webgateway/CSP.ini`](webgateway/CSP.ini) start from the files in [`intersystems-community/sco-community-setup-example`](https://github.com/intersystems-community/sco-community-setup-example) (commit `6e01194`), MIT License, Copyright (c) 2026 InterSystems Developer Community ([`webgateway/LICENSE-sco-community-setup-example`](webgateway/LICENSE-sco-community-setup-example)); I added the Brief page alias and the connection limits. [`tests/e2e/ipm/CSP.ini`](tests/e2e/ipm/CSP.ini) is the example's file, unchanged (the web gateway of the IPM test).
- **CrunchCo contest dataset:** [`isc-chlangle/sc-developer-contest-setup`](https://github.com/isc-chlangle/sc-developer-contest-setup) (commit `90f15b90705043aab2cd79092db925acc3604a62`), MIT License, Copyright (c) 2026 InterSystems Corporation.
- **Weather data:** [Open-Meteo.com](https://open-meteo.com/), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- **Power BI report:** made with Microsoft Power BI Desktop, which is not shipped with BasketLoop; `bi/powerbi/BasketLoopInbound.Report/StaticResources/SharedResources/BaseThemes/CY26SU02.json` is Power BI's built-in base theme, saved by Power BI Desktop with the project.
- **Storage humidity guidance:** [GCCF Commodity Storage & Handling Manual, Candy (revised 2024)](https://www.gcca.org/wp-content/uploads/2024/07/Candy-2024.pdf), Global Cold Chain Alliance.
