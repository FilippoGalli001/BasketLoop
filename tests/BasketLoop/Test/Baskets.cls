/// The baskets view (GET /baskets) and the humidity series (GET /humidity) on the CrunchCo data at the default business
/// clock (Monday 14 Dec 2026 07:30), as installed or after Reset demo. Expected numbers: scripts/reference_baskets.py
/// and scripts/reference_humidity.py. Every test runs in a transaction that is rolled back.
Class BasketLoop.Test.Baskets Extends BasketLoop.Test.Case
{

Method OnBeforeOneTest(testname As %String) As %Status
{
	tstart
	quit ##class(BasketLoop.Clock).Set(##class(BasketLoop.Clock).#DEFAULT)
}

Method OnAfterOneTest(testname As %String) As %Status
{
	trollback
	quit ##class(BasketLoop.Clock).Set(##class(BasketLoop.Clock).#DEFAULT)
}

/// 8 baskets and 16 components; 202 baskets due by Monday, 75 of them short of candy canes (70 free, 133 needed,
/// below SCO's lower threshold of 700, 9 overdue trucks carry some).
Method TestView()
{
	do $$$AssertStatusOK(##class(BasketLoop.Baskets).View(.v), "View runs")
	quit:'$isobject($get(v))
	do $$$AssertEquals(v.baskets.%Size(), 8, "Baskets")
	do $$$AssertEquals(v.components.%Size(), 16, "Components")
	do $$$AssertEquals(v.totals.dueUnits, 202, "Baskets due by Monday")
	do $$$AssertEquals(v.totals.shortUnits, 75, "Of them short")
	do $$$AssertEquals(v.totals.short.%ToJSON(), "[""PART001""]", "Short components")
	do $$$AssertEquals(v.totals.readyUnits + v.totals.shortUnits, v.totals.dueUnits, "Ready + short = due")
	set sum = 0, iter = v.baskets.%GetIterator()
	while iter.%GetNext(, .b) {
		set sum = sum + b.dueUnits
		do $$$AssertEquals(b.status = "short", b.short.%Size() > 0, b.id_": short exactly when it uses a short component")
	}
	do $$$AssertEquals(sum, v.totals.dueUnits, "Baskets add up to the total")
	set c = ..Component(v, "PART001")
	quit:'$isobject(c)
	do $$$AssertEquals(c.free, 70, "Candy canes free")
	do $$$AssertEquals(c.need, 133, "Candy canes needed")
	do $$$AssertEquals(c.lower_"-"_c.upper, "700-2430", "SCO thresholds of candy canes")
	do $$$AssertEquals(c.band, "below", "Candy canes below the lower threshold")
	do $$$AssertEquals(c.trucks, 9, "Overdue trucks with candy canes")
}

/// The thresholds are read from SCO (SC.Data.InventoryThreshold), not from the CSV: a changed threshold shows.
Method TestThresholdFromSco()
{
	&sql(UPDATE SC_Data.InventoryThreshold SET quantityLowerThreshold = 50 WHERE productId = 'PART001' AND siteLocationId = 'LOC-WARE-001')
	do $$$AssertEquals(SQLCODE, 0, "Threshold changed in SCO")
	do $$$AssertStatusOK(##class(BasketLoop.Baskets).View(.v), "View runs")
	set c = ..Component(v, "PART001")
	quit:'$isobject(c)
	do $$$AssertEquals(c.lower, 50, "New lower threshold")
	do $$$AssertEquals(c.band, "within", "70 on hand is within 50-2430")
}

/// A reserved line leaves "due" and counts as reserved for its basket.
Method TestReservedLeavesDue()
{
	do $$$AssertStatusOK(##class(BasketLoop.Baskets).View(.before), "View before")
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT l.uid FROM SC_Data.SalesOrderLine l JOIN SC_Data.SalesOrder o ON o.uid = l.salesOrderId WHERE l.productId = 'PROD001' AND o.orderStatus IN ('Open','PartialShip') AND o.requestedShipDate <= '2026-12-14 23:59:59' ORDER BY o.requestedShipDate, l.uid")
	set done = 0
	while 'done && rs.%Next() {
		kill prefer
		set done = ##class(BasketLoop.Reservations).ReserveLine(rs.uid, "TEST", "TEST", .prefer)
	}
	do $$$AssertTrue(done, "One Classic Holiday Cookie Basket line reserved")
	do $$$AssertStatusOK(##class(BasketLoop.Baskets).View(.after), "View after")
	set b0 = ..Basket(before, "PROD001"), b1 = ..Basket(after, "PROD001")
	quit:'$isobject(b0)||'$isobject(b1)
	do $$$AssertEquals(b1.dueLines, b0.dueLines - 1, "One line less due")
	do $$$AssertEquals(b1.reservedLines, 1, "One line reserved")
	do $$$AssertEquals(after.totals.dueUnits + after.totals.reservedUnits, before.totals.dueUnits, "Due + reserved = due before")
}

/// Outdoor air first, then the zones from the most outdoor air to the least; 72 hourly points after the clock; the
/// racks by the doors peak at 62.4% at 08:00 on Tuesday, the first hour above 60%.
Method TestHumiditySeries()
{
	do $$$AssertStatusOK(##class(BasketLoop.Humidity).Next72h(.h), "Next72h runs")
	quit:'$isobject($get(h))
	do $$$AssertEquals(h.from_" "_h.to, "2026-12-14 07:30:00 2026-12-17 07:30:00", "Window")
	set zones = "", iter = h.series.%GetIterator()
	while iter.%GetNext(, .s) {
		set zones = zones_$select(zones="":"", 1:",")_s.zone
		do $$$AssertEquals(s.points.%Size(), 72, s.zone_": 72 hours")
		set max = "", first = "", it2 = s.points.%GetIterator()
		while it2.%GetNext(, .p) {
			set:(max="")||(p.rh>max) max = p.rh
			set:(first="")&&(p.rh>h.warn) first = p.time
		}
		do $$$AssertEquals(s.max, max, s.zone_": max of the points")
		do $$$AssertEquals(s.firstWarn, first, s.zone_": first point above 60%")
		if s.zone = "ZONE-DOORS" {
			do $$$AssertEquals(s.max_" "_s.maxAt, "62.4 2026-12-15 08:00:00", "Doors: peak")
			do $$$AssertEquals(s.sensitiveUnits, 2480, "Doors: sensitive units")
		}
	}
	do $$$AssertEquals(zones, "OUTDOOR,ZONE-DOORS,ZONE-CENTRAL,ZONE-CHOC", "Series in order")
}

ClassMethod Component(pView As %DynamicObject, pId As %String) As %DynamicObject [ Private ]
{
	set iter = pView.components.%GetIterator()
	while iter.%GetNext(, .c) { quit:c.id=pId }
	quit $select($isobject($get(c)) && (c.id = pId):c, 1:"")
}

ClassMethod Basket(pView As %DynamicObject, pId As %String) As %DynamicObject [ Private ]
{
	set iter = pView.baskets.%GetIterator()
	while iter.%GetNext(, .b) { quit:b.id=pId }
	quit $select($isobject($get(b)) && (b.id = pId):b, 1:"")
}

}
