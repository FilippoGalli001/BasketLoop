/// Humidity in the storage zones of the warehouse, from outdoor weather (task 3).
/// Model (declared): a zone's air is a mix of indoor air (heated warehouse, INDOORTEMP and INDOORRH) and outdoor air, in
/// the zone's outdoorAirShare (custom object StorageZone, data/basketloop/storageZones.csv). Vapour pressure and
/// temperature are mixed; RH = e / es(T), with the Magnus formula (WMO). Thresholds from the GCCA storage manual for
/// candy: watching above 50% RH, warning above 60% RH. Sensitive stock: shippable lots of every component except
/// packaging. A lot's zone is ProductInventory.locationNumber.
/// Expected numbers: scripts/reference_humidity.py.
Class BasketLoop.Humidity
{

Parameter SITE = "LOC-WARE-001";

Parameter OUTDOOR = "OUTDOOR";

Parameter INDOORTEMP = 18;

Parameter INDOORRH = 40;

Parameter WATCH = 50;

Parameter WARN = 60;

/// Hours ahead of the business clock that the humidity risk looks at.
Parameter HORIZON = 72;

/// Product category that humidity does not damage.
Parameter NOTSENSITIVE = "Packaging";

/// Saturation vapour pressure over water in hPa (Magnus, WMO coefficients), temperature in Celsius.
ClassMethod SaturationPressure(pTemp As %Numeric) As %Numeric
{
	quit 6.112 * $zexp(17.62 * pTemp / (243.12 + pTemp))
}

/// Temperature and RH of a zone that takes pShare of its air from outside.
ClassMethod ZoneClimate(pTempOut As %Numeric, pRhOut As %Numeric, pShare As %Numeric, Output pTemp As %Numeric, Output pRh As %Numeric)
{
	set indoor = ..#INDOORRH / 100 * ..SaturationPressure(..#INDOORTEMP)
	set e = (pShare * pRhOut / 100 * ..SaturationPressure(pTempOut)) + ((1 - pShare) * indoor)
	set pTemp = (pShare * pTempOut) + ((1 - pShare) * ..#INDOORTEMP)
	set pRh = 100 * e / ..SaturationPressure(pTemp)
}

/// Hours of an Open-Meteo answer moved by pShiftSecs onto the business timeline:
/// [{"time": "YYYY-MM-DD HH:MM:SS", "temperature", "humidity", "dewPoint"}], hours without humidity left out.
ClassMethod FromOpenMeteo(pAnswer As %DynamicObject, pShiftSecs As %Integer = 0) As %DynamicArray
{
	set out = [], h = pAnswer.hourly
	set time = h.%Get("time"), temp = h.%Get("temperature_2m"), rh = h.%Get("relative_humidity_2m"), dew = h.%Get("dew_point_2m")
	for i=0:1:time.%Size()-1 {
		continue:(rh.%Get(i)="")||(temp.%Get(i)="")
		set t = ##class(BasketLoop.Inbound).FromSecs(##class(BasketLoop.Inbound).Secs($translate(time.%Get(i), "T", " ")_":00") + pShiftSecs)
		do out.%Push({"time": (t), "temperature": (temp.%Get(i)), "humidity": (rh.%Get(i)), "dewPoint": ($select($isobject(dew):dew.%Get(i), 1:""))})
	}
	quit out
}

/// The recorded week (replay mode), its first day moved to the business date. pHours as in FromOpenMeteo.
ClassMethod ReadReplay(pFile As %String, Output pHours As %DynamicArray, Output pSource As %String) As %Status
{
	set sc = $$$OK
	try {
		set stream = ##class(%Stream.FileCharacter).%New()
		$$$ThrowOnError(stream.LinkToFile(pFile))
		set answer = ##class(%DynamicObject).%FromJSON(stream)
		set first = $piece(answer.hourly.time.%Get(0), "T", 1)
		set today = $piece(##class(BasketLoop.Clock).Now(), " ", 1)
		set shift = ##class(BasketLoop.Inbound).Secs(today_" 00:00:00") - ##class(BasketLoop.Inbound).Secs(first_" 00:00:00")
		set pHours = ..FromOpenMeteo(answer, shift)
		set pSource = "Open-Meteo, Harrisburg PA, recorded "_first_" (replayed from "_today_")"
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Save one HumidityReading per hour for the outdoor air and for every storage zone. Idempotent (uid per zone and hour).
ClassMethod Import(pHours As %DynamicArray, pSource As %String, Output pCount As %Integer) As %Status
{
	set sc = $$$OK, pCount = 0
	try {
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, outdoorAirShare FROM SC_Data.StorageZone")
		while rs.%Next() { set zones(rs.uid) = +rs.outdoorAirShare }
		set now = ##class(BasketLoop.Inbound).Secs(##class(BasketLoop.Clock).Now())
		set iter = pHours.%GetIterator()
		while iter.%GetNext(, .hour) {
			set future = (##class(BasketLoop.Inbound).Secs(hour.time) > now)
			$$$ThrowOnError(..Save(..#OUTDOOR, hour.time, hour.temperature, hour.humidity, hour.dewPoint, pSource, future))
			set zone = ""
			for {
				set zone = $order(zones(zone), 1, share) quit:zone=""
				do ..ZoneClimate(hour.temperature, hour.humidity, share, .t, .rh)
				$$$ThrowOnError(..Save(zone, hour.time, t, rh, "", "Zone model on "_pSource, future))
			}
			set pCount = pCount + 1
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Remember the last import: the mode asked for, the mode used (replay when historical or live failed) and the source.
ClassMethod NoteImport(pRequested As %String, pUsed As %String, pSource As %String, pHours As %Integer, pWhy As %String = "")
{
	set ^BasketLoop("weather") = {"requested": (pRequested), "used": (pUsed), "source": (pSource), "hours": (+pHours), "why": (pWhy), "clock": (##class(BasketLoop.Clock).Now())}.%ToJSON()
}

/// The last import as noted by NoteImport, or "".
ClassMethod LastImport() As %DynamicObject
{
	quit:$get(^BasketLoop("weather"))="" ""
	quit ##class(%DynamicObject).%FromJSON(^BasketLoop("weather"))
}

ClassMethod Save(pZone As %String, pTime As %String, pTemp As %Numeric, pRh As %Numeric, pDew As %Numeric, pSource As %String, pForecast As %Boolean) As %Status [ Private ]
{
	set uid = "WX-"_pZone_"-"_$translate(pTime, " :-", "T")
	set r = ##class(BasketLoop.Reservations).OpenByUid("SC.Data.HumidityReading", uid)
	set:'$isobject(r) r = ##class(SC.Data.HumidityReading).%New(), r.uid = uid
	set r.siteLocationId = ..#SITE, r.zoneId = pZone, r.readingTime = pTime
	set r.relativeHumidity = $fnumber(pRh, "", 1), r.temperature = $fnumber(pTemp, "", 1)
	set r.dewPoint = $select(pDew="":"", 1:$fnumber(pDew, "", 1)), r.source = $extract(pSource, 1, 250), r.isForecast = pForecast
	quit r.%Save()
}

/// A zone in the next HORIZON hours after pNow: first hour above WARN, max RH, hours above WARN and above WATCH.
ClassMethod Outlook(pZone As %String, pNow As %String, Output pFirstWarn As %String, Output pFirst As %DynamicObject, Output pMax As %Numeric, Output pWarnHours As %Integer, Output pWatchHours As %Integer) As %Status
{
	set (pFirstWarn, pFirst, pMax) = "", (pWarnHours, pWatchHours) = 0
	set from = ##class(BasketLoop.Inbound).Secs(pNow)
	set to = ##class(BasketLoop.Inbound).FromSecs(from + (..#HORIZON * 3600))
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT readingTime, relativeHumidity, temperature FROM SC_Data.HumidityReading WHERE zoneId = ? AND readingTime > ? AND readingTime <= ? ORDER BY readingTime", pZone, pNow, to)
	while rs.%Next() {
		set rh = +rs.relativeHumidity
		set:(pMax="")||(rh>pMax) pMax = rh
		set:rh>..#WATCH pWatchHours = pWatchHours + 1
		continue:rh<=..#WARN
		set pWarnHours = pWarnHours + 1
		if pFirstWarn = "" {
			set pFirstWarn = rs.readingTime
			set outdoor = ##class(BasketLoop.Reservations).OpenByUid("SC.Data.HumidityReading", "WX-"_..#OUTDOOR_"-"_$translate(rs.readingTime, " :-", "T"))
			set pFirst = {"time": (rs.readingTime), "humidity": (rh), "temperature": (+rs.temperature)}
			if $isobject(outdoor) { set pFirst.outdoorHumidity = +outdoor.relativeHumidity, pFirst.outdoorTemperature = +outdoor.temperature }
		}
	}
	quit $$$OK
}

/// Sensitive stock in a zone: shippable lots, not packaging. pDetail(component) = units; pMain = component with most units.
ClassMethod SensitiveStock(pZone As %String, Output pUnits As %Numeric, Output pValue As %Numeric, Output pDetail, Output pMain As %String) As %Status
{
	kill pDetail
	set pUnits = 0, pValue = 0, pMain = ""
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, productId, quantity FROM SC_Data.ProductInventory WHERE locationNumber = ? AND quantity > 0", pZone)
	while rs.%Next() {
		continue:##class(BasketLoop.Cube.Util).ProductCategory(rs.productId)=..#NOTSENSITIVE
		continue:'##class(BasketLoop.Reservations).IsShippable(rs.uid)
		set pDetail(rs.productId) = $get(pDetail(rs.productId)) + rs.quantity
		set pUnits = pUnits + rs.quantity, pValue = pValue + (rs.quantity * ##class(BasketLoop.Cube.Util).UnitCost(rs.productId))
	}
	set p = "", best = 0
	for { set p = $order(pDetail(p), 1, u) quit:p=""  if u > best { set best = u, pMain = p } }
	quit $$$OK
}

/// The zone, other than pExclude, with the lowest max RH in the next HORIZON hours (then the lowest outdoor air share).
ClassMethod DriestZone(pExclude As %String, pNow As %String, Output pMax As %Numeric) As %String
{
	set best = "", pMax = ""
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, outdoorAirShare FROM SC_Data.StorageZone ORDER BY outdoorAirShare, uid")
	while rs.%Next() {
		continue:rs.uid=pExclude
		do ..Outlook(rs.uid, pNow, , , .max)
		if (best = "") || ((max '= "") && (max < pMax)) { set best = rs.uid, pMax = max }
	}
	quit best
}

/// Sam moves the sensitive stock of a zone to another zone (ProductInventory.locationNumber). pResult = {lots, units}.
ClassMethod MoveSensitive(pFrom As %String, pTo As %String, Output pResult As %DynamicObject) As %Status
{
	set pResult = {"from": (pFrom), "to": (pTo), "lots": 0, "units": 0}
	set sc = $$$OK
	try {
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, uid, productId, quantity FROM SC_Data.ProductInventory WHERE locationNumber = ? AND quantity > 0", pFrom)
		while rs.%Next() {
			continue:##class(BasketLoop.Cube.Util).ProductCategory(rs.productId)=..#NOTSENSITIVE
			continue:'##class(BasketLoop.Reservations).IsShippable(rs.uid)
			set lot = ##class(SC.Data.ProductInventory).%OpenId(rs.ID)
			set lot.locationNumber = pTo
			$$$ThrowOnError(lot.%Save())
			set pResult.lots = pResult.lots + 1, pResult.units = pResult.units + rs.quantity
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Sam keeps the stock where it is: the humidity risk of the zone turns Accepted for its current first hour above WARN.
ClassMethod Accept(pZone As %String) As %Status
{
	set risk = ##class(BasketLoop.Risk.Engine).Current(..RiskUid(pZone))
	quit:'$isobject(risk) $$$ERROR($$$GeneralError, "No humidity risk for "_pZone)
	set risk.status = "Accepted"
	quit risk.%Save()
}

ClassMethod RiskUid(pZone As %String) As %String
{
	quit "HUMIDITY-"_pZone
}

/// The next HORIZON hours after the business clock, for the chart of the page (GET /api/basketloop/v1/humidity):
/// pResult = {from, to, watch, warn, source, series: [{zone, name, outdoorAirShare, points: [{time, rh}], max, maxAt,
/// firstWarn, warnHours, sensitiveUnits}]}. Outdoor air first, then the zones from the most outdoor air to the least.
/// Readings as saved by Import (SC.Data.HumidityReading); first hour above WARN and max as in Outlook.
ClassMethod Next72h(Output pResult As %DynamicObject) As %Status
{
	set sc = $$$OK
	try {
		set now = ##class(BasketLoop.Clock).Now()
		set to = ##class(BasketLoop.Inbound).FromSecs(##class(BasketLoop.Inbound).Secs(now) + (..#HORIZON * 3600))
		set w = ..LastImport()
		set pResult = {"from": (now), "to": (to), "watch": (..#WATCH), "warn": (..#WARN), "source": ($select($isobject(w):w.source, 1:"")), "series": []}
		set zones(0, ..#OUTDOOR) = $listbuild("Outdoor air", 1)
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, name, outdoorAirShare FROM SC_Data.StorageZone WHERE siteLocationId = ? ORDER BY outdoorAirShare DESC, uid", ..#SITE)
		while rs.%Next() { set zones($increment(n), rs.uid) = $listbuild(rs.name, +rs.outdoorAirShare) }
		set i = ""
		for {
			set i = $order(zones(i)) quit:i=""
			set zone = $order(zones(i, "")), info = zones(i, zone)
			set s = {"zone": (zone), "name": ($list(info, 1)), "outdoorAirShare": ($list(info, 2)), "points": []}
			set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT readingTime, relativeHumidity FROM SC_Data.HumidityReading WHERE zoneId = ? AND readingTime > ? AND readingTime <= ? ORDER BY readingTime", zone, now, to)
			while rs.%Next() {
				set rh = +rs.relativeHumidity
				do s.points.%Push({"time": (rs.readingTime), "rh": (rh)})
				if (s.max = "") || (rh > s.max) { set s.max = rh, s.maxAt = rs.readingTime }
			}
			$$$ThrowOnError(..Outlook(zone, now, .firstWarn, , , .warnHours))
			set s.firstWarn = firstWarn, s.warnHours = warnHours
			if zone '= ..#OUTDOOR {
				$$$ThrowOnError(..SensitiveStock(zone, .units))
				set s.sensitiveUnits = units
			}
			do pResult.series.%Push(s)
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Zone of a component: where its latest-expiring lot is stored (a received lot goes there too).
ClassMethod ZoneOf(pComponent As %String) As %String
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 1 locationNumber FROM SC_Data.ProductInventory WHERE productId = ? AND locationNumber IS NOT NULL ORDER BY expirationDate DESC", pComponent)
	quit $select(rs.%Next():rs.locationNumber, 1:"")
}

/// Declared zones (data/basketloop): StorageZone objects, and the zone of every lot from its component.
/// pVerbose = 0 inside a REST request, where a write would go into the HTTP response.
ClassMethod LoadZones(pDir As %String, pVerbose As %Boolean = 1) As %Status
{
	set sc = $$$OK
	try {
		$$$ThrowOnError(..ReadCsv(pDir_"storageZones.csv", .zones))
		for i=1:1:zones {
			set z = ##class(BasketLoop.Reservations).OpenByUid("SC.Data.StorageZone", zones(i, "ZoneId"))
			set:'$isobject(z) z = ##class(SC.Data.StorageZone).%New(), z.uid = zones(i, "ZoneId")
			set z.name = zones(i, "Name"), z.outdoorAirShare = zones(i, "OutdoorAirShare"), z.siteLocationId = ..#SITE
			$$$ThrowOnError(z.%Save())
		}
		$$$ThrowOnError(..ReadCsv(pDir_"componentZones.csv", .map))
		set lots = 0
		for i=1:1:map {
			set rs = ##class(%SQL.Statement).%ExecDirect(, "UPDATE SC_Data.ProductInventory SET locationNumber = ? WHERE productId = ?", map(i, "ZoneId"), map(i, "ProductId"))
			if rs.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLCode, rs.%SQLCODE, rs.%Message)) }
			set lots = lots + rs.%ROWCOUNT
		}
		write:pVerbose "Zones: ", zones, " storage zones, ", lots, " lots placed", !
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Small CSV reader (no quoted commas): pRows(n, header) = value, pRows = number of rows.
ClassMethod ReadCsv(pFile As %String, Output pRows) As %Status [ Private ]
{
	kill pRows
	set pRows = 0
	set stream = ##class(%Stream.FileCharacter).%New()
	set sc = stream.LinkToFile(pFile)
	quit:'sc sc
	quit:'stream.Size $$$ERROR($$$GeneralError, "Empty or missing file "_pFile)
	set head = $zstrip(stream.ReadLine(), "*C")
	while 'stream.AtEnd {
		set line = $zstrip(stream.ReadLine(), "*C")
		continue:line=""
		set pRows = pRows + 1
		for k=1:1:$length(head, ",") { set pRows(pRows, $piece(head, ",", k)) = $piece(line, ",", k) }
	}
	quit $$$OK
}

}
