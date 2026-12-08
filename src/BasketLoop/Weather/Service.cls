/// Production service that brings the weather in (task 3, data integration): every CallInterval it asks the Open-Meteo
/// operation for the hours of the business days, saves the outdoor and zone readings (BasketLoop.Humidity) and
/// refreshes the risks, so a humid zone becomes a KPI issue. Mode: replay (default, deterministic), historical, live.
/// If historical or live fails (no network, business days not in the past yet) it falls back to replay and logs why.
Class BasketLoop.Weather.Service Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

Property Mode As %String(VALUELIST = ",replay,historical,live") [ InitialExpression = "replay" ];

Parameter SETTINGS = "Mode:Basic";

/// Production host of the operation.
Parameter OPERATION = "BasketLoop Open-Meteo";

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
	// Idle during the Docker build (see BasketLoop.Risk.Service).
	quit:##class(%File).Exists(##class(BasketLoop.Risk.Service).#BUILDMARKER) $$$OK
	// Idle while the unit tests run (see BasketLoop.Risk.Engine.TestsRunning); the readings of the install stay.
	quit:##class(BasketLoop.Risk.Engine).TestsRunning() $$$OK
	set request = ##class(BasketLoop.Msg.WeatherRequest).%New()
	set request.mode = ..Mode
	set sc = ..SendRequestSync(..#OPERATION, request, .response), why = ""
	if 'sc && (..Mode '= "replay") {
		set why = $system.Status.GetOneErrorText(sc)
		$$$LOGWARNING("Weather mode "_..Mode_" failed, using replay: "_$system.Status.GetErrorText(sc))
		set request = ##class(BasketLoop.Msg.WeatherRequest).%New()
		set request.mode = "replay"
		set sc = ..SendRequestSync(..#OPERATION, request, .response)
	}
	if 'sc { $$$LOGERROR("Weather: "_$system.Status.GetErrorText(sc)) quit $$$OK }
	set hours = ##class(%DynamicArray).%FromJSON(response.hours)
	set sc = ##class(BasketLoop.Humidity).Import(hours, response.source, .count)
	$$$LOGINFO("Weather "_response.mode_": "_count_" hours from "_response.source_" "_$system.Status.GetErrorText(sc))
	set sc = ##class(BasketLoop.Risk.Engine).Refresh(1)
	if 'sc { $$$LOGERROR("Refresh after weather: "_$system.Status.GetErrorText(sc)) }
	// Noted last: when the Brief sees this import, the risks, cubes and issues already follow the new weather.
	do ##class(BasketLoop.Humidity).NoteImport(..Mode, response.mode, response.source, count, why)
	quit $$$OK
}

}
