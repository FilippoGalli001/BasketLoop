/// Business KPI definitions created through SCO's KPI API implementation (SC.Core.API.KPI.KpiApiImpl),
/// so they are ordinary SCO KPIs: visible in /api/SC/scbi/v1/kpi/... and in SCO Workbench.
Class BasketLoop.Setup.Kpis
{

/// One JSON object per KPI, in the shape of POST /api/SC/scbi/v1/kpi/definitions.
XData Definitions [ MimeType = application/json ]
{
[
  {
    "name": "SupplierLateVsCommitted",
    "label": "Supplier late deliveries vs promised date",
    "description": "Share of delivered supply shipments that arrived after the date the supplier committed to",
    "type": "DeepSee",
    "baseObject": "SupplyShipment",
    "status": "Active",
    "watchingThreshold": 20,
    "warningThreshold": 35,
    "issueKpi": false,
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "SupplyShipmentCube",
      "kpiMeasure": "%COUNT",
      "valueType": "percentage",
      "kpiConditions": ["[actualVsCommittedDelivery].[H1].[status].&[Late]"],
      "baseConditions": ["[status].[H1].[status].&[Delivered]"],
      "kpiDimensions": [{"name": "supplier", "label": "Supplier", "cubeDimension": "[supplier].[H1].[name]"}]
    }
  },
  {
    "name": "SupplierLateVsRequested",
    "label": "Supplier late deliveries vs requested date",
    "description": "Share of delivered supply shipments that arrived after the date CrunchCo requested",
    "type": "DeepSee",
    "baseObject": "SupplyShipment",
    "status": "Active",
    "watchingThreshold": 10,
    "warningThreshold": 25,
    "issueKpi": false,
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "SupplyShipmentCube",
      "kpiMeasure": "%COUNT",
      "valueType": "percentage",
      "kpiConditions": ["[actualVsRequestedDelivery].[H1].[status].&[Late]"],
      "baseConditions": ["[status].[H1].[status].&[Delivered]"],
      "kpiDimensions": [{"name": "supplier", "label": "Supplier", "cubeDimension": "[supplier].[H1].[name]"}]
    }
  },
  {
    "name": "InboundNotArrivedLateVsRequested",
    "label": "Inbound shipments expected late",
    "description": "Supply shipments not yet arrived whose estimated arrival is later than requested",
    "type": "DeepSee",
    "baseObject": "SupplyShipment",
    "status": "Active",
    "watchingThreshold": 5,
    "warningThreshold": 10,
    "issueKpi": false,
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "SupplyShipmentCube",
      "kpiMeasure": "%COUNT",
      "valueType": "raw",
      "kpiConditions": [
        "[actualTimeOfArrival].[H1].[value].&[<null>]",
        "[estimatedVsRequestedDelivery].[H1].[status].&[Late]"
      ],
      "kpiDimensions": [{"name": "supplier", "label": "Supplier", "cubeDimension": "[supplier].[H1].[name]"}]
    }
  },
  {
    "name": "ExpiringInventoryShare",
    "label": "% expiring inventory",
    "description": "Share of inventory value with 21 days of shelf life or less, not yet expired (business clock)",
    "type": "DeepSee",
    "baseObject": "ProductInventory",
    "status": "Active",
    "watchingThreshold": 20,
    "warningThreshold": 40,
    "issueKpi": false,
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "BLInventoryCube",
      "kpiMeasure": "stockValue",
      "valueType": "percentage",
      "kpiConditions": ["[shelfStatus].[H1].[status].&[Under21Days]"],
      "kpiDimensions": [{"name": "category", "label": "Category", "cubeDimension": "[product].[H1].[category]"}]
    }
  },
  {
    "name": "LateSalesOrders",
    "label": "Late sales orders",
    "description": "Open or partly shipped store orders with units still to ship and a requested ship date before the business date",
    "type": "DeepSee",
    "baseObject": "SalesOrder",
    "status": "Active",
    "watchingThreshold": 25,
    "warningThreshold": 100,
    "issueKpi": false,
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "BLOrderCube",
      "kpiMeasure": "%COUNT",
      "valueType": "raw",
      "kpiConditions": ["[lateness].[H1].[lateness].&[Late]"],
      "kpiDimensions": [{"name": "daysLate", "label": "Days late", "cubeDimension": "[daysLate].[H1].[bucket]"}]
    }
  },
  {
    "name": "ShippedRevenue",
    "label": "Shipped revenue by basket",
    "description": "Revenue of the baskets shipped to stores: quantity shipped x unit price of the order line (USD)",
    "type": "DeepSee",
    "baseObject": "SalesShipmentLine",
    "status": "Active",
    "issueKpi": false,
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "BLRevenueCube",
      "kpiMeasure": "revenue",
      "valueType": "raw",
      "kpiDimensions": [{"name": "basket", "label": "Basket", "cubeDimension": "[product].[H1].[product]"}]
    }
  },
  {
    "name": "LotsAtRiskToday",
    "label": "Lots leaving the 21-day window before the next pick",
    "description": "Shippable lots with free units that drop below 21 days of shelf life before tomorrow's pick (business clock)",
    "type": "DeepSee",
    "baseObject": "RiskItem",
    "status": "Active",
    "watchingThreshold": 0,
    "warningThreshold": 1,
    "issueKpi": true,
    "defaultIssueSeverity": 1,
    "analysisService": "BasketLoop Lot At Risk Analysis",
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "BLRiskCube",
      "kpiMeasure": "%COUNT",
      "valueType": "raw",
      "kpiConditions": ["[riskType].[H1].[riskType].&[LotAtRisk]", "[status].[H1].[status].&[Open]"],
      "kpiDimensions": [{"name": "product", "label": "Component", "cubeDimension": "[product].[H1].[product]"}]
    }
  },
  {
    "name": "ShortageToday",
    "label": "Components short for the orders due today",
    "description": "Components short for the store orders due today, with a split of the free stock still to decide (business clock)",
    "type": "DeepSee",
    "baseObject": "RiskItem",
    "status": "Active",
    "watchingThreshold": 0,
    "warningThreshold": 1,
    "issueKpi": true,
    "defaultIssueSeverity": 1,
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "BLRiskCube",
      "kpiMeasure": "%COUNT",
      "valueType": "raw",
      "kpiConditions": ["[riskType].[H1].[riskType].&[ComponentShortage]", "[status].[H1].[status].&[Open]"],
      "kpiDimensions": [{"name": "product", "label": "Component", "cubeDimension": "[product].[H1].[product]"}]
    }
  },
  {
    "name": "DockCheckInToday",
    "label": "Overdue trucks to check at the dock",
    "description": "Components short today with trucks past their ETA, to confirm at the dock or to remind (business clock)",
    "type": "DeepSee",
    "baseObject": "RiskItem",
    "status": "Active",
    "watchingThreshold": 0,
    "warningThreshold": 1,
    "issueKpi": true,
    "defaultIssueSeverity": 1,
    "analysisService": "BasketLoop Dock Check-in Analysis",
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "BLRiskCube",
      "kpiMeasure": "%COUNT",
      "valueType": "raw",
      "kpiConditions": ["[riskType].[H1].[riskType].&[DockCheckIn]", "[status].[H1].[status].&[Open]"],
      "kpiDimensions": [{"name": "product", "label": "Component", "cubeDimension": "[product].[H1].[product]"}]
    }
  },
  {
    "name": "ZoneHumidityNext72h",
    "label": "Highest storage zone humidity in the next 72 hours",
    "description": "Highest relative humidity of each storage zone in the next 72 hours (GCCA candy guidance: watch above 50%, alarm above 60%)",
    "type": "DeepSee",
    "baseObject": "HumidityReading",
    "status": "Active",
    "watchingThreshold": 50,
    "warningThreshold": 60,
    "issueKpi": false,
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "BLHumidityCube",
      "kpiMeasure": "maxHumidity",
      "valueType": "raw",
      "kpiConditions": ["[window].[H1].[window].&[Next72h]", "[zoneKind].[H1].[zoneKind].&[Indoor]"],
      "kpiDimensions": [{"name": "zone", "label": "Zone", "cubeDimension": "[zone].[H1].[zone]"}]
    }
  },
  {
    "name": "HumidityRiskNext72h",
    "label": "Humid zones with sensitive stock in the next 72 hours",
    "description": "Storage zones above 60% RH in the next 72 hours that hold sensitive shippable stock (business clock)",
    "type": "DeepSee",
    "baseObject": "RiskItem",
    "status": "Active",
    "watchingThreshold": 0,
    "warningThreshold": 1,
    "issueKpi": true,
    "defaultIssueSeverity": 1,
    "analysisService": "BasketLoop Humidity Analysis",
    "deepseeKpiSpec": {
      "namespace": "SC",
      "cube": "BLRiskCube",
      "kpiMeasure": "%COUNT",
      "valueType": "raw",
      "kpiConditions": ["[riskType].[H1].[riskType].&[HumidityRisk]", "[status].[H1].[status].&[Open]"],
      "kpiDimensions": [{"name": "product", "label": "Component", "cubeDimension": "[product].[H1].[product]"}]
    }
  }
]
}

