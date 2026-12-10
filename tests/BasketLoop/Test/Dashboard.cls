/// Task 4, the IRIS BI dashboard: runs the MDX of every pivot of BasketLoop/Warehouse and the dashboard KPIs, on the
/// data as installed (business clock Monday 14 Dec 2026 07:30). Expected numbers: scripts/reference_dashboard.py and
/// scripts/reference_humidity.py. Read only.
Class BasketLoop.Test.Dashboard Extends BasketLoop.Test.Case
{

Method TestDashboardExists()
{
	set dash = ##class(%DeepSee.UserLibrary.Utils).%OpenFolderItem("BasketLoop/Warehouse.dashboard", .sc)
	do $$$AssertTrue($isobject(dash), "Dashboard BasketLoop/Warehouse")
	quit:'$isobject(dash)
	do $$$AssertEquals(dash.widgets.Count(), 6, "Widgets")
	for i=1:1:dash.widgets.Count() {
		set source = dash.widgets.GetAt(i).dataSource
		set pivot = ##class(%DeepSee.UserLibrary.Utils).%OpenFolderItem(source, .sc)
		do $$$AssertTrue($isobject(pivot), "Pivot "_source)
		continue:'$isobject(pivot)
		// What the viewer reads (seen on 28/11: with mdx only, every widget was empty).
		do $$$AssertEquals(pivot.manualMode, 1, source_": manual query")
		do $$$AssertTrue(pivot.cubeName '= "", source_": cube "_pivot.cubeName)
		do $$$AssertTrue(pivot.userMDX '= "", source_": userMDX")
		set w = dash.widgets.GetAt(i)
		do $$$AssertTrue((w.subtypeClass = "") || (w.subtypeClass = w.subtype), source_": chart class "_w.subtypeClass)
	}
}

Method TestInventory()
{
	do $$$AssertStatusOK(..Grid("Inventory", .g), "MDX runs")
	do $$$AssertEquals(g("Under21Days", "Stock value (USD)"), 353923, "Value with 21 days or less")
	do $$$AssertEquals(g("Expired", "Stock value (USD)"), 34520.5, "Expired value")
	do $$$AssertEquals(g("Shippable", "Stock value (USD)"), 303014.75, "Shippable value")
	do $$$AssertNotTrue($data(g("Empty")), "No empty slice in the pie")
}

Method TestLateOrders()
{
	do $$$AssertStatusOK(..Grid("LateOrders", .g), "MDX runs")
	do $$$AssertEquals(g("1-3 days", "Orders"), 40, "1-3 days late")
	do $$$AssertEquals(g("4-7 days", "Orders"), 66, "4-7 days late")
	do $$$AssertEquals(g("8+ days", "Orders"), 28, "8+ days late")
}

/// A PartialShip order whose every line is shipped is not late (7d40f396: requested 10 Dec, nothing left to ship);
/// an order with units still to ship and an earlier requested date is.
Method TestLateNeedsUnitsToShip()
{
	set stale = "7d40f396-2a04-4dac-8475-3f7859ff2f95"
	&sql(SELECT orderStatus, requestedShipDate INTO :status, :rsd FROM SC_Data.SalesOrder WHERE uid = :stale)
	do $$$AssertEquals(SQLCODE_" "_status, "0 PartialShip", "The order is there with a PartialShip header")
	do $$$AssertEquals(##class(BasketLoop.Cube.Util).LeftToShip(stale), 0, "Nothing left to ship")
	do $$$AssertEquals(##class(BasketLoop.Cube.Util).OrderLateness(status, rsd, stale), "Done", "Not late")
	&sql(SELECT TOP 1 o.uid INTO :late FROM SC_Data.SalesOrder o WHERE o.orderStatus = 'Open' AND o.requestedShipDate < '2026-12-14')
	do $$$AssertEquals(SQLCODE, 0, "An open order requested before Monday")
	do $$$AssertTrue(##class(BasketLoop.Cube.Util).LeftToShip(late) > 0, "Units left to ship")
	&sql(SELECT orderStatus, requestedShipDate INTO :status, :rsd FROM SC_Data.SalesOrder WHERE uid = :late)
	do $$$AssertEquals(##class(BasketLoop.Cube.Util).OrderLateness(status, rsd, late), "Late", "Late")
}

Method TestRevenue()
{
	do $$$AssertStatusOK(..Grid("Revenue", .g, .rows), "MDX runs")
	do $$$AssertEquals(rows(1), "Winter Wonderland Grand Basket", "Top basket")
	do $$$AssertEquals($fnumber(g(rows(1), "Revenue (USD)"), "", 2), "69562.27", "Its revenue")
	set total = 0, r = "" for { set r = $order(g(r)) quit:r=""  set total = total + g(r, "Revenue (USD)") }
	do $$$AssertEquals($fnumber(total, "", 2), "315647.55", "Total shipped revenue")
}

/// On time per supplier, as whole percents: vs promised 56 57 67 62 57 60, vs requested 94 64 89 93 60 97 (any order).
Method TestSuppliers()
{
	do $$$AssertStatusOK(..Grid("Suppliers", .g), "MDX runs")
	set r = "", promised = "", requested = ""
	for { set r = $order(g(r)) quit:r=""  set p($normalize(g(r, "On time vs promised"), 0)) = $get(p($normalize(g(r, "On time vs promised"), 0))) + 1, q($normalize(g(r, "On time vs requested"), 0)) = $get(q($normalize(g(r, "On time vs requested"), 0))) + 1 }
	set k = "" for { set k = $order(p(k), 1, n) quit:k=""  for i=1:1:n { set promised = promised_$select(promised="":"", 1:",")_k } }
	set k = "" for { set k = $order(q(k), 1, n) quit:k=""  for i=1:1:n { set requested = requested_$select(requested="":"", 1:",")_k } }
	do $$$AssertEquals(promised, "56,57,57,60,62,67", "On time vs promised")
	do $$$AssertEquals(requested, "60,64,89,93,94,97", "On time vs requested")
}

Method TestDecisionsAndHumidity()
{
	do $$$AssertStatusOK(..Grid("Decisions", .g), "MDX runs")
	for type = "LotAtRisk", "ComponentShortage", "DockCheckIn", "HumidityRisk" { do $$$AssertEquals($get(g(type, "Open")), 1, "Open "_type) }
	kill g
	do $$$AssertStatusOK(..Grid("ZoneHumidity", .g), "MDX runs")
	do $$$AssertEquals(g("12-15 06:00", "ZONE-DOORS"), 62.4, "Racks by the doors, block with the first humid hour")
	do $$$AssertEquals(g("12-15 06:00", "OUTDOOR"), 100, "Outdoor then")
	set n = 0, r = "" for { set r = $order(g(r)) quit:r=""  set n = n + 1 }
	do $$$AssertTrue(n <= 13, "At most 13 points on the x axis ("_n_")")
}

/// The three dashboard KPIs through SCO's KPI API (GET /scbi/v1/kpi/values/...).
Method TestKpis()
{
	new %response, %request
	set %response = ##class(%CSP.Response).%New(), %request = ##class(%CSP.Request).%New()
	// SCO rounds percentage KPIs up: 353,923 / 691,458.25 = 51.2% is shown as 52 (as 673 / 1,667 = 40.4% shows 41).
	set r = ##class(scbiAPI.impl).GetKpiValue("ExpiringInventoryShare"), v = r.values.%Get(0)
	do $$$AssertEquals(v.value, 52, "% expiring inventory as SCO shows it (rounded up)")
	do $$$AssertEquals(v.details.rawValue, 353923, "Value with 21 days or less")
	do $$$AssertEquals(v.details.baseValue, 691458.25, "Value of all lots")
	do $$$AssertEquals(..KpiValue("LateSalesOrders"), 134, "Late sales orders (16 PartialShip headers have nothing left to ship)")
	do $$$AssertEquals($fnumber(..KpiValue("ShippedRevenue"), "", 2), "315647.55", "Shipped revenue")
}

ClassMethod KpiValue(pName As %String) As %String [ Private ]
{
	set r = ##class(scbiAPI.impl).GetKpiValue(pName)
	quit:'$isobject(r) ""
	quit:'$isobject(r.values) ""
	quit r.values.%Get(0).value
}

/// Run the query of a saved pivot as the viewer does (userMDX): pGrid(row label, column label) = value; pRows(n) = row
/// labels in order.
ClassMethod Grid(pPivot As %String, Output pGrid, Output pRows) As %Status [ Private ]
{
	kill pGrid, pRows
	set pivot = ##class(%DeepSee.UserLibrary.Utils).%OpenFolderItem("BasketLoop/"_pPivot_".pivot", .sc)
	quit:'$isobject(pivot) $$$ERROR($$$GeneralError, "No pivot "_pPivot)
	set rs = ##class(%DeepSee.ResultSet).%ExecuteDirect(pivot.userMDX, , .sc)
	quit:'sc sc
	for c=1:1:rs.%GetColumnCount() { kill lbl do rs.%GetOrdinalLabel(.lbl, 1, c) set col(c) = lbl(1) }
	for r=1:1:rs.%GetRowCount() {
		kill lbl
		do rs.%GetOrdinalLabel(.lbl, 2, r)
		set pRows(r) = lbl(1)
		for c=1:1:rs.%GetColumnCount() { set pGrid(lbl(1), col(c)) = rs.%GetOrdinalValue(c, r) }
	}
	quit $$$OK
}

}
