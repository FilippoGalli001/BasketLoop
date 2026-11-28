/// Shipped revenue: every sales shipment line, valued at the unit price of its order line (line value / quantity).
Class MondayBrief.Cube.RevenueCube Extends %DeepSee.CubeDefinition [ DependsOn = MondayBrief.Cube.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="MBRevenueCube" displayName="Monday Brief shipped revenue" sourceClass="SC.Data.SalesShipmentLine" countMeasureName="%COUNT" defaultListing="Lines">
  <dimension name="product" displayName="Basket" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="product" displayName="Basket" sourceExpression="##class(MondayBrief.Cube.Util).ProductName(%source.productId)" />
    </hierarchy>
  </dimension>
  <measure name="revenue" displayName="Revenue (USD)" sourceExpression="##class(MondayBrief.Cube.Util).Revenue(%source.salesOrderLineId,%source.quantityShipped)" aggregate="SUM" type="number" formatString="#,###.##" />
  <measure name="quantity" displayName="Baskets shipped" sourceProperty="quantityShipped" aggregate="SUM" type="number" />
  <listing name="Lines" fieldList="uid,salesShipmentId,salesOrderLineId,productId,quantityShipped" />
</cube>
}

}
