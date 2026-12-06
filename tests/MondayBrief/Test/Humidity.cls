/// Task 3, humidity in the storage zones, on the recorded week replayed from the business date (Monday 14 Dec 2026
/// 07:30). Expected numbers: scripts/reference_humidity.py. Every test runs in a transaction that is rolled back.
Class MondayBrief.Test.Humidity Extends MondayBrief.Test.Case
{

Parameter DOORS = "ZONE-DOORS";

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

/// The zone model at the storm hour: outdoor 1.2 C at 100%, half outdoor air -> 9.6 C and 62.4% RH.
Method TestZoneModel()
{
	do ##class(MondayBrief.Humidity).ZoneClimate(1.2, 100, 0.5, .t, .rh)
	do $$$AssertEquals(+$fnumber(t, "", 1), 9.6, "Zone temperature")
	do $$$AssertEquals(+$fnumber(rh, "", 1), 62.4, "Zone RH")
	do ##class(MondayBrief.Humidity).ZoneClimate(1.2, 100, 0, .t, .rh)
	do $$$AssertEquals(+$fnumber(rh, "", 1), 40, "Closed room stays at the indoor RH")
}

/// Open-Meteo hours on the business timeline: an hour without humidity is left out, times move by the shift.
Method TestFromOpenMeteo()
{
	set answer = {"hourly": {"time": ["2026-11-20T00:00", "2026-11-20T01:00"], "temperature_2m": [1.5, 1.0], "relative_humidity_2m": [80, null], "dew_point_2m": [-1.7, -2.0]}}
	set hours = ##class(MondayBrief.Humidity).FromOpenMeteo(answer, 24 * 86400)
	do $$$AssertEquals(hours.%Size(), 1, "Hour without humidity left out")
	do $$$AssertEquals(hours.%Get(0).time, "2026-12-14 00:00:00", "Moved by 24 days")
	do $$$AssertEquals(hours.%Get(0).humidity, 80, "Humidity kept")
}

/// The install placed every lot in a zone and imported 168 hours for the outdoor air and the 3 zones.
Method TestSetup()
{
	do $$$AssertEquals(..Count("SC_Data.StorageZone"), 3, "Storage zones")
	do $$$AssertEquals(..Count("SC_Data.ProductInventory WHERE locationNumber IS NULL"), 0, "Every lot has a zone")
	do $$$AssertEquals(..Count("SC_Data.HumidityReading WHERE uid %STARTSWITH 'WX-'"), 672, "Readings (168 hours x 4)")
	do $$$AssertEquals(..Count("SC_Data.HumidityReading WHERE zoneId = 'OUTDOOR' AND readingTime = '2026-12-15 08:00:00' AND relativeHumidity = 100"), 1, "Recorded 21 Nov 08:00 replayed on 15 Dec 08:00")
}

/// Next 72 hours: the racks by the doors go above 60% for 3 hours (first tomorrow 08:00) and above 50% for 53 hours.
Method TestOutlook()
{
	set now = ##class(MondayBrief.Clock).Now()
	do $$$AssertStatusOK(##class(MondayBrief.Humidity).Outlook(..#DOORS, now, .first, .detail, .max, .warn, .watch), "Outlook runs")
	do $$$AssertEquals(first, "2026-12-15 08:00:00", "First hour above 60%")
	do $$$AssertEquals(detail.outdoorHumidity, 100, "Outdoor RH then")
	do $$$AssertEquals(max, 62.4, "Max RH")
	do $$$AssertEquals(warn, 3, "Hours above 60%")
	do $$$AssertEquals(watch, 53, "Hours above 50%")
	do ##class(MondayBrief.Humidity).Outlook("ZONE-CENTRAL", now, .first, , .max)
	do $$$AssertEquals(first, "", "Central racks never above 60%")
	do $$$AssertEquals(max, 43.7, "Central racks max")
}

/// One humidity risk: the racks by the doors, 2,480 sensitive units (70 candy canes, 2,410 peppermint bark), $14,635.
Method TestRisk()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks computed")
	set risk = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", "HUMIDITY-"_..#DOORS)
	do $$$AssertTrue($isobject(risk), "Humidity risk of the doors zone")
	quit:'$isobject(risk)
	do $$$AssertEquals(risk.status, "Open", "Open")
	do $$$AssertEquals(risk.deadline, "2026-12-15 08:00:00", "First hour above 60%")
	do $$$AssertEquals(risk.quantity, 2480, "Sensitive units")
	do $$$AssertEquals(risk.riskValue, 14635, "Their value")
	do $$$AssertEquals(..Count("SC_Data.RiskItem WHERE riskType = 'HumidityRisk' AND status <> 'Resolved'"), 1, "Only one humid zone")
	do $$$AssertEquals(##class(MondayBrief.Humidity).DriestZone(..#DOORS, ##class(MondayBrief.Clock).Now(), .max), "ZONE-CHOC", "Driest zone")
	do $$$AssertEquals(max, 40, "Its max RH")
}

/// Option 1: the 9 sensitive lots move to the chocolate room; the risk is resolved.
Method TestMove()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks computed")
	do $$$AssertStatusOK(##class(MondayBrief.Humidity).MoveSensitive(..#DOORS, "ZONE-CHOC", .r), "Move runs")
	do $$$AssertEquals(r.lots, 9, "Lots moved")
	do $$$AssertEquals(r.units, 2480, "Units moved")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks recomputed")
	do $$$AssertEquals(##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", "HUMIDITY-"_..#DOORS).status, "Resolved", "Risk resolved")
	do $$$AssertEquals(..Count("SC_Data.RiskItem WHERE riskType = 'HumidityRisk' AND status = 'Open'"), 0, "No humid zone with sensitive stock")
}

/// Option 2: keep and watch; the risk stays Accepted while the first hour above 60% stays the same.
Method TestAccept()
{
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks computed")
	do $$$AssertStatusOK(##class(MondayBrief.Humidity).Accept(..#DOORS), "Accept runs")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks recomputed")
	do $$$AssertEquals(##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", "HUMIDITY-"_..#DOORS).status, "Accepted", "Still accepted")
	// After that hour the next one above 60% (17 Dec 02:00) is a new decision.
	do $$$AssertStatusOK(##class(MondayBrief.Clock).Set("2026-12-15 09:00:00"), "Clock after the first humid hour")
	do $$$AssertStatusOK(##class(MondayBrief.Risk.Engine).ComputeRisks(##class(MondayBrief.Clock).Now()), "Risks recomputed")
	set risk = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", "HUMIDITY-"_..#DOORS)
	do $$$AssertEquals(risk.deadline, "2026-12-17 02:00:00", "Next hour above 60%")
	do $$$AssertEquals(risk.status, "Open", "A new decision")
}

/// A truck confirmed at the dock puts its 440 candy canes by the doors: the humid zone holds more.
Method TestReceivedLotZone()
{
	do $$$AssertStatusOK(##class(MondayBrief.Inbound).ConfirmArrival("d9882c88-e199-4d8b-a7c6-42243814230c", "TEST", .r), "Truck confirmed")
	do $$$AssertEquals(..Count("SC_Data.ProductInventory WHERE lotNumber = 'd9882c88-e199-4d8b-a7c6-42243814230c' AND productId = 'PART001' AND locationNumber = 'ZONE-DOORS'"), 1, "Candy canes by the doors")
	do $$$AssertStatusOK(##class(MondayBrief.Humidity).SensitiveStock(..#DOORS, .units), "Stock runs")
	do $$$AssertEquals(units, 3290, "70 + 2,410 + 440 candy canes + 370 peppermint bark")
}

ClassMethod Count(pFrom As %String) As %Integer [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM "_pFrom)
	quit:rs.%SQLCODE<0 -1
	do rs.%Next()
	quit rs.n
}

}
