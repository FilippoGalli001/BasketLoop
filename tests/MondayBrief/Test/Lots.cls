/// Task 2, the next-expiring lot, and the pick list, on the CrunchCo data at the default business clock (Monday 14 Dec
/// 2026 07:30). Expected numbers: scripts/reference_next_lot.py. Every test runs in a transaction that is rolled back.
Class MondayBrief.Test.Lots Extends MondayBrief.Test.Case
{

/// The PART004 lot of 93 units that leaves the 21-day window at 16:46 on Monday.
Parameter LOT = "7c6c1fec-05e8-4c04-864c-c1be8d6d942e";

/// The next PART004 lot after it: 50 units, expires 14 Jan 2027.
Parameter NEXTLOT = "258f96f8-0007-4008-9ec4-00623a2778ea";

Method OnBeforeOneTest(testname As %String) As %Status
{
	tstart
	quit ##class(MondayBrief.Clock).Set(##class(MondayBrief.Clock).#DEFAULT)
}

Method OnAfterOneTest(testname As %String) As %Status
{
	trollback
	quit ##class(MondayBrief.Clock).Set(##class(MondayBrief.Clock).#DEFAULT)
}

/// Monday 7:30: the 16:46 lot, after one expired lot and four with 21 days or less.
Method TestNextPart004()
{
	do $$$AssertStatusOK(##class(MondayBrief.Lots).Next("PART004", "", .r), "Next runs")
	do $$$AssertEquals(r.lot.lotId, ..#LOT, "Next lot")
	do $$$AssertEquals(r.lot.free, 93, "Free units")
	do $$$AssertEquals(r.lot.pickBy, "2026-12-14 16:46:00", "Pick by")
	do $$$AssertEquals(r.lot.daysOfShelfLife, 21.4, "Days of shelf life")
	do $$$AssertEquals(r.referenceTime, "2026-12-14 07:30:00", "Reference time = business clock")
	do $$$AssertEquals(..Reasons(r), "EXPIRED,UNDER_21_DAYS,UNDER_21_DAYS,UNDER_21_DAYS,UNDER_21_DAYS", "Skipped lots")
	do $$$AssertEquals(r.skippedLots.%Get(0).lotId, "dfed08d5-0030-47df-8786-98d6baad9e6b", "Expired lot first")
}

/// Ship date Tuesday: the 16:46 lot has 21 days or less then, the answer is the next lot.
Method TestShipDate()
{
	do $$$AssertStatusOK(##class(MondayBrief.Lots).Next("PART004", "2026-12-15", .r), "Next runs")
	do $$$AssertEquals(r.lot.lotId, ..#NEXTLOT, "Next lot on Tuesday")
	do $$$AssertEquals(r.referenceTime, "2026-12-15 07:30:00", "Reference time")
	do $$$AssertEquals(r.skippedLots.%Size(), 6, "Skipped lots")
	do $$$AssertEquals(r.skippedLots.%Get(5).lotId, ..#LOT, "The 16:46 lot skipped")
	do $$$AssertEquals(r.skippedLots.%Get(5).reason, "UNDER_21_DAYS", "Because of its shelf life")
}

/// After Sam picks the 16:46 lot today, the same call moves to the next lot.
Method TestAfterPickToday()
{
	do $$$AssertStatusOK(##class(MondayBrief.Reservations).ReserveForLot(..#LOT, "TEST", 0, .p), "Pick today runs")
	do $$$AssertStatusOK(##class(MondayBrief.Lots).Next("PART004", "", .r), "Next runs")
	do $$$AssertEquals(r.lot.lotId, ..#NEXTLOT, "Next lot")
	do $$$AssertEquals(r.skippedLots.%Get(5).reason, "FULLY_RESERVED", "The 16:46 lot is fully reserved")
}

/// After option C every candy cane lot is reserved: no lot, and the empty lot shows as ZERO_QUANTITY.
Method TestPart001AfterOptionC()
{
	do $$$AssertStatusOK(##class(MondayBrief.SAM.Allocation).Apply("OldestFirstRemind", "2026-12-14", "TEST-SAM", .a), "Option C applied")
	do $$$AssertStatusOK(##class(MondayBrief.Lots).Next("PART001", "", .r), "Next runs")
	do $$$AssertEquals(r.lot, "", "No candy cane lot can ship")
	do $$$AssertEquals(..Reasons(r), "FULLY_RESERVED,FULLY_RESERVED,FULLY_RESERVED,FULLY_RESERVED,ZERO_QUANTITY,FULLY_RESERVED,FULLY_RESERVED,FULLY_RESERVED", "Skipped lots")
	do $$$AssertEquals(r.skippedLots.%Get(4).lotId, "3a96c0df-e41a-4aa3-a82c-c1aac5ea5f48", "Empty lot")
}

Method TestBadInput()
{
	do $$$AssertStatusNotOK(##class(MondayBrief.Lots).Next("NOPE", "", .r), "Unknown item")
	do $$$AssertStatusNotOK(##class(MondayBrief.Lots).Next("PART004", "2026-12-13", .r), "Ship date before the business date")
	do $$$AssertStatusNotOK(##class(MondayBrief.Lots).Next("PART004", "14/12/2026", .r), "Ship date not YYYY-MM-DD")
}

/// The REST layer maps the errors to HTTP codes (no write: GET only).
Method TestApiCodes()
{
	new %response
	set %response = ##class(%CSP.Response).%New()
	set r = ##class(MondayBrief.API.impl).GetNextLot("PART004", "")
	do $$$AssertEquals(r.lot.lotId, ..#LOT, "GET /lots/next")
	set r = ##class(MondayBrief.API.impl).GetNextLot("NOPE", "")
	do $$$AssertEquals(+%response.Status, 404, "Unknown item -> 404")
	set r = ##class(MondayBrief.API.impl).GetNextLot("PART004", "tomorrow")
	do $$$AssertEquals(+%response.Status, 400, "Bad ship date -> 400")
	set r = ##class(MondayBrief.API.impl).GetNextLot("", "")
	do $$$AssertEquals(+%response.Status, 400, "Missing item -> 400")
	set spec = ##class(MondayBrief.API.impl).GetSpec()
	do $$$AssertEquals(spec.swagger, "2.0", "GET /_spec: OpenAPI 2.0")
	do $$$AssertTrue($isobject(spec.paths.%Get("/lots/next")), "GET /_spec: the next-lot path")
}

/// Pick list after pick today: the 16:46 lot first (at risk), every reservation listed.
Method TestPickList()
{
	do $$$AssertStatusOK(##class(MondayBrief.Reservations).ReserveForLot(..#LOT, "TEST", 0, .p), "Pick today runs")
	do $$$AssertStatusOK(##class(MondayBrief.Lots).PickList(.r), "PickList runs")
	do $$$AssertEquals(r.count, 235, "Reservations to pick (47 baskets x 5 components)")
	set first = r.lines.%Get(0)
	do $$$AssertEquals(first.lotAtRisk, 1, "At-risk lot first")
	do $$$AssertEquals(first.pickBy, "2026-12-14 16:46:00", "Its pick-by time")
	do $$$AssertEquals(first.lotId, ..#LOT, "The 16:46 lot")
	set lot = r.lots.%Get(0)
	do $$$AssertEquals(lot.lotId, ..#LOT, "By lot: the 16:46 lot first")
	do $$$AssertEquals(lot.units, 93, "By lot: all its 93 units")
	do $$$AssertEquals(lot.orderLines, 47, "By lot: on 47 order lines")
	do $$$AssertEquals(lot.baskets.PROD001 + lot.baskets.PROD008, 47, "By lot: PROD001 and PROD008 baskets")
	set units = 0, iter = r.lots.%GetIterator()
	while iter.%GetNext(, .l) { set units = units + l.units }
	set all = 0, iter = r.lines.%GetIterator()
	while iter.%GetNext(, .l) { set all = all + l.quantity }
	do $$$AssertEquals(units, all, "By lot: same units as the lines")
}

ClassMethod Reasons(r As %DynamicObject) As %String [ Private ]
{
	set out = "", iter = r.skippedLots.%GetIterator()
	while iter.%GetNext(, .lot) { set out = out_$select(out="":"", 1:",")_lot.reason }
	quit out
}

}
