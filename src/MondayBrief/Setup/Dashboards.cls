/// IRIS BI dashboard of the warehouse (task 4): pivots with direct MDX on our cubes and SCO's supply shipment cube,
/// and the dashboard MondayBrief/Warehouse that shows them. Created as IRIS BI folder items by CreateAll, from the
/// definitions below, so the dashboard is in the repository as code. Expected numbers: scripts/reference_dashboard.py.
/// Open it at /csp/mondaybrief/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=MondayBrief/Warehouse.dashboard
Class MondayBrief.Setup.Dashboards
{

Parameter FOLDER = "MondayBrief";

Parameter DASHBOARD = "Warehouse";

/// pivots: name, cube, title, mdx (the viewer runs it as a manual query). widgets: pivot, subtype (pivot = table, or a
/// chart), row, col, rows, cols (12 x 8 grid), chart (optional chart settings, as the dashboard editor stores them).
XData Definitions [ MimeType = application/json ]
{
{
  "pivots": [
    {"name": "Inventory", "cube": "MBInventoryCube", "title": "Inventory value by shelf status (USD, 21-day rule)",
     "mdx": "SELECT [Measures].[stockValue] ON 0, {[shelfStatus].[H1].[status].&[Shippable],[shelfStatus].[H1].[status].&[Under21Days],[shelfStatus].[H1].[status].&[Expired]} ON 1 FROM [MBINVENTORYCUBE]"},
    {"name": "LateOrders", "cube": "MBOrderCube", "title": "Late sales orders by days late",
     "mdx": "WITH MEMBER [Measures].[Orders] AS '[Measures].[%COUNT]' SELECT [Measures].[Orders] ON 0, {[daysLate].[H1].[bucket].&[1-3 days],[daysLate].[H1].[bucket].&[4-7 days],[daysLate].[H1].[bucket].&[8+ days]} ON 1 FROM [MBORDERCUBE]"},
    {"name": "Revenue", "cube": "MBRevenueCube", "title": "Shipped revenue by basket (USD)",
     "mdx": "SELECT [Measures].[revenue] ON 0, ORDER([product].[H1].[product].Members,[Measures].[revenue],BDESC) ON 1 FROM [MBREVENUECUBE]"},
    {"name": "Suppliers", "cube": "SupplyShipmentCube", "title": "Supplier on-time delivery (%)",
     "mdx": "WITH MEMBER [Measures].[On time vs promised] AS '100*(([actualVsCommittedDelivery].[H1].[status].&[Early],[Measures].[%COUNT])+([actualVsCommittedDelivery].[H1].[status].&[OnTime],[Measures].[%COUNT]))/[Measures].[%COUNT]', FORMAT_STRING='#.0' MEMBER [Measures].[On time vs requested] AS '100*(([actualVsRequestedDelivery].[H1].[status].&[Early],[Measures].[%COUNT])+([actualVsRequestedDelivery].[H1].[status].&[OnTime],[Measures].[%COUNT]))/[Measures].[%COUNT]', FORMAT_STRING='#.0' SELECT {[Measures].[On time vs promised],[Measures].[On time vs requested]} ON 0, [supplier].[H1].[name].Members ON 1 FROM [SUPPLYSHIPMENTCUBE] %FILTER [status].[H1].[status].&[Delivered]"},
    {"name": "Decisions", "cube": "MBRiskCube", "title": "Sam's decisions: risks by type and status",
     "mdx": "SELECT NON EMPTY [status].[H1].[status].Members ON 0, NON EMPTY [riskType].[H1].[riskType].Members ON 1 FROM [MBRISKCUBE]"},
    {"name": "ZoneHumidity", "cube": "MBHumidityCube", "title": "Zone humidity, next 72 h (max per 6 h, % RH, alarm above 60)",
     "mdx": "SELECT NON EMPTY [zone].[H1].[zone].Members ON 0, NON EMPTY [block].[H1].[block].Members ON 1 FROM [MBHUMIDITYCUBE] WHERE ([window].[H1].[window].&[Next72h],[Measures].[maxHumidity])"}
  ],
  "widgets": [
    {"pivot": "Inventory", "subtype": "pieChart", "row": 0, "col": 0, "rows": 4, "cols": 4},
    {"pivot": "LateOrders", "subtype": "columnChart", "row": 0, "col": 4, "rows": 4, "cols": 4},
    {"pivot": "Revenue", "subtype": "barChart", "row": 0, "col": 8, "rows": 4, "cols": 4},
    {"pivot": "Suppliers", "subtype": "columnChart", "row": 4, "col": 0, "rows": 4, "cols": 4},
    {"pivot": "Decisions", "subtype": "pivot", "row": 4, "col": 4, "rows": 4, "cols": 4},
    {"pivot": "ZoneHumidity", "subtype": "lineChart", "row": 4, "col": 8, "rows": 4, "cols": 4,
     "chart": "{yAxisList:[{minValue:0,maxValue:100,_type:'axis'}],_type:'lineChart'}"}
  ]
}
}

/// Create (or replace) the pivots and the dashboard. Idempotent.
ClassMethod CreateAll() As %Status
{
	set sc = $$$OK
	try {
		set defs = ..Definitions()
		set iter = defs.pivots.%GetIterator()
		while iter.%GetNext(, .def) {
			set full = ..#FOLDER_"/"_def.name_".pivot"
			do:##class(%DeepSee.UserLibrary.Utils).%FolderItemExists(full) ##class(%DeepSee.UserLibrary.Utils).%DeleteFolderItem(full)
			set pivot = ##class(%DeepSee.Dashboard.Pivot).%New()
			set pivot.folderName = ..#FOLDER, pivot.name = def.name, pivot.title = def.title
			// The viewer copies cubeName, manualMode (as dataSource "manual") and userMDX into the pivot table, not mdx
			// (%DeepSee.Dashboard.Pivot.%CopyToComponent): without them the widgets stay empty (seen on 28/11).
			set pivot.cubeName = def.cube, pivot.manualMode = 1, pivot.userMDX = def.mdx, pivot.mdx = def.mdx
			set pivot.public = 1, pivot.shared = 1
			$$$ThrowOnError(pivot.%Save())
		}
		set full = ..#FOLDER_"/"_..#DASHBOARD_".dashboard"
		do:##class(%DeepSee.UserLibrary.Utils).%FolderItemExists(full) ##class(%DeepSee.UserLibrary.Utils).%DeleteFolderItem(full)
		set dash = ##class(%DeepSee.Dashboard.Definition).%New()
		set dash.folderName = ..#FOLDER, dash.name = ..#DASHBOARD, dash.title = "Monday Brief: the warehouse on Monday 14 Dec 2026, 07:30"
		set dash.gridRows = 8, dash.gridCols = 12, dash.snapTo = 1, dash.snapGrid = 1, dash.canResize = 1, dash.canModify = 1
		set dash.public = 1, dash.shared = 1, dash.showTitleBar = 1
		set iter = defs.widgets.%GetIterator(), n = 0
		while iter.%GetNext(, .def) {
			set w = ##class(%DeepSee.Dashboard.Widget).%New()
			set n = n + 1, w.name = "Widget"_n, w.key = "w"_n, w.type = "pivot", w.subtype = def.subtype
			// subtypeClass only overrides the chart class: left empty, unless the widget has chart settings, which the
			// pivot widget looks up under subtypeClass (%DeepSee.Component.Widget.pivot.%OnCreateWidget).
			if def.chart '= "" { set w.subtypeClass = def.subtype do w.overrides.SetAt(def.chart, def.subtype) }
			set w.dataSource = ..#FOLDER_"/"_def.pivot_".pivot", w.title = ..Pivot(def.pivot).title
			set w.homeRowL = def.row, w.homeColL = def.col, w.rowSpanL = def.rows, w.colSpanL = def.cols
			set w.showToolbar = 1
			do dash.widgets.Insert(w)
		}
		$$$ThrowOnError(dash.%Save())
		write "Dashboard ", full, ": ", n, " widgets", !
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// The definition of a pivot (name, title, mdx), for tests and for the Brief; "" if unknown.
ClassMethod Pivot(pName As %String) As %DynamicObject
{
	set iter = ..Definitions().pivots.%GetIterator()
	while iter.%GetNext(, .def) { quit:def.name=pName }
	quit $select($isobject($get(def)) && (def.name = pName):def, 1:"")
}

ClassMethod Definitions() As %DynamicObject [ Private ]
{
	quit ##class(%DynamicObject).%FromJSON(##class(%Dictionary.CompiledXData).%OpenId($classname()_"||Definitions").Data)
}

}
