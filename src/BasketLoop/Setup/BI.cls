/// External BI (Power BI, bi/BasketLoop-Inbound.pbix and its source bi/powerbi/): SQL views in schema BasketLoop_BI and
/// a read-only SQL user that sees only them, reached over ODBC (driver InterSystems IRIS ODBC35). Every number of the
/// report "Inbound: who to call" comes from these views; the definition is next to each view. Expected numbers:
/// scripts/reference_bi.py.
Class BasketLoop.Setup.BI
{

Parameter ROLE = "BasketLoopBI";

Parameter USER = "bi";

/// Demo password of the read-only user (it reads the public contest dataset). On a public server change it with
/// do ##class(BasketLoop.Setup.BI).SetPassword("...") and give the new one to Power BI (data source credentials).
Parameter PASSWORD = "bi-readonly";

Parameter VIEWS = "LateInbound,CallFirst,SupplierScorecard";

/// One row per line of a supply shipment that has not arrived and is late in at least one of two ways:
/// - past ETA: its estimated time of arrival is before the last arrival recorded in the dataset (Friday 11 Dec 2026
///   09:00, the data snapshot; trucks Sam confirms at the dock do not move it), so it should be here already;
/// - expected late: its estimated time of arrival is after the date CrunchCo requested (SCO KPI
///   InboundNotArrivedLateVsRequested).
/// lateness = Both, Past ETA only or Expected late only: disjoint, so a truck is counted once.
/// daysPastEta = days from the ETA to the snapshot; daysAfterRequested = days from the requested date to the ETA.
XData LateInbound [ MimeType = application/sql ]
{
SELECT sh.uid AS shipmentId, SUBSTRING(sh.uid, 1, 8) AS truck, sh.supplierId AS supplierId,
  %EXACT(s.name) AS supplier, sh.estimatedTimeOfArrival AS eta, sh.requestedTimeOfArrival AS requested,
  CASE WHEN sh.estimatedTimeOfArrival < c.cutoff AND sh.estimatedTimeOfArrival > sh.requestedTimeOfArrival THEN 'Both'
       WHEN sh.estimatedTimeOfArrival < c.cutoff THEN 'Past ETA only'
       ELSE 'Expected late only' END AS lateness,
  CASE WHEN sh.estimatedTimeOfArrival < c.cutoff THEN ROUND(DATEDIFF('hh', sh.estimatedTimeOfArrival, c.cutoff) / 24.0, 1) END AS daysPastEta,
  CASE WHEN sh.estimatedTimeOfArrival > sh.requestedTimeOfArrival THEN ROUND(DATEDIFF('hh', sh.requestedTimeOfArrival, sh.estimatedTimeOfArrival) / 24.0, 1) END AS daysAfterRequested,
  l.productId AS component, %EXACT(p.name) AS componentName, l.quantityShipped AS units
FROM SC_Data.SupplyShipment sh
  JOIN SC_Data.Supplier s ON s.uid = sh.supplierId
  JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = sh.uid
  LEFT JOIN SC_Data.Product p ON p.uid = l.productId,
  (SELECT MAX(actualTimeOfArrival) AS cutoff FROM SC_Data.SupplyShipment
    WHERE notes IS NULL OR NOT (notes %STARTSWITH 'Confirmed at the dock in BasketLoop')) c
WHERE sh.actualTimeOfArrival IS NULL
  AND (sh.estimatedTimeOfArrival < c.cutoff OR sh.estimatedTimeOfArrival > sh.requestedTimeOfArrival)
}

/// The trucks not arrived yet that carry a component short today (the engine's ComponentShortage risks: units the
/// backlog due by today needs beyond the free shippable stock). callFirst = Yes for the nearest of them, the truck of
/// Sam's dock check-in issue (the engine's DockCheckIn risk); samDecision = what Sam did with it today.
XData CallFirst [ MimeType = application/sql ]
{
SELECT r.productId AS component, %EXACT(p.name) AS componentName, r.quantity AS unitsShortToday,
  sh.uid AS shipmentId, SUBSTRING(sh.uid, 1, 8) AS truck, %EXACT(s.name) AS supplier,
  sh.estimatedTimeOfArrival AS eta, SUM(l.quantityShipped) AS unitsOnTruck,
  CASE WHEN d.uid IS NULL THEN 'No' ELSE 'Yes' END AS callFirst, d.deadline AS expectedArrival,
  CASE %EXACT(d.status) WHEN 'Open' THEN 'Waiting for Sam' WHEN 'Reminded' THEN 'Supplier reminded today' END AS samDecision
FROM SC_Data.RiskItem r
  JOIN SC_Data.SupplyShipmentLine l ON l.productId = r.productId
  JOIN SC_Data.SupplyShipment sh ON sh.uid = l.supplyShipmentId
  JOIN SC_Data.Supplier s ON s.uid = sh.supplierId
  LEFT JOIN SC_Data.Product p ON p.uid = r.productId
  LEFT JOIN SC_Data.RiskItem d ON d.riskType = 'DockCheckIn' AND d.status <> 'Resolved' AND d.subjectId = sh.uid AND d.productId = r.productId
WHERE r.riskType = 'ComponentShortage' AND r.status <> 'Resolved' AND sh.actualTimeOfArrival IS NULL
GROUP BY r.ID, %EXACT(sh.uid)
}

/// Per supplier, its delivered shipments of the dataset (trucks Sam confirms are left out): the share that arrived
/// after the date the supplier promised (committed) and after the date CrunchCo requested.
XData SupplierScorecard [ MimeType = application/sql ]
{
SELECT s.uid AS supplierId, %EXACT(s.name) AS supplier, %EXACT(s.type) AS supplierType, COUNT(*) AS delivered,
  ROUND(100.0 * SUM(CASE WHEN sh.actualTimeOfArrival > sh.committedTimeOfArrival THEN 1 ELSE 0 END) / COUNT(*), 1) AS pctLateVsPromised,
  ROUND(100.0 * SUM(CASE WHEN sh.actualTimeOfArrival > sh.requestedTimeOfArrival THEN 1 ELSE 0 END) / COUNT(*), 1) AS pctLateVsRequested
FROM SC_Data.Supplier s
  JOIN SC_Data.SupplyShipment sh ON sh.supplierId = s.uid
WHERE sh.actualTimeOfArrival IS NOT NULL
  AND (sh.notes IS NULL OR NOT (sh.notes %STARTSWITH 'Confirmed at the dock in BasketLoop'))
GROUP BY %EXACT(s.uid)
}

/// Create (or replace) the views, the role with SELECT on them only, and the read-only user. Idempotent.
ClassMethod Run() As %Status
{
	set sc = $$$OK
	try {
		$$$ThrowOnError(..Role())
		for i = 1:1:$length(..#VIEWS, ",") {
			set view = $piece(..#VIEWS, ",", i)
			set xdata = ##class(%Dictionary.CompiledXData).%OpenId($classname()_"||"_view, , .sc)
			$$$ThrowOnError(sc)
			set sql = ""
			do xdata.Data.Rewind()
			while 'xdata.Data.AtEnd { set sql = sql_xdata.Data.Read(32000) }
			$$$ThrowOnError(..Exec("CREATE OR REPLACE VIEW BasketLoop_BI."_view_" AS "_sql))
			$$$ThrowOnError(..Exec("GRANT SELECT ON BasketLoop_BI."_view_" TO "_..#ROLE))
		}
		$$$ThrowOnError(..User())
		write "BI: views ", ..#VIEWS, " for user ", ..#USER, !
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Change the password of the read-only user (public server).
ClassMethod SetPassword(pPassword As %String) As %Status
{
	new $namespace
	set $namespace = "%SYS"
	set props("Password") = pPassword
	quit ##class(Security.Users).Modify(..#USER, .props)
}

/// Role with read access to the SC database; its only SQL privileges are SELECT on the views (granted in Run).
ClassMethod Role() As %Status [ Private ]
{
	new $namespace
	set $namespace = "%SYS"
	quit:##class(Security.Roles).Exists(..#ROLE) $$$OK
	quit ##class(Security.Roles).Create(..#ROLE, "BasketLoop BI: read the BasketLoop_BI views", "%DB_SC:R")
}

ClassMethod User() As %Status [ Private ]
{
	new $namespace
	set $namespace = "%SYS"
	quit:##class(Security.Users).Exists(..#USER) $$$OK
	quit ##class(Security.Users).Create(..#USER, ..#ROLE, ..#PASSWORD, "BasketLoop BI (read only)", "SC")
}

ClassMethod Exec(pSql As %String) As %Status [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, pSql)
	quit:rs.%SQLCODE<0 $$$ERROR($$$SQLCode, rs.%SQLCODE, rs.%Message)
	quit $$$OK
}

}
