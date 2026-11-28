/// Request for the hourly weather of the business days at the warehouse, in one of three modes:
/// replay (the recorded week, from the business date), historical (the real hours of the business days), live (the
/// forecast of now, moved so that now is the business clock).
Class MondayBrief.Msg.WeatherRequest Extends Ens.Request
{

Property mode As %String(VALUELIST = ",replay,historical,live") [ InitialExpression = "replay" ];

}
