/// Gets hourly temperature, relative humidity and dew point for the warehouse from Open-Meteo (weather data by
/// Open-Meteo.com, CC BY 4.0), or from the recorded week in replay mode. Puts the hours on the business timeline.
Class MondayBrief.Weather.OpenMeteoOperation Extends Ens.BusinessOperation
{

Parameter INVOCATION = "Queue";

/// Recorded week for the replay mode.
Property ReplayFile As %String(MAXLEN = 500) [ InitialExpression = "/opt/irisbuild/data/weather/harrisburg-2026-11-20.json" ];

/// SSL/TLS configuration for https (created by the install in %SYS).
Property SSLConfig As %String [ InitialExpression = "MondayBrief.SSL" ];

/// Warehouse LOC-WARE-001, Harrisburg PA (locations.csv).
Property Latitude As %String [ InitialExpression = "40.26407" ];

Property Longitude As %String [ InitialExpression = "-76.79541" ];

Parameter SETTINGS = "ReplayFile:Basic,SSLConfig:Connection:sslConfigSelector,Latitude:Basic,Longitude:Basic";

Method GetWeather(pRequest As MondayBrief.Msg.WeatherRequest, Output pResponse As MondayBrief.Msg.WeatherResponse) As %Status
{
	set sc = $$$OK
	try {
		set today = $piece(##class(MondayBrief.Clock).Now(), " ", 1)
		if pRequest.mode = "replay" {
			$$$ThrowOnError(##class(MondayBrief.Humidity).ReadReplay(..ReplayFile, .hours, .source))
		} elseif pRequest.mode = "historical" {
			// The real hours of the business days: from the business date to three days later.
			set end = $zdate($zdateh(today, 3) + 3, 3)
			$$$ThrowOnError(..Fetch("historical-forecast-api.open-meteo.com", "start_date="_today_"&end_date="_end, .answer))
			set hours = ##class(MondayBrief.Humidity).FromOpenMeteo(answer, 0)
			if hours.%Size() < 72 { $$$ThrowStatus($$$ERROR($$$GeneralError, "Open-Meteo has "_hours.%Size()_" hours for "_today_" to "_end_": the business days are not in the past yet")) }
			set source = "Open-Meteo historical, Harrisburg PA, "_today_" to "_end
		} elseif pRequest.mode = "live" {
			// The forecast of now, moved so that the current hour at the warehouse is the business clock's hour.
			$$$ThrowOnError(..Fetch("api.open-meteo.com", "past_days=1&forecast_days=4", .answer))
			set local = $ztimestamp, local = ($piece(local, ",") * 86400) + ($piece(local, ",", 2) \ 1) + answer.%Get("utc_offset_seconds")
			set clock = ##class(MondayBrief.Inbound).Secs(##class(MondayBrief.Clock).Now())
			set shift = (clock - (clock # 3600)) - (local - (local # 3600))
			set hours = ##class(MondayBrief.Humidity).FromOpenMeteo(answer, shift)
			set source = "Open-Meteo forecast of "_$zdatetime((local \ 86400)_","_(local # 86400), 3)_" (warehouse time), moved to the business clock"
		} else {
			$$$ThrowStatus($$$ERROR($$$GeneralError, "Unknown weather mode "_pRequest.mode))
		}
		set pResponse = ##class(MondayBrief.Msg.WeatherResponse).%New()
		set pResponse.mode = pRequest.mode, pResponse.source = source, pResponse.hourCount = hours.%Size()
		do pResponse.hours.Write(hours.%ToJSON())
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// GET https://<server>/v1/forecast with the warehouse coordinates, hourly temperature, RH and dew point.
Method Fetch(pServer As %String, pQuery As %String, Output pAnswer As %DynamicObject) As %Status
{
	set http = ##class(%Net.HttpRequest).%New()
	set http.Server = pServer, http.Https = 1, http.SSLConfiguration = ..SSLConfig, http.Timeout = 20
	set path = "/v1/forecast?latitude="_..Latitude_"&longitude="_..Longitude_"&hourly=temperature_2m,relative_humidity_2m,dew_point_2m&timezone=America%2FNew_York&"_pQuery
	set sc = http.Get(path)
	quit:'sc sc
	if http.HttpResponse.StatusCode '= 200 {
		// Open-Meteo explains a refusal in the body: {"error": true, "reason": "..."}.
		set reason = "", body = $select($isobject(http.HttpResponse.Data):http.HttpResponse.Data.Read(2000), 1:http.HttpResponse.Data)
		try { set reason = ##class(%DynamicObject).%FromJSON(body).reason } catch { set reason = $extract(body, 1, 200) }
		quit $$$ERROR($$$GeneralError, "Open-Meteo answered HTTP "_http.HttpResponse.StatusCode_" for "_pServer_": "_reason)
	}
	set pAnswer = ##class(%DynamicObject).%FromJSON(http.HttpResponse.Data)
	quit $$$OK
}

XData MessageMap
{
<MapItems>
<MapItem MessageType="MondayBrief.Msg.WeatherRequest">
<Method>GetWeather</Method>
</MapItem>
</MapItems>
}

}
