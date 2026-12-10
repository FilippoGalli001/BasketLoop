/// Helpers called from BasketLoop cube source expressions. Every date comparison uses the business clock
/// (BasketLoop.Clock), never the system date, so the numbers do not drift with the day the app is opened.
Class BasketLoop.Cube.Util
{

/// Minimum shelf life, in days, for a lot to be shipped (contest brief: "within the next 3 weeks").
Parameter MINSHELFDAYS = 21;

/// Shelf status of an inventory lot at the business clock time:
/// Empty (quantity 0), Expired (expiration &lt;= now), Under21Days (expiration &lt;= now + 21 days), Shippable.
ClassMethod ShelfStatus(pExpirationDate As %String, pQuantity As %Numeric) As %String
{
	quit:+pQuantity<=0 "Empty"
	quit:pExpirationDate="" "Shippable"
	set secs = ..SecondsFromNow(pExpirationDate)
	quit:secs="" "Shippable"
	quit $select(secs<=0:"Expired", secs<=(..#MINSHELFDAYS*86400):"Under21Days", 1:"Shippable")
}

/// Whole days left before expiration at the business clock time (negative when expired, rounded down).
ClassMethod DaysToExpiry(pExpirationDate As %String) As %Integer
{
	set secs = ..SecondsFromNow(pExpirationDate)
	quit:secs="" ""
	quit secs \ 86400 - ((secs < 0) && (secs # 86400 '= 0))
}

/// Seconds from the business clock to an ODBC timestamp (negative when the timestamp is in the past).
ClassMethod SecondsFromNow(pTimestamp As %String) As %Integer
{
	set t = $zdatetimeh(pTimestamp, 3, , , , , , , , "")
	quit:t="" ""
	set now = $zdatetimeh(##class(BasketLoop.Clock).Now(), 3)
	quit (($piece(t, ",") - $piece(now, ",")) * 86400) + ($piece(t, ",", 2) - $piece(now, ",", 2))
}

/// Purchase value of a lot: quantity times the product's standard cost (set at install from purchase order lines).
ClassMethod StockValue(pProductId As %String, pQuantity As %Numeric) As %Numeric
{
	quit +pQuantity * ..UnitCost(pProductId)
}

ClassMethod UnitCost(pProductId As %String) As %Numeric
{
	quit:pProductId="" 0
	&sql(SELECT standardCost INTO :cost FROM SC_Data.Product WHERE uid = :pProductId)
	quit $select(SQLCODE=0:+cost, 1:0)
}

ClassMethod ProductName(pProductId As %String) As %String
{
	quit:pProductId="" "Unknown"
	&sql(SELECT name INTO :name FROM SC_Data.Product WHERE uid = :pProductId)
	quit $select(SQLCODE=0:name, 1:pProductId)
}

ClassMethod ProductCategory(pProductId As %String) As %String
{
	quit:pProductId="" "Unknown"
	&sql(SELECT productCategory INTO :cat FROM SC_Data.Product WHERE uid = :pProductId)
	quit $select(SQLCODE=0:cat, 1:"Unknown")
}

/// Time window of a humidity reading relative to the business clock: Past, Next72h or Later.
/// Sales order against the business date: Late (Open or PartialShip, units still to ship, requested ship date before
/// today), DueToday, Upcoming, or Done (shipped or closed). 16 CrunchCo orders keep a PartialShip header although every
/// line is shipped: with nothing left to ship they are Done.
ClassMethod OrderLateness(pStatus As %String, pRequestedShipDate As %String, pOrderId As %String) As %String
{
	quit:'$listfind($listbuild("Open", "PartialShip"), pStatus) "Done"
	quit:..LeftToShip(pOrderId)<=0 "Done"
	set days = ..DaysLate(pRequestedShipDate)
	quit $select(days>0:"Late", days=0:"DueToday", 1:"Upcoming")
}

/// Days between the requested ship date and the business date (positive when late), "" without a date.
ClassMethod DaysLate(pRequestedShipDate As %String) As %Integer
{
	set d = $zdateh($piece(pRequestedShipDate, " ", 1), 3, , , , , , , "")
	quit:d="" ""
	quit ##class(BasketLoop.Clock).Today() - d
}

/// Bucket of days late for a late order: "1-3 days", "4-7 days", "8+ days"; "Not late" otherwise.
ClassMethod LateBucket(pStatus As %String, pRequestedShipDate As %String, pOrderId As %String) As %String
{
	quit:..OrderLateness(pStatus, pRequestedShipDate, pOrderId)'="Late" "Not late"
	set days = ..DaysLate(pRequestedShipDate)
	quit $select(days<=3:"1-3 days", days<=7:"4-7 days", 1:"8+ days")
}

/// Units of a sales order still to ship: per line, ordered quantity minus the quantity of its shipment lines (never
/// below zero), summed over the lines. Same residual as BasketLoop.Reservations.OpenLines.
ClassMethod LeftToShip(pOrderId As %String) As %Numeric
{
	quit:pOrderId="" 0
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT l.quantity - COALESCE((SELECT SUM(s.quantityShipped) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId = l.uid), 0) AS residual FROM SC_Data.SalesOrderLine l WHERE l.salesOrderId = ?", pOrderId)
	set n = 0
	while rs.%Next() { set:rs.residual>0 n = n + rs.residual }
	quit n
}

/// Unit price of a sales order line: line value / line quantity (0 for a line without quantity).
ClassMethod UnitPrice(pLineId As %String) As %Numeric
{
	quit:pLineId="" 0
	&sql(SELECT value, quantity INTO :value, :qty FROM SC_Data.SalesOrderLine WHERE uid = :pLineId)
	quit $select((SQLCODE=0)&&(+qty>0):value / qty, 1:0)
}

/// Revenue of a shipment line: quantity shipped x unit price of its order line.
ClassMethod Revenue(pLineId As %String, pQuantityShipped As %Numeric) As %Numeric
{
	quit +pQuantityShipped * ..UnitPrice(pLineId)
}

/// Supplier for people: "Cocoa Ridge Chocolatiers (SUP-0003)".
ClassMethod SupplierName(pSupplierId As %String) As %String
{
	quit:pSupplierId="" ""
	&sql(SELECT name INTO :name FROM SC_Data.Supplier WHERE uid = :pSupplierId)
	quit $select(SQLCODE=0:name_" ("_pSupplierId_")", 1:pSupplierId)
}

/// First 8 characters of a uid, for texts people read (the full uid stays in the data and the API).
ClassMethod ShortId(pUid As %String) As %String
{
	quit $extract(pUid, 1, 8)
}

/// Six-hour block of a reading time for the dashboard chart: "2026-12-15 08:00:00" -> "12-15 06:00".
ClassMethod Block6h(pReadingTime As %String) As %String
{
	quit $extract(pReadingTime, 6, 11)_$translate($justify(($extract(pReadingTime, 12, 13) \ 6) * 6, 2), " ", "0")_":00"
}

ClassMethod HumidityWindow(pReadingTime As %String) As %String
{
	set diff = ..SecondsFromNow(pReadingTime)
	quit:diff="" "Unknown"
	quit $select(diff<0:"Past", diff<=(72*3600):"Next72h", 1:"Later")
}

}
