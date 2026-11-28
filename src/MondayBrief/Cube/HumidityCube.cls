/// Humidity readings (custom SCO object HumidityReading, created through the scmodel API): outdoor weather and the
/// storage zones (MondayBrief.Humidity), by GCCA level (watching above 50%, warning above 60%), by zone and by time
/// window relative to the business clock.
Class MondayBrief.Cube.HumidityCube Extends %DeepSee.CubeDefinition [ DependsOn = MondayBrief.Cube.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="MBHumidityCube" displayName="Monday Brief humidity" sourceClass="SC.Data.HumidityReading" countMeasureName="%COUNT" defaultListing="Readings">
  <dimension name="humidityLevel" displayName="Humidity level" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="level" displayName="Level" sourceProperty="relativeHumidity" rangeExpression="(,50]:Normal;(50,60]:Watching;(60,):Warning;" />
    </hierarchy>
  </dimension>
  <dimension name="window" displayName="Window" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="window" displayName="Window" sourceExpression="##class(MondayBrief.Cube.Util).HumidityWindow(%source.readingTime)" />
    </hierarchy>
  </dimension>
  <dimension name="zone" displayName="Zone" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="zone" displayName="Zone" sourceProperty="zoneId" />
    </hierarchy>
  </dimension>
  <dimension name="zoneKind" displayName="Indoor or outdoor" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="zoneKind" displayName="Kind" sourceExpression="$select(%source.zoneId=&quot;OUTDOOR&quot;:&quot;Outdoor&quot;, 1:&quot;Indoor&quot;)" />
    </hierarchy>
  </dimension>
  <dimension name="hour" displayName="Hour" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="hour" displayName="Hour (MM-DD HH:MM)" sourceExpression="$extract(%source.readingTime,6,16)" />
    </hierarchy>
  </dimension>
  <dimension name="block" displayName="Six hours" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="block" displayName="Six hours (MM-DD HH:MM)" sourceExpression="##class(MondayBrief.Cube.Util).Block6h(%source.readingTime)" />
    </hierarchy>
  </dimension>
  <dimension name="site" displayName="Site" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="site" sourceProperty="siteLocationId" />
    </hierarchy>
  </dimension>
  <measure name="maxHumidity" displayName="Max humidity" sourceProperty="relativeHumidity" aggregate="MAX" type="number" />
  <measure name="avgHumidity" displayName="Average humidity" sourceProperty="relativeHumidity" aggregate="AVG" type="number" />
  <listing name="Readings" fieldList="uid,siteLocationId,zoneId,readingTime,relativeHumidity,temperature,dewPoint,isForecast,source" />
</cube>
}

}
