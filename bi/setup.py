"""Build the Metabase dashboard "Inbound: who to call" on the MondayBrief_BI views (compose service bi-setup).

Runs once after Metabase is healthy, and can run again: it creates the admin on a new Metabase, connects to IRIS as the
read-only user "bi", syncs the views, recreates the four questions and the dashboard in the collection "Monday Brief",
makes the dashboard public and writes its link to /brief/bi.json for the Brief page. Python standard library only.
Every number comes from the views; their definitions are in src/MondayBrief/Setup/BI.cls.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request

MB = os.environ.get("MB_URL", "http://metabase:3000")
ADMIN_EMAIL = os.environ.get("MB_ADMIN_EMAIL", "admin@mondaybrief.local")
ADMIN_PASSWORD = os.environ["MB_ADMIN_PASSWORD"]
IRIS = {"host": "sco", "port": 1972, "namespace": "SC", "user": "bi", "password": os.environ["MB_BI_IRIS_PASSWORD"]}
DATABASE = "SCO (Monday Brief views)"
COLLECTION = "Monday Brief"
DASHBOARD = "Inbound: who to call"
SCHEMA = "MondayBrief_BI"
VIEWS = ("LateInbound", "CallFirst", "SupplierScorecard")
LINK_FILE = "/brief/bi.json"

session = None


def call(method, path, body=None, ok_missing=False):
    req = urllib.request.Request(MB + path, method=method,
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("Content-Type", "application/json")
    if session:
        req.add_header("X-Metabase-Session", session)
    try:
        with urllib.request.urlopen(req, timeout=300) as r:
            raw = r.read()
    except urllib.error.HTTPError as e:
        if ok_missing and e.code == 404:
            return None
        raise SystemExit(f"{method} {path}: HTTP {e.code} {e.read().decode(errors='replace')[:600]}")
    try:
        return json.loads(raw) if raw else None
    except ValueError:
        return raw.decode(errors="replace")


def log(msg):
    print(f"bi-setup: {msg}", flush=True)


def login():
    global session
    props = call("GET", "/api/session/properties")
    if not props.get("has-user-setup"):
        log("new Metabase: creating the admin")
        s = call("POST", "/api/setup", {
            "token": props["setup-token"],
            "user": {"first_name": "Monday", "last_name": "Brief", "email": ADMIN_EMAIL,
                     "password": ADMIN_PASSWORD, "site_name": "Monday Brief BI"},
            "prefs": {"site_name": "Monday Brief BI", "site_locale": "en", "allow_tracking": False},
        })
    else:
        s = call("POST", "/api/session", {"username": ADMIN_EMAIL, "password": ADMIN_PASSWORD})
    session = s["id"]


def database():
    details = dict(IRIS)
    dbs = call("GET", "/api/database")
    db = next((d for d in dbs.get("data", dbs) if d["name"] == DATABASE), None)
    if db:
        call("PUT", f"/api/database/{db['id']}", {"details": details})
    else:
        log("connecting Metabase to IRIS as the read-only user bi")
        db = call("POST", "/api/database", {"engine": "iris-jdbc", "name": DATABASE, "details": details,
                                             "is_full_sync": True, "is_on_demand": False})
    call("POST", f"/api/database/{db['id']}/sync_schema")
    return db["id"]


def tables(db):
    """Wait for the sync to see the three views with their fields; table name -> {field name: field}."""
    for _ in range(90):
        meta = call("GET", f"/api/database/{db}/metadata")
        found = {t["name"]: {f["name"]: f for f in t["fields"]} for t in meta["tables"]
                 if t["schema"] == SCHEMA and t["name"] in VIEWS and t.get("fields")}
        if len(found) == len(VIEWS):
            return found, {t["name"]: t["id"] for t in meta["tables"] if t["schema"] == SCHEMA}
        time.sleep(2)
    raise SystemExit(f"the sync did not find the views {VIEWS} in {SCHEMA}")


# Column label and definition (Metabase shows the definition as the column tooltip).
COLUMNS = {
    "supplier": ("Supplier", None),
    "supplierType": ("Supplier type", "Strategic, operational or commodity (SCO supplier type)."),
    "truck": ("Truck", "First 8 characters of the supply shipment id."),
    "shipmentId": ("Shipment", "Supply shipment id."),
    "eta": ("ETA", "Estimated time of arrival of the supply shipment."),
    "requested": ("Requested", "Date CrunchCo requested for the supply shipment."),
    "lateness": ("Lateness", "Past ETA only: ETA before the data snapshot (Fri 11 Dec 2026, 09:00). Expected late only: "
                             "ETA after the requested date. Both: the two at once."),
    "daysPastEta": ("Days past ETA", "Days from the ETA to the data snapshot."),
    "daysAfterRequested": ("Days after requested", "Days from the requested date to the ETA."),
    "componentName": ("Component", None),
    "units": ("Units", "Units of the component on the truck."),
    "callFirst": ("Call first", "Yes for the nearest truck of the component: the truck of Sam's dock check-in issue."),
    "samDecision": ("Sam's decision", "What Sam did with the dock check-in issue today."),
    "expectedArrival": ("Expected arrival", "Monday Brief engine: max(business clock, ETA) + the supplier's typical delay "
                                            "(80th percentile of actual - estimated arrival on its delivered shipments)."),
    "unitsShortToday": ("Short today", "Units of the component the orders due today need beyond the free stock."),
    "unitsOnTruck": ("On truck", "Units of the component on the truck."),
    "delivered": ("Delivered shipments", None),
    "pctLateVsPromised": ("% late vs promised", "Share of delivered shipments that arrived after the date the supplier promised."),
    "pctLateVsRequested": ("% late vs requested", "Share of delivered shipments that arrived after the date CrunchCo requested."),
}
DATES = {"date_abbreviate": True, "date_style": "MMMM D, YYYY", "time_style": "HH:mm"}


def label_columns(fields):
    for view in VIEWS:
        for name, field in fields[view].items():
            if name in COLUMNS:
                label, definition = COLUMNS[name]
                body = {"display_name": label, "description": definition}
                if field["base_type"] == "type/DateTime":
                    body["settings"] = DATES
                call("PUT", f"/api/field/{field['id']}", body)


def supplier_values(db, fields):
    """Supplier filter as a dropdown: list values, scanned now."""
    for view in VIEWS:
        call("PUT", f"/api/field/{fields[view]['supplier']['id']}",
             {"semantic_type": "type/Category", "has_field_values": "list"})
    call("POST", f"/api/database/{db}/rescan_values")
    fid = fields["SupplierScorecard"]["supplier"]["id"]
    for _ in range(60):
        values = call("GET", f"/api/field/{fid}/values").get("values", [])
        if values:
            return len(values)
        time.sleep(2)
    return 0


def collection():
    """The collection "Monday Brief", emptied of its questions, and its dashboard id if it has one: the dashboard is
    kept and refilled, so its public link stays the same when the setup runs again."""
    for c in call("GET", "/api/collection"):
        if c.get("name") == COLLECTION and not c.get("archived"):
            dash = None
            for item in call("GET", f"/api/collection/{c['id']}/items").get("data", []):
                if item["model"] == "card":
                    call("DELETE", f"/api/card/{item['id']}", ok_missing=True)
                elif item["model"] == "dashboard" and item["name"] == DASHBOARD:
                    dash = item["id"]
            return c["id"], dash
    return call("POST", "/api/collection", {"name": COLLECTION})["id"], None


def F(fields, view, name):
    return ["field", fields[view][name]["id"], None]


def cards(db, coll, fields, table_ids):
    def card(name, description, display, query, viz):
        return call("POST", "/api/card", {
            "name": name, "description": description, "display": display, "collection_id": coll,
            "visualization_settings": viz,
            "dataset_query": {"database": db, "type": "query", "query": query},
        })["id"]

    li, cf, sc = "LateInbound", "CallFirst", "SupplierScorecard"
    out = {}
    out["call"] = card(
        "Call first: trucks carrying a component short today",
        "Trucks not arrived that carry a component the orders due today are short of (Monday Brief engine). "
        "callFirst = Yes: the nearest one, the truck of Sam's dock check-in issue. Empty when nothing is short today, "
        "for example once Sam has confirmed the truck at the dock (Reset demo in the Brief brings Monday back).",
        "table",
        {"source-table": table_ids[cf],
         "fields": [F(fields, cf, n) for n in ("callFirst", "samDecision", "supplier", "truck", "eta",
                                               "expectedArrival", "componentName", "unitsShortToday", "unitsOnTruck")],
         "order-by": [["desc", F(fields, cf, "callFirst")], ["asc", F(fields, cf, "eta")]]},
        {})
    out["late"] = card(
        "Late trucks by supplier",
        "Supply shipments not arrived that are past their ETA (ETA before the data snapshot, Fri 11 Dec 2026 09:00) "
        "or expected late (ETA after the date CrunchCo requested). The three groups are disjoint: a truck counts once.",
        "bar",
        {"source-table": table_ids[li],
         "aggregation": [["aggregation-options", ["distinct", F(fields, li, "shipmentId")],
                          {"name": "trucks", "display-name": "Trucks"}]],
         "breakout": [F(fields, li, "supplier"), F(fields, li, "lateness")]},
        {"graph.dimensions": ["supplier", "lateness"], "graph.metrics": ["trucks"],
         "stackable.stack_type": "stacked", "graph.show_values": True, "graph.show_stack_values": "total",
         "graph.x_axis.title_text": "Supplier",
         "graph.y_axis.title_text": "Late trucks",
         # Lateness is ordered (expected late < past ETA < both): one hue, darker = worse; fixed per value, so a
         # filter never repaints a group. Metabase applies the order only with its dimension named.
         "series_settings": {k: {"color": c} for k, c in LATENESS},
         "graph.series_order_dimension": "lateness",
         "graph.series_order": [{"key": k, "name": k, "color": c, "enabled": True} for k, c in LATENESS]})
    out["record"] = card(
        "Supplier record: late against the promised and the requested date",
        "Delivered shipments of the dataset, per supplier: share that arrived after the date the supplier promised, "
        "and after the date CrunchCo requested.",
        "bar",
        {"source-table": table_ids[sc],
         "aggregation": [["aggregation-options", ["max", F(fields, sc, "pctLateVsPromised")],
                          {"name": "promised", "display-name": "% late vs promised date"}],
                         ["aggregation-options", ["max", F(fields, sc, "pctLateVsRequested")],
                          {"name": "requested", "display-name": "% late vs requested date"}]],
         "breakout": [F(fields, sc, "supplier")]},
        # One y-axis: with a filter Metabase split the two series on two scales (7.3 drawn above 38.2).
        {"graph.dimensions": ["supplier"], "graph.metrics": ["promised", "requested"],
         "graph.x_axis.title_text": "Supplier", "graph.y_axis.title_text": "% of delivered shipments",
         "graph.y_axis.auto_split": False, "graph.show_values": True,
         "series_settings": {"promised": {"color": "#257de0"}, "requested": {"color": "#00b894"}},
         "column_settings": {json.dumps(["name", m]): {"suffix": "%"} for m in ("promised", "requested")}})
    out["lines"] = card(
        "Late trucks and what they carry",
        "One row per line of a late truck (same definition as Late trucks by supplier). daysPastEta: days from the ETA "
        "to the snapshot; daysAfterRequested: days from the requested date to the ETA.",
        "table",
        {"source-table": table_ids[li],
         "fields": [F(fields, li, n) for n in ("supplier", "truck", "lateness", "eta", "requested", "daysPastEta",
                                               "daysAfterRequested", "componentName", "units")],
         "order-by": [["asc", F(fields, li, "eta")], ["asc", F(fields, li, "truck")]]},
        {})
    return out


HEADER = (
    "**Mon 14 Dec 2026, 07:30** (data as of Fri 11 Dec, 09:00). Pick a supplier. **Call first**: trucks carrying a "
    "component short today. **Late truck**: not arrived, *past its ETA* (before the snapshot) or *expected late* "
    "(ETA after the requested date). Hover a column for its definition."
)
# Lateness groups, worst first: stacked from the baseline up and listed in this order in the legend (orange ramp,
# darker = worse, validated as an ordinal ramp on white).
LATENESS = (("Both", "#a33d0a"), ("Past ETA only", "#e8621c"), ("Expected late only", "#f7a072"))


def dashboard(coll, dash, ids, fields):
    param = {"id": "supplier", "name": "Supplier", "slug": "supplier", "type": "string/=", "sectionId": "string"}
    about = {"name": DASHBOARD, "collection_id": coll, "parameters": [param],
             "description": "Monday Brief on InterSystems Supply Chain Orchestrator: SQL views MondayBrief_BI.* read by "
                            "a read-only user. Definitions: src/MondayBrief/Setup/BI.cls."}
    d = call("PUT", f"/api/dashboard/{dash}", about) if dash else call("POST", "/api/dashboard", about)
    view_of = {"call": "CallFirst", "late": "LateInbound", "record": "SupplierScorecard", "lines": "LateInbound"}
    layout = {"call": (2, 0, 24, 5), "late": (7, 0, 12, 7), "record": (7, 12, 12, 7), "lines": (14, 0, 24, 9)}
    dashcards = [{
        "id": -1, "card_id": None, "row": 0, "col": 0, "size_x": 24, "size_y": 2, "parameter_mappings": [],
        "visualization_settings": {"virtual_card": {"name": None, "display": "text", "visualization_settings": {},
                                                    "dataset_query": {}, "archived": False}, "text": HEADER},
    }]
    for n, (key, card_id) in enumerate(ids.items(), start=2):
        row, col, sx, sy = layout[key]
        dashcards.append({
            "id": -n, "card_id": card_id, "row": row, "col": col, "size_x": sx, "size_y": sy,
            "visualization_settings": {},
            "parameter_mappings": [{"parameter_id": "supplier", "card_id": card_id,
                                    "target": ["dimension", F(fields, view_of[key], "supplier")]}],
        })
    call("PUT", f"/api/dashboard/{d['id']}", {"dashcards": dashcards, "parameters": [param], "width": "full"})
    call("PUT", "/api/setting/enable-public-sharing", {"value": True})
    uuid = call("POST", f"/api/dashboard/{d['id']}/public_link")["uuid"]
    return d["id"], uuid


def main():
    login()
    db = database()
    fields, table_ids = tables(db)
    label_columns(fields)
    log(f"views synced: {', '.join(VIEWS)}; suppliers in the filter: {supplier_values(db, fields)}")
    coll, dash = collection()
    ids = cards(db, coll, fields, table_ids)
    dash, uuid = dashboard(coll, dash, ids, fields)
    path = f"/public/dashboard/{uuid}"
    with open(LINK_FILE, "w", encoding="utf-8") as f:
        # url: Metabase behind a reverse proxy (MB_PUBLIC_URL); otherwise the Brief page uses its own host and port.
        json.dump({"title": DASHBOARD, "port": os.environ.get("MB_BI_PORT", "3030"), "path": path,
                   "url": os.environ.get("MB_PUBLIC_URL") or None}, f)
    log(f"dashboard {dash} ready, public link: http://localhost:{os.environ.get('MB_BI_PORT', '3030')}{path}")


if __name__ == "__main__":
    try:
        main()
    except SystemExit as e:
        if e.code not in (None, 0):
            print(f"bi-setup: FAILED: {e.code}", file=sys.stderr, flush=True)
            sys.exit(1)
