/// Business KPI definitions created through SCO's KPI API implementation (SC.Core.API.KPI.KpiApiImpl),
/// so they are ordinary SCO KPIs: visible in /api/SC/scbi/v1/kpi/... and in SCO Workbench.
Class MondayBrief.Setup.Kpis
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
    "issueKpi": true,
    "defaultIssueSeverity": 2,
    "analysisService": "MondayBrief Inbound Delay Analysis",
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
