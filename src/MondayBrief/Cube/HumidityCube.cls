/// Humidity readings (custom SCO object HumidityReading, created through the scmodel API) bucketed by level and by
/// time window relative to the business clock.
Class MondayBrief.Cube.HumidityCube Extends %DeepSee.CubeDefinition [ DependsOn = MondayBrief.Cube.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="MBHumidityCube" displayName="Monday Brief humidity" sourceClass="SC.Data.HumidityReading" countMeasureName="%COUNT" defaultListing="Readings">
  <dimension name="humidityLevel" displayName="Humidity level" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="level" displayName="Level" sourceProperty="relativeHumidity" rangeExpression="(,70):Normal;[70,85):High;[85,):Severe;" />
    </hierarchy>
  </dimension>
  <dimension name="window" displayName="Window" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="window" displayName="Window" sourceExpression="##class(MondayBrief.Cube.Util).HumidityWindow(%source.readingTime)" />
    </hierarchy>
  </dimension>
  <dimension name="site" displayName="Site" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="site" sourceProperty="siteLocationId" />
    </hierarchy>
  </dimension>
  <measure name="maxHumidity" displayName="Max humidity" sourceProperty="relativeHumidity" aggregate="MAX" type="number" />
  <measure name="avgHumidity" displayName="Average humidity" sourceProperty="relativeHumidity" aggregate="AVG" type="number" />
  <listing name="Readings" fieldList="uid,siteLocationId,readingTime,relativeHumidity,temperature,dewPoint,isForecast,source" />
</cube>
}

}
