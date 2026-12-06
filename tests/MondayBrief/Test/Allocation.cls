/// Allocation of the scarce Christmas components on the CrunchCo data at the default business clock
/// (Monday 14 Dec 2026 07:30), ship by 24 Dec and ship by today. Expected numbers come from an independent pandas/scipy
/// computation on the CSV files, same perimeter and tie-break (scripts/reference_allocation.py; the ship-by-today
/// numbers are also in the README table "Measured", scripts/measure.py).
Class MondayBrief.Test.Allocation Extends MondayBrief.Test.Case
{

Parameter SHIPBY = "2026-12-24";

/// The shortage issue of today: lines due by Monday, only the candy canes (PART001) are scarce.
Parameter TODAY = "2026-12-14";

Method OnBeforeOneTest(testname As %String) As %Status
{
	quit ##class(MondayBrief.Clock).Set(##class(MondayBrief.Clock).#DEFAULT)
}

/// Regression (28/11): GROUP BY returned upper-case line uids, shipped quantities were lost, residuals were full and
/// PART008 looked scarce. Only PART001 and PART004 are scarce, and 277 lines need them.
Method TestDemand()
{
	set sc = ##class(MondayBrief.SAM.Allocation).Demand(..#SHIPBY, ##class(MondayBrief.Test.FakeSnapshot).%New(), .lines, .avail, .use, .margin)
	do $$$AssertStatusOK(sc, "Demand runs")
	set n = 0, key = ""
	for { set key = $order(lines(key)) quit:key=""  set n = n + 1 }
	do $$$AssertEquals(n, 277, "Lines that need a scarce component")
	do $$$AssertEquals($get(avail("PART001")), 70, "Shippable candy canes")
	do $$$AssertEquals($get(avail("PART004")), 233, "Shippable gingerbread packs")
	do $$$AssertNotTrue($data(avail("PART008")), "Dark chocolate Santas are not scarce")
	do $$$AssertEquals($fnumber(margin("PROD004"), "", 2), "22.99", "Margin of the gingerbread house basket")
}

Method TestOldestFirst()
{
	do ..CheckPolicy("OldestFirst", 149, "2064.76", 23)
}

Method TestMostBaskets()
{
	do ..CheckPolicy("MostBaskets", 162, "2471.88", 39)
}

/// Options A and B of the shortage issue of today, as published in the README: 39 baskets and 23 late left out
/// against 43 and 25.
Method TestTodayOptions()
{
	do ..CheckPolicy("OldestFirst", 39, "1134.86", 23, ..#TODAY)
	do ..CheckPolicy("MostBaskets", 43, "1427.07", 25, ..#TODAY)
}

/// Two components with 4 and 3 units. Type a uses (2,0) and is worth 5 (at most 2), b uses (1,1) worth 4 (at most 3),
/// c uses (0,2) worth 3 (at most 1). By hand the best value is 13 (a=1 b=2, or a=2 c=1); a=1 b=1 c=1 and b=3 give 12.
/// Two optima exist, so only the value and the capacities are asserted.
Method TestOptimizeSmall()
{
	set spec = {"caps": [4, 3], "types": [{"id": "a", "max": 2, "use": [2, 0], "value": 5}, {"id": "b", "max": 3, "use": [1, 1], "value": 4}, {"id": "c", "max": 1, "use": [0, 2], "value": 3}]}
	set counts = ##class(%DynamicObject).%FromJSON(##class(MondayBrief.SAM.Allocation).Optimize(spec.%ToJSON()))
	set value = (5 * counts.a) + (4 * counts.b) + (3 * counts.c)
	do $$$AssertEquals(value, 13, "Optimal value")
	do $$$AssertTrue((2 * counts.a) + counts.b <= 4, "First component within capacity")
	do $$$AssertTrue(counts.b + (2 * counts.c) <= 3, "Second component within capacity")
}

Method CheckPolicy(pPolicy As %String, pBaskets As %Integer, pMargin As %String, pLate As %Integer, pShipBy As %String = {..#SHIPBY}) [ Private ]
{
	set snap = ##class(MondayBrief.Test.FakeSnapshot).%New(), name = pPolicy_" by "_pShipBy
	set sc = $classmethod("MondayBrief.SAM.Allocation", pPolicy, pShipBy, {}, snap)
	do $$$AssertStatusOK(sc, name_" runs")
	do $$$AssertEquals(##class(MondayBrief.SAM.Allocation).ImpactBaskets(pShipBy, {}, snap), pBaskets, name_": baskets served")
	do $$$AssertEquals(##class(MondayBrief.SAM.Allocation).ImpactMargin(pShipBy, {}, snap), pMargin, name_": margin served")
	do $$$AssertEquals(##class(MondayBrief.SAM.Allocation).ImpactLateLeftOut(pShipBy, {}, snap), pLate, name_": late baskets left out")
}

}
