/// Baskets and their BOM, for the page (GET /api/basketloop/v1/baskets): for each basket the units due by the business
/// date and whether its components cover them; for each component the free shippable stock, today's need, the stock
/// on hand against SCO's inventory thresholds and the overdue trucks that carry it.
/// Definitions (business clock, never the system date):
/// - due: the perimeter of the shortage issue (BasketLoop.SAM.Allocation.Demand): lines of orders Open or PartialShip
///   with requested ship date up to the business date, quantity not shipped yet, line not reserved yet;
/// - reserved: lines with the same dates already reserved by a decision (whole BOM, BasketLoop.Reservations);
/// - free: units of lots with more than 21 days of shelf life, not in clearance, minus the units reserved;
/// - need: units the due lines still need; a component is short when its need is above its free units;
/// - a basket is short when it uses a short component: all its due lines wait for a decision or a truck;
/// - on hand: units of every lot of the site with quantity (expired ones too), against SC.Data.InventoryThreshold;
/// - overdue trucks: BasketLoop.Inbound.OverdueTrucks (not delivered, ETA before the clock), nearest first.
/// Expected numbers: scripts/reference_baskets.py.
Class BasketLoop.Baskets
{

/// The warehouse of the dataset (inventory and thresholds).
Parameter SITE = "LOC-WARE-001";

/// pResult = {referenceTime, dueBy, totals, baskets: [...], components: [...]}.
ClassMethod View(Output pResult As %DynamicObject) As %Status
{
	set sc = $$$OK
	try {
		set now = ##class(BasketLoop.Clock).Now(), today = $piece(now, " ", 1)
		$$$ThrowOnError(##class(BasketLoop.SAM.Allocation).Demand(today, ##class(BasketLoop.SAM.LiveTables).%New(), .lines, .avail, .use, .margin, .need, .stock, .due, .reserved))
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, itemId, quantity FROM SC_Data.BOM")
		while rs.%Next() { set bom(rs.productId, rs.itemId) = +rs.quantity, part(rs.itemId) = "" }
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, quantity FROM SC_Data.ProductInventory WHERE siteLocationId = ? AND quantity > 0", ..#SITE)
		while rs.%Next() { set onHand(rs.productId) = $get(onHand(rs.productId)) + rs.quantity }
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, quantityLowerThreshold AS low, quantityUpperThreshold AS up FROM SC_Data.InventoryThreshold WHERE siteLocationId = ?", ..#SITE)
		while rs.%Next() { set band(rs.productId) = $listbuild(rs.low, rs.up) }

		set totals = {"baskets": 0, "dueUnits": 0, "dueLines": 0, "shortUnits": 0, "shortLines": 0, "readyUnits": 0, "reservedUnits": 0, "reservedLines": 0, "short": []}
		set pResult = {"referenceTime": (now), "dueBy": (today), "totals": (totals), "baskets": [], "components": []}
		set comp = ""
		for { set comp = $order(avail(comp)) quit:comp=""  do totals.short.%Push(comp) }

		set basket = ""
		for {
			set basket = $order(bom(basket)) quit:basket=""
			set d = $get(due(basket), $listbuild(0, 0)), r = $get(reserved(basket), $listbuild(0, 0))
			set b = {"id": (basket), "name": (##class(BasketLoop.Cube.Util).ProductName(basket)), "margin": (+$fnumber($get(margin(basket)), "", 2)), "dueUnits": ($list(d, 1)), "dueLines": ($list(d, 2)), "reservedUnits": ($list(r, 1)), "reservedLines": ($list(r, 2)), "short": [], "components": []}
			set comp = ""
			for {
				set comp = $order(bom(basket, comp), 1, per) quit:comp=""
				do b.components.%Push({"id": (comp), "per": (per)})
				do:$data(avail(comp)) b.short.%Push(comp)
			}
			set b.status = $select(b.dueUnits=0:"nothing due", b.short.%Size():"short", 1:"ready")
			set totals.baskets = totals.baskets + 1
			set totals.dueUnits = totals.dueUnits + b.dueUnits, totals.dueLines = totals.dueLines + b.dueLines
			set totals.reservedUnits = totals.reservedUnits + b.reservedUnits, totals.reservedLines = totals.reservedLines + b.reservedLines
			if b.status = "short" {
				set totals.shortUnits = totals.shortUnits + b.dueUnits, totals.shortLines = totals.shortLines + b.dueLines
			} else {
				set totals.readyUnits = totals.readyUnits + b.dueUnits
			}
			do pResult.baskets.%Push(b)
		}

		set comp = ""
		for {
			set comp = $order(part(comp)) quit:comp=""
			set c = {"id": (comp), "name": (##class(BasketLoop.Cube.Util).ProductName(comp)), "free": (+$get(stock(comp))), "need": (+$get(need(comp))), "onHand": (+$get(onHand(comp))), "trucks": 0, "truckUnits": 0}
			do c.%Set("short", $data(avail(comp)) > 0, "boolean")
			if $data(band(comp), t) {
				set c.lower = +$list(t, 1), c.upper = +$list(t, 2)
				set c.band = $select(c.onHand < c.lower:"below", c.onHand > c.upper:"above", 1:"within")
			}
			$$$ThrowOnError(##class(BasketLoop.Inbound).OverdueTrucks(comp, .trucks, .units))
			if $data(trucks(1), first) {
				set c.trucks = +$order(trucks(""), -1), c.truckUnits = +units
				set c.nextTruck = {"shipmentId": ($list(first, 1)), "supplierId": ($list(first, 2)), "supplier": (##class(BasketLoop.Cube.Util).SupplierName($list(first, 2))), "eta": ($list(first, 3)), "expected": ($list(first, 4)), "units": (+$list(first, 5))}
			}
			do pResult.components.%Push(c)
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

}
