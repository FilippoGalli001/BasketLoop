/// Scenario Analysis rules for the scarce Christmas components.
/// The scarce components are found from the data: components whose shippable stock (at least 21 days of shelf life at
/// the business clock) is below what the open store orders due by the ship-by date still need. They are allocated
/// together, because a basket can use more than one of them (PROD004 needs a candy cane and a gingerbread pack): a line
/// is served only if all its scarce components fit.
/// Each transformation marks the served lines inside its own snapshot (SalesOrderLine.status = "BLAllocated"); the
/// impacts read the snapshot back. Nothing touches the real tables.
/// Perimeter: orders Open or PartialShip, requested ship date up to the ship-by date (the backlog due by today, in the
/// BasketLoop issues: later orders wait for the inbound trucks), quantity not shipped yet, line not reserved yet.
/// Stock: free units (quantity - quantityReserved) of shippable lots, so units reserved by another decision are not
/// counted twice. Tie-break everywhere: requested ship date, order placed date, order id, line number.
Class BasketLoop.SAM.Allocation
{

Parameter ALLOCATED = "BLAllocated";

/// Transformation "Oldest orders first" (earliest due date): lines in due order, each served if its components fit.
ClassMethod OldestFirst(shipBy As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status
{
	quit ..Allocate("oldest", shipBy, samRunContext, snapshot)
}

/// Transformation "Oldest orders first, and remind the supplier of the nearest overdue truck" (option C): the same
/// plan as OldestFirst; the call action also sends the reminder (BasketLoop.SAM.CallAction).
ClassMethod OldestFirstRemind(shipBy As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status
{
	quit ..Allocate("oldest", shipBy, samRunContext, snapshot)
}

/// Transformation "Most baskets by the ship-by date": exact optimum of how many baskets of each kind to serve
/// (most baskets, then most margin), then the oldest lines of each kind.
ClassMethod MostBaskets(shipBy As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status
{
	quit ..Allocate("most", shipBy, samRunContext, snapshot)
}

/// The lines a policy serves: served(lineId) = "". pPolicy: "oldest" or "most".
ClassMethod Plan(pPolicy As %String, pShipBy As %String, snapshot, Output served, Output avail) As %Status
{
	kill served
	set sc = ..Demand(pShipBy, snapshot, .lines, .avail, .use, .margin)
	quit:'sc sc
	if pPolicy = "most" {
		do ..ServeMostBaskets(.lines, .avail, .use, .margin, .served)
	} else {
		do ..ServeOldestFirst(.lines, .avail, .use, .served)
	}
	quit $$$OK
}

/// Apply Sam's choice on the live data: compute the plan of the chosen rule on the real tables and reserve every
/// served line (whole BOM, first expiring lots first). pResult = {rule, lines, failed, scarce: [components]}.
/// An error when lines were to be reserved and none could be.
ClassMethod Apply(pRule As %String, pShipBy As %String, pDecisionId As %String, Output pResult As %DynamicObject) As %Status
{
	set pResult = {"rule": (pRule), "lines": 0, "failed": 0, "scarce": []}
	set policy = $case(pRule, "MostBaskets":"most", "OldestFirst":"oldest", "OldestFirstRemind":"oldest", :"")
	quit:policy="" $$$ERROR($$$GeneralError, "Unknown allocation rule "_pRule)
	set sc = ..Plan(policy, pShipBy, ##class(BasketLoop.SAM.LiveTables).%New(), .served, .avail)
	quit:'sc sc
	set comp = ""
	for { set comp = $order(avail(comp)) quit:comp=""  do pResult.scarce.%Push(comp) }
	set lineId = ""
	for {
		set lineId = $order(served(lineId)) quit:lineId=""
		kill prefer
		set sc = ##class(BasketLoop.Reservations).ReserveLine(lineId, "Allocation", pDecisionId, .prefer)
		if sc {
			set pResult.lines = pResult.lines + 1
		} else {
			set pResult.failed = pResult.failed + 1
			set:'$data(first) first = sc
		}
	}
	// Some lines refused: the message says how many. None reserved: the decision did not happen, so it is an error
	// (SCO must not close the issue as done, and option C must not remind the supplier).
	if (pResult.lines = 0) && (pResult.failed > 0) {
		quit $$$ERROR($$$GeneralError, "Allocation "_pRule_": no line reserved, "_pResult.failed_" refused; first: "_$system.Status.GetErrorText(first))
	}
	quit $$$OK
}

ClassMethod Allocate(policy As %String, shipBy As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status [ Private ]
{
	set sc = $$$OK
	try {
		$$$ThrowOnError(..Plan(policy, shipBy, snapshot, .served, .avail))
		set lineId = "", n = 0
		for {
			set lineId = $order(served(lineId)) quit:lineId=""
			set upd = snapshot.Query("UPDATE SC_Data.SalesOrderLine SET status = ? WHERE uid = ?", [].%Push(..#ALLOCATED).%Push(lineId))
			if upd.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLCode, upd.%SQLCODE, upd.%Message)) }
			set n = n + 1
		}
		set left = "", comp = ""
		for { set comp = $order(avail(comp), 1, units) quit:comp=""  set left = left_" "_comp_"="_units }
		do ##class(SC.Core.Analytics.SAM.Util.SAMLogger).LogInfo(samRunContext, snapshot.uid, "BasketLoop "_policy_": "_n_" lines served, available"_left)
	} catch ex {
		set sc = ex.AsStatus()
		do ##class(SC.Core.Analytics.SAM.Util.SAMLogger).LogError(samRunContext, snapshot.uid, ex.DisplayString())
	}
	quit sc
}

/// Walk the lines oldest first; serve a line if every scarce component it needs is still available.
ClassMethod ServeOldestFirst(ByRef lines, ByRef avail, ByRef use, Output served) [ Private ]
{
	kill served
	set key = ""
	for {
		set key = $order(lines(key), 1, line) quit:key=""
		set basket = $list(line, 2), residual = $list(line, 3), fits = 1, comp = ""
		for { set comp = $order(use(basket, comp), 1, per) quit:comp=""  if residual * per > avail(comp) { set fits = 0 quit } }
		continue:'fits
		set comp = ""
		for { set comp = $order(use(basket, comp), 1, per) quit:comp=""  set avail(comp) = avail(comp) - (residual * per) }
		set served($list(line, 1)) = ""
	}
}

/// Group the lines by basket (and residual quantity), let Optimize choose how many of each group to serve,
/// then serve the oldest lines of each group.
ClassMethod ServeMostBaskets(ByRef lines, ByRef avail, ByRef use, ByRef margin, Output served) [ Private ]
{
	kill served
	set key = ""
	for {
		set key = $order(lines(key), 1, line) quit:key=""
		set group = $list(line, 2)_"|"_$list(line, 3), size(group) = $get(size(group)) + 1
	}
	set caps = [], comps = "", comp = ""
	for { set comp = $order(avail(comp), 1, units) quit:comp=""  do caps.%Push(+units) set comps = comps_$listbuild(comp) }
	set types = [], group = ""
	for {
		set group = $order(size(group), 1, count) quit:group=""
		set basket = $piece(group, "|", 1), residual = $piece(group, "|", 2), usage = []
		for i=1:1:$listlength(comps) { do usage.%Push(residual * $get(use(basket, $list(comps, i)), 0)) }
		// Most baskets first, then margin: one basket outweighs any margin (in cents).
		set value = (residual * 10000000) + $normalize(residual * $get(margin(basket)) * 100, 0)
		do types.%Push({"id": (group), "max": (count), "use": (usage), "value": (value)})
	}
	set counts = ##class(%DynamicObject).%FromJSON(..Optimize({"caps": (caps), "types": (types)}.%ToJSON()))
	set key = ""
	for {
		set key = $order(lines(key), 1, line) quit:key=""
		set basket = $list(line, 2), residual = $list(line, 3), group = basket_"|"_residual
		continue:+counts.%Get(group)<=0
		do counts.%Set(group, counts.%Get(group) - 1)
		set comp = ""
		for { set comp = $order(use(basket, comp), 1, per) quit:comp=""  set avail(comp) = avail(comp) - (residual * per) }
		set served($list(line, 1)) = ""
	}
}

/// Exact allocation by dynamic programming over the remaining units of each scarce component (bounded knapsack with
/// one dimension per component). Input JSON: caps (units per component) and types (id, max lines, units used per line
/// of each component, value per line). Output JSON: id -> number of lines to serve. Deterministic: ties keep the
/// first optimum found.
ClassMethod Optimize(pSpec As %String) As %String [ Language = python ]
{
	import json
	import numpy as np

	spec = json.loads(pSpec)
	caps = [int(c) for c in spec["caps"]]
	types = spec["types"]
	shape = tuple(c + 1 for c in caps)
	if int(np.prod(shape)) > 5000000:
		raise ValueError("Too many states for the exact allocation: " + str(shape))
	best = np.full(shape, -1, dtype=np.int64)
	best[(0,) * len(caps)] = 0
	choices = []
	for t in types:
		use = [int(u) for u in t["use"]]
		value = int(t["value"])
		new = best.copy()
		choice = np.zeros(shape, dtype=np.int32)
		for k in range(1, int(t["max"]) + 1):
			shift = [k * u for u in use]
			if any(s > c for s, c in zip(shift, caps)):
				break
			src = tuple(slice(0, c + 1 - s) for s, c in zip(shift, caps))
			dst = tuple(slice(s, c + 1) for s, c in zip(shift, caps))
			prev = best[src]
			cand = np.where(prev >= 0, prev + k * value, -1)
			better = cand > new[dst]
			new[dst] = np.where(better, cand, new[dst])
			choice[dst] = np.where(better, k, choice[dst])
		choices.append(choice)
		best = new
	state = list(np.unravel_index(int(np.argmax(best)), shape))
	counts = {}
	for t, choice in zip(reversed(types), reversed(choices)):
		k = int(choice[tuple(state)])
		counts[t["id"]] = k
		state = [s - k * int(u) for s, u in zip(state, t["use"])]
	return json.dumps(counts)
}

/// The allocation problem as it stands in a snapshot.
/// lines(sortKey) = $lb(lineId, basket, residual, requestedShipDate) for the lines that need a scarce component;
/// avail(component) = free shippable units of the scarce components; use(basket, component) = units per basket;
/// margin(basket); need(component) = units the lines in the perimeter still need, for every component;
/// stock(component) = free shippable units, for every component with some; due(basket) = $lb(units, lines) of the
/// lines in the perimeter; reserved(basket) = $lb(units, lines) of the lines due by the ship-by date already reserved.
ClassMethod Demand(shipBy As %String, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot, Output lines, Output avail, Output use, Output margin, Output need, Output stock, Output due, Output reserved) As %Status
{
	kill lines, avail, use, margin, need, stock, due, reserved
	set sc = $$$OK
	try {
		do ..Margins(snapshot, .margin)
		set rs = ..Run(snapshot, "SELECT productId, itemId, quantity FROM SC_Data.BOM", [])
		while rs.%Next() { set bom(rs.productId, rs.itemId) = +rs.quantity }
		// Summed here, not with GROUP BY: IRIS returns the SQLUPPER-collated key (the uids have lowercase letters), and
		// snapshot.Query rewrites the SQL with sqlglot, which does not accept %EXACT.
		set rs = ..Run(snapshot, "SELECT salesOrderLineId, quantityShipped FROM SC_Data.SalesShipmentLine", [])
		while rs.%Next() { set shipped(rs.salesOrderLineId) = $get(shipped(rs.salesOrderLineId)) + rs.quantityShipped }
		set sql = "SELECT l.uid, l.productId, l.quantity, l.lineNumber, l.status, o.uid AS orderId, o.requestedShipDate, o.orderPlacedDate "_
			"FROM SC_Data.SalesOrderLine l JOIN SC_Data.SalesOrder o ON o.uid = l.salesOrderId "_
			"WHERE o.orderStatus IN ('Open','PartialShip') AND o.requestedShipDate <= ?"
		set rs = ..Run(snapshot, sql, [].%Push(..EndOfDay(shipBy)))
		while rs.%Next() {
			set residual = rs.quantity - $get(shipped(rs.uid), 0)
			continue:residual<=0
			// Lines reserved by an earlier decision are out of scope (status "Reserved", see BasketLoop.Reservations).
			if rs.status = "Reserved" {
				set r = $get(reserved(rs.productId), $listbuild(0, 0)), reserved(rs.productId) = $listbuild($list(r, 1) + residual, $list(r, 2) + 1)
				continue
			}
			set d = $get(due(rs.productId), $listbuild(0, 0)), due(rs.productId) = $listbuild($list(d, 1) + residual, $list(d, 2) + 1)
			set key = rs.requestedShipDate_"|"_rs.orderPlacedDate_"|"_rs.orderId_"|"_$justify(rs.lineNumber, 8)_"|"_rs.uid
			set all(key) = $listbuild(rs.uid, rs.productId, residual, rs.requestedShipDate)
			set comp = ""
			for { set comp = $order(bom(rs.productId, comp), 1, per) quit:comp=""  set need(comp) = $get(need(comp)) + (residual * per) }
		}
		set rs = ..Run(snapshot, "SELECT productId, expirationDate, quantity, quantityReserved, status FROM SC_Data.ProductInventory WHERE quantity > 0", [])
		while rs.%Next() {
			continue:rs.status="Clearance"
			continue:##class(BasketLoop.Cube.Util).ShelfStatus(rs.expirationDate, rs.quantity)'="Shippable"
			set free = rs.quantity - (+rs.quantityReserved)
			set:free>0 stock(rs.productId) = $get(stock(rs.productId)) + free
		}
		set comp = ""
		for { set comp = $order(need(comp), 1, units) quit:comp=""  set:units>$get(stock(comp), 0) avail(comp) = +$get(stock(comp), 0) }
		set key = ""
		for {
			set key = $order(all(key), 1, line) quit:key=""
			set basket = $list(line, 2), scarce = 0, comp = ""
			for { set comp = $order(avail(comp)) quit:comp=""  if $data(bom(basket, comp)) { set use(basket, comp) = bom(basket, comp), scarce = 1 } }
			set:scarce lines(key) = line
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Validation: a snapshot is valid if it serves at least one line.
ClassMethod HasAllocation(shipBy As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Integer
{
	quit ..ImpactBaskets(shipBy, samRunContext, snapshot) > 0
}

/// Impact "christmasBaskets": baskets served by the ship-by date.
ClassMethod ImpactBaskets(shipBy As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %String
{
	quit $list(..Outcome(shipBy, snapshot), 1)
}

/// Impact "christmasMargin": margin (basket price minus BOM cost) of the baskets served.
ClassMethod ImpactMargin(shipBy As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %String
{
	quit $fnumber($list(..Outcome(shipBy, snapshot), 2), "", 2)
}

/// Impact "lateBasketsLeftOut": baskets not served whose requested ship date is already before the business date.
ClassMethod ImpactLateLeftOut(shipBy As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %String
{
	quit $list(..Outcome(shipBy, snapshot), 3)
}

/// $lb(baskets served, margin served, late baskets left out) for the lines marked in the snapshot.
ClassMethod Outcome(shipBy As %String, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %List [ Private ]
{
	set baskets = 0, total = 0, late = 0
	try {
		$$$ThrowOnError(..Demand(shipBy, snapshot, .lines, .avail, .use, .margin))
		set rs = ..Run(snapshot, "SELECT uid FROM SC_Data.SalesOrderLine WHERE status = ?", [].%Push(..#ALLOCATED))
		while rs.%Next() { set served(rs.uid) = "" }
		set today = ##class(BasketLoop.Clock).Today(), key = ""
		for {
			set key = $order(lines(key), 1, line) quit:key=""
			set residual = $list(line, 3)
			if $data(served($list(line, 1))) {
				set baskets = baskets + residual, total = total + (residual * $get(margin($list(line, 2))))
			} elseif $zdateh($piece($list(line, 4), " ", 1), 3, , , , , , , 99999) < today {
				set late = late + residual
			}
		}
	} catch ex {
		set baskets = 0, total = 0, late = 0
	}
	quit $listbuild(baskets, total, late)
}

/// Basket margin = basket list price (from sales order lines) - sum(BOM quantity * component standard cost).
ClassMethod Margins(snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot, Output margin) [ Private ]
{
	kill margin
	// Aggregated here, not with GROUP BY (see Demand).
	set rs = ..Run(snapshot, "SELECT productId, value, quantity FROM SC_Data.SalesOrderLine WHERE quantity > 0", [])
	while rs.%Next() { set price = rs.value / rs.quantity  set:price>$get(margin(rs.productId)) margin(rs.productId) = price }
	set rs = ..Run(snapshot, "SELECT b.productId, b.quantity, p.standardCost FROM SC_Data.BOM b JOIN SC_Data.Product p ON p.uid = b.itemId", [])
	while rs.%Next() { set cost(rs.productId) = $get(cost(rs.productId)) + (rs.quantity * rs.standardCost) }
	set basket = ""
	for { set basket = $order(cost(basket), 1, c) quit:basket=""  set margin(basket) = $get(margin(basket)) - c }
}

ClassMethod Run(snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot, sql As %String, params As %DynamicArray) As %SQL.StatementResult [ Private ]
{
	set rs = snapshot.Query(sql, params)
	if rs.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLCode, rs.%SQLCODE, rs.%Message)) }
	quit rs
}

/// "2026-12-24" or "2026-12-24 10:00:00" -> "2026-12-24 23:59:59".
ClassMethod EndOfDay(pDate As %String) As %String [ Private ]
{
	quit $piece(pDate, " ", 1)_" 23:59:59"
}

}
