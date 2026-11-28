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
      {"name": "isForecast", "dataType": "Boolean", "required": 0, "description": "1 when the value is a forecast"}
    ]
  }
]
}

/// Create every object that does not exist yet. Idempotent.
ClassMethod CreateAll() As %Status
{
	set sc = $$$OK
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
	quit sc
}

}
