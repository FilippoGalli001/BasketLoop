/// Inbound trucks for the Monday Brief: which overdue trucks carry a component, which one is the nearest, and what
/// happens when Sam confirms a truck at the dock or reminds its supplier.
/// Definitions (business clock, never the system date):
/// - overdue: supply shipment not Delivered whose estimated time of arrival is before the clock;
/// - expected arrival = max(clock, ETA) + the supplier's typical delay: 80th percentile (nearest rank) of
///   actual - estimated time of arrival over its delivered shipments;
/// - nearest truck for a component: earliest expected arrival, then earliest ETA, then most units, then shipment id.
/// Expected numbers: scripts/reference_dock.py.
Class MondayBrief.Inbound
{

Parameter DELIVERED = "Delivered";

/// Overdue trucks carrying pComponent, nearest first: trucks(n) = $lb(shipmentId, supplierId, eta, expected, units).
ClassMethod OverdueTrucks(pComponent As %String, Output trucks, Output pUnits As %Numeric) As %Status
{
	kill trucks
	set pUnits = 0, sc = $$$OK
	try {
		set now = ##class(MondayBrief.Clock).Now(), nowSecs = ..Secs(now)
		$$$ThrowOnError(..TypicalDelay(.delay))
		set sql = "SELECT s.uid, s.supplierId, s.estimatedTimeOfArrival AS eta, s.status, l.quantityShipped "_
			"FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.SupplyShipment s ON s.uid = l.supplyShipmentId "_
			"WHERE l.productId = ? AND s.estimatedTimeOfArrival < ?"
		set rs = ##class(%SQL.Statement).%ExecDirect(, sql, pComponent, now)
		while rs.%Next() {
			continue:rs.status=..#DELIVERED
			set units(rs.uid) = $get(units(rs.uid)) + rs.quantityShipped
			set info(rs.uid) = $listbuild(rs.supplierId, rs.eta)
		}
		set id = ""
		for {
			set id = $order(info(id), 1, row) quit:id=""
			set eta = $list(row, 2), etaSecs = ..Secs(eta)
			set expected = $select(etaSecs > nowSecs:etaSecs, 1:nowSecs) + $get(delay($list(row, 1)), 0)
			// Sort key: expected arrival, ETA, most units first, shipment id.
			set key = $justify(expected, 12)_"|"_$justify(etaSecs, 12)_"|"_$justify(1E9 - units(id), 10)_"|"_id
			set sorted(key) = $listbuild(id, $list(row, 1), eta, ..FromSecs(expected), units(id))
			set pUnits = pUnits + units(id)
		}
		set key = "", n = 0
		for { set key = $order(sorted(key), 1, row) quit:key=""  set n = n + 1, trucks(n) = row }
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Typical delay per supplier in seconds: delay(supplierId) = 80th percentile (nearest rank) of actual - estimated
/// time of arrival over the supplier's delivered shipments.
ClassMethod TypicalDelay(Output delay) As %Status
{
	kill delay
	set sc = $$$OK
	try {
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, supplierId, estimatedTimeOfArrival AS eta, actualTimeOfArrival AS ata, status FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NOT NULL AND estimatedTimeOfArrival IS NOT NULL")
		while rs.%Next() {
			continue:rs.status'=..#DELIVERED
			set d = ..Secs(rs.ata) - ..Secs(rs.eta)
			set n(rs.supplierId) = $get(n(rs.supplierId)) + 1, deltas(rs.supplierId, d, rs.uid) = ""
		}
		set sup = ""
		for {
			set sup = $order(n(sup), 1, count) quit:sup=""
			set rank = 0.8 * count, rank = $select(rank = (rank \ 1):rank, 1:(rank \ 1) + 1)
			set d = "", i = 0
			for { set d = $order(deltas(sup, d)) quit:d=""  set id = "" for { set id = $order(deltas(sup, d, id)) quit:id=""  set i = i + 1 quit:i=rank } quit:i=rank }
			set delay(sup) = d
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// One truck: $lb(supplierId, eta, expected, units of pComponent), or "" if it is not overdue or does not carry it.
ClassMethod Truck(pShipmentId As %String, pComponent As %String) As %List
{
	quit:'..OverdueTrucks(pComponent, .trucks) ""
	set n = ""
	for { set n = $order(trucks(n), 1, row) quit:n=""  quit:$list(row, 1)=pShipmentId }
	quit:n="" ""
	quit $listbuild($list(row, 2), $list(row, 3), $list(row, 4), $list(row, 5))
}

/// What the truck carries, for the issue texts: "440 Candy Canes, 370 ..." (all its lines).
ClassMethod Contents(pShipmentId As %String) As %String
{
	set out = "", rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, quantityShipped FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = ? ORDER BY lineNumber", pShipmentId)
	while rs.%Next() { set out = out_$select(out="":"", 1:", ")_(+rs.quantityShipped)_" "_##class(MondayBrief.Cube.Util).ProductName(rs.productId) }
	quit out
}

/// Sam confirms the truck at the dock: one lot per shipment line, then the shipment is Delivered at the business clock.
/// The lot expires on the latest expiration date of the lots of that component in stock (declared assumption: the
/// shipment lines carry no expiration date) and goes to the storage zone of its component. pResult = {shipmentId, lots: [{lotId, productId, quantity, expirationDate}]}.
ClassMethod ConfirmArrival(pShipmentId As %String, pDecisionId As %String, Output pResult As %DynamicObject) As %Status
{
	set pResult = {"shipmentId": (pShipmentId), "lots": []}
	// Roll back only the transaction opened here, never the caller's (a test, or a BPL).
	set sc = $$$OK, tl = $tlevel
	try {
		set ship = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.SupplyShipment", pShipmentId)
		if '$isobject(ship) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Unknown supply shipment "_pShipmentId)) }
		if ship.status = ..#DELIVERED { $$$ThrowStatus($$$ERROR($$$GeneralError, "Supply shipment "_pShipmentId_" is already delivered")) }
		set now = ##class(MondayBrief.Clock).Now()
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, productId, quantityShipped, unitOfMeasure FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = ? ORDER BY lineNumber", pShipmentId)
		while rs.%Next() {
			set lines($increment(lines)) = $listbuild(rs.uid, rs.productId, rs.quantityShipped, rs.unitOfMeasure)
			set:'$data(exp(rs.productId)) exp(rs.productId) = ..LatestExpiration(rs.productId), zone(rs.productId) = ##class(MondayBrief.Humidity).ZoneOf(rs.productId)
		}
		tstart
		for i=1:1:$get(lines) {
			set line = lines(i), product = $list(line, 2)
			if exp(product) = "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "No lot of "_product_" in stock to take the expiration date from")) }
			set lot = ##class(SC.Data.ProductInventory).%New()
			set lot.uid = "IN-"_$list(line, 1), lot.productId = product, lot.siteLocationId = ship.destinationLocationId
			set lot.quantity = $list(line, 3), lot.quantityReserved = 0, lot.quantityUom = $select($list(line, 4)'="":$list(line, 4), 1:"Each")
			set lot.expirationDate = exp(product), lot.storageDate = now, lot.lotNumber = pShipmentId, lot.locationNumber = zone(product)
			$$$ThrowOnError(lot.%Save())
			do pResult.lots.%Push({"lotId": (lot.uid), "productId": (product), "quantity": (+lot.quantity), "expirationDate": (lot.expirationDate)})
		}
		set ship.status = ..#DELIVERED, ship.actualTimeOfArrival = now, ship.deliveredDateTime = now
		set ship.notes = "Confirmed at the dock in the Monday Brief ("_pDecisionId_")"
		$$$ThrowOnError(ship.%Save())
		tcommit
	} catch ex {
		set sc = ex.AsStatus()
	}
	while $tlevel > tl { trollback 1 }
	quit sc
}

/// Latest expiration date of the lots of a component in stock (quantity > 0), "" if there is none.
ClassMethod LatestExpiration(pComponent As %String) As %String
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT MAX(expirationDate) AS e FROM SC_Data.ProductInventory WHERE productId = ? AND quantity > 0", pComponent)
	quit $select(rs.%Next():rs.e, 1:"")
}

/// Record that the supplier of the nearest truck of pComponent was reminded now (the dock risk turns Reminded until
/// the next business day). The reminder itself goes through the Production (MondayBrief Supplier Portal).
ClassMethod MarkReminded(pComponent As %String) As %Status
{
	set risk = ##class(MondayBrief.Reservations).OpenByUid("SC.Data.RiskItem", ##class(MondayBrief.Risk.Engine).DockUid(pComponent))
	quit:'$isobject(risk) $$$ERROR($$$GeneralError, "No dock check-in risk for "_pComponent)
	set risk.remindedAt = ##class(MondayBrief.Clock).Now(), risk.status = "Reminded"
	quit risk.%Save()
}

/// The reminder message for the nearest overdue truck of pComponent, or "" if there is none.
ClassMethod ReminderFor(pComponent As %String, pDecisionId As %String) As MondayBrief.Msg.SupplierReminder
{
	quit:'..OverdueTrucks(pComponent, .trucks) ""
	quit:'$data(trucks(1), row) ""
	set msg = ##class(MondayBrief.Msg.SupplierReminder).%New()
	set msg.supplierId = $list(row, 2), msg.shipmentId = $list(row, 1), msg.componentId = pComponent
	set msg.units = $list(row, 5), msg.eta = $list(row, 3), msg.decisionId = pDecisionId
	set msg.reason = "Shipment "_msg.shipmentId_" ("_msg.units_" "_##class(MondayBrief.Cube.Util).ProductName(pComponent)_") was due "_msg.eta_" and has not arrived. Store orders are waiting for it. Please confirm the delivery time."
	quit msg
}

/// "2026-12-14 07:30:00" -> seconds since day 0.
ClassMethod Secs(pTimestamp As %String) As %Integer
{
	set h = $zdatetimeh($piece(pTimestamp, "."), 3)
	quit ($piece(h, ",") * 86400) + $piece(h, ",", 2)
}

ClassMethod FromSecs(pSecs As %Integer) As %String
{
	quit $zdatetime((pSecs \ 86400)_","_(pSecs # 86400), 3)
}

}
