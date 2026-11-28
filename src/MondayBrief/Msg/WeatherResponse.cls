/// Hourly weather on the business timeline: hours = JSON array of {time, temperature, humidity, dewPoint}.
Class MondayBrief.Msg.WeatherResponse Extends Ens.Response
{

Property mode As %String;

Property source As %String(MAXLEN = 250);

Property hourCount As %Integer;

Property hours As %Stream.GlobalCharacter;

}
