/// SCO custom objects used by Monday Brief, created through the implementation of the scmodel API
/// (the same code that answers POST /api/SC/scmodel/v1/objects). SCO generates the class SC.Data.<objectName>
/// and its data API (/api/SC/scdata/v1/<objectname>s). Run before compiling the classes that use them (cubes).
Class MondayBrief.Setup.Objects
{

/// One JSON object per custom object, in the shape of POST /api/SC/scmodel/v1/objects.
/// Every attribute needs "required" (the API rejects the definition otherwise, although the spec marks it optional).
XData Definitions [ MimeType = application/json ]
{
[
  {
    "objectName": "HumidityReading",
    "description": "Hourly relative humidity for a site location, from a weather source or a sensor",
    "attributes": [
      {"name": "siteLocationId", "dataType": "String", "required": 1, "description": "Foreign key to Location"},
      {"name": "readingTime", "dataType": "DateTime", "required": 1, "description": "Time of the reading"},
      {"name": "relativeHumidity", "dataType": "Numeric", "required": 1, "description": "Relative humidity in percent"},
      {"name": "temperature", "dataType": "Numeric", "required": 0, "description": "Air temperature in Celsius"},
      {"name": "dewPoint", "dataType": "Numeric", "required": 0, "description": "Dew point in Celsius"},
      {"name": "source", "dataType": "String", "required": 0, "description": "Where the reading comes from"},
      {"name": "isForecast", "dataType": "Boolean", "required": 0, "description": "1 when the value is a forecast"},
      {"name": "zoneId", "dataType": "String", "required": 0, "description": "Storage zone, or OUTDOOR for the weather source"}
    ]
  },
  {
    "objectName": "Reservation",
    "description": "Units of an inventory lot set aside for a sales order line by one of Sam's decisions",
    "attributes": [
      {"name": "salesOrderLineId", "dataType": "String", "required": 1, "description": "Foreign key to SalesOrderLine"},
      {"name": "salesOrderId", "dataType": "String", "required": 0, "description": "Foreign key to SalesOrder"},
      {"name": "basketId", "dataType": "String", "required": 0, "description": "Product of the order line (the basket)"},
      {"name": "componentId", "dataType": "String", "required": 1, "description": "Component (BOM item) reserved"},
      {"name": "lotId", "dataType": "String", "required": 1, "description": "Foreign key to ProductInventory (the lot)"},
      {"name": "quantity", "dataType": "Numeric", "required": 1, "description": "Units reserved"},
      {"name": "decisionType", "dataType": "String", "required": 0, "description": "LotAtRisk, Allocation"},
      {"name": "decisionId", "dataType": "String", "required": 0, "description": "Issue or scenario analysis behind the reservation"},
      {"name": "status", "dataType": "String", "required": 1, "description": "Reserved, Picked or Released"},
      {"name": "pickBy", "dataType": "DateTime", "required": 0, "description": "Latest pick time (business clock) for the lot to stay shippable"},
      {"name": "reservedAt", "dataType": "DateTime", "required": 0, "description": "Business time of the reservation"}
    ]
  },
  {
    "objectName": "RiskItem",
    "description": "A risk the Monday Brief engine found in the data; open risks become SCO issues through KPIs",
    "attributes": [
      {"name": "riskType", "dataType": "String", "required": 1, "description": "LotAtRisk, ComponentShortage, DockCheckIn or HumidityRisk"},
      {"name": "subjectId", "dataType": "String", "required": 1, "description": "Object at risk (lot uid, component id, shipment uid or zone id)"},
      {"name": "productId", "dataType": "String", "required": 0, "description": "Component concerned"},
      {"name": "siteLocationId", "dataType": "String", "required": 0, "description": "Warehouse"},
      {"name": "deadline", "dataType": "DateTime", "required": 0, "description": "When the risk turns into a loss (business clock)"},
      {"name": "quantity", "dataType": "Numeric", "required": 0, "description": "Units at risk"},
      {"name": "riskValue", "dataType": "Numeric", "required": 0, "description": "Purchase value at risk (USD)"},
      {"name": "status", "dataType": "String", "required": 1, "description": "Open (a decision is needed), AwaitingSupply, Reminded, Accepted or Resolved"},
      {"name": "computedAt", "dataType": "DateTime", "required": 0, "description": "Business time of the last computation"},
      {"name": "remindedAt", "dataType": "DateTime", "required": 0, "description": "Business time of the last reminder sent to the supplier"}
    ]
  },
  {
    "objectName": "StorageZone",
    "description": "A storage zone of the warehouse and how much outdoor air reaches it (Monday Brief dataset, declared)",
    "attributes": [
      {"name": "name", "dataType": "String", "required": 1, "description": "Zone name"},
      {"name": "siteLocationId", "dataType": "String", "required": 1, "description": "Warehouse"},
      {"name": "outdoorAirShare", "dataType": "Numeric", "required": 1, "description": "Share of outdoor air in the zone air, 0 to 1"}
    ]
  }
]
}

/// Create every object that does not exist yet. Idempotent.
/// Preserves the caller's $tlevel (IPM wraps Compile/Activate in a transaction, while SCO's scmodel can close it).
ClassMethod CreateAll() As %Status
{
	set sc = $$$OK, tl = $tlevel
	try {
		set xdata = ##class(%Dictionary.CompiledXData).%OpenId($classname()_"||Definitions", , .sc)
		$$$ThrowOnError(sc)
		set defs = ##class(%DynamicAbstractObject).%FromJSON(xdata.Data)
		// scmodelAPI.impl is a %REST.Impl: outside a REST request it needs a %response object to write its status to.
		new %response
		set %response = ##class(%CSP.Response).%New()
		set iter = defs.%GetIterator()
		while iter.%GetNext(, .def) {
			set class = "SC.Data."_def.objectName
			if ##class(%Dictionary.CompiledClass).%ExistsId(class) { write "Object ", def.objectName, ": exists", ! continue }
			set result = ##class(scmodelAPI.impl).CreateCustomObject(def)
			set json = $select($isobject(result):result.%ToJSON(), 1:$get(result))
			write "Object ", def.objectName, ": ", $extract(json, 1, 300), !
			if '##class(%Dictionary.CompiledClass).%ExistsId(class) {
				$$$ThrowStatus($$$ERROR($$$GeneralError, "Custom object "_def.objectName_" not created: "_json))
			}
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	if sc { while $tlevel < tl { tstart } }
	quit sc
}

}