/// Create or update every KPI in the Definitions block. Idempotent.
ClassMethod CreateAll() As %Status
{
	set sc = $$$OK
	try {
		set xdata = ##class(%Dictionary.CompiledXData).%OpenId($classname()_"||Definitions", , .sc)
		$$$ThrowOnError(sc)
		set defs = ##class(%DynamicAbstractObject).%FromJSON(xdata.Data)
		// KpiApiImpl is a %REST.Impl: outside a REST request it needs a %response object to write its status to.
		new %response
		set %response = ##class(%CSP.Response).%New()
		set iter = defs.%GetIterator()
		while iter.%GetNext(, .def) {
			set name = def.name
			// SCO copies the KPI description into each issue (SC.Data.Issue.description, MAXLEN 128); a longer one makes
			// every issue save fail silently: kpiissues answers newIssue 0 and no error (DEVLOG §6, 28/11).
			if $length(def.description) > 128 { $$$ThrowStatus($$$ERROR($$$GeneralError, "KPI "_name_": description longer than 128 characters")) }
			if $isobject(##class(SC.Core.API.KPI.KpiApiImpl).GetKpiDefinitionByName(name)) {
				set result = ##class(SC.Core.API.KPI.KpiApiImpl).UpdateKpiDefinition(name, def)
			} else {
				set result = ##class(SC.Core.API.KPI.KpiApiImpl).CreateKpiDefinition(def)
			}
			set json = $select($isobject(result):result.%ToJSON(), 1:"")
			write "KPI ", name, ": ", json, !
			if json [ """Error""" || (json [ """error""") {
				$$$ThrowStatus($$$ERROR($$$GeneralError, "KPI "_name_" not saved: "_json))
			}
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

}
