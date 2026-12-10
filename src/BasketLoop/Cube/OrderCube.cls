/// Sales orders against the business clock: late, due today, upcoming or done, and how many days late.
/// SCO's SalesOrderCube compares dates with the system date, which on this dataset (frozen on 11 Dec 2026) is wrong.
Class BasketLoop.Cube.OrderCube Extends %DeepSee.CubeDefinition [ DependsOn = BasketLoop.Cube.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="BLOrderCube" displayName="BasketLoop sales orders" sourceClass="SC.Data.SalesOrder" countMeasureName="%COUNT" defaultListing="Orders">
  <dimension name="lateness" displayName="Against the business date" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="lateness" displayName="Lateness" sourceExpression="##class(BasketLoop.Cube.Util).OrderLateness(%source.orderStatus,%source.requestedShipDate,%source.uid)" />
    </hierarchy>
  </dimension>
  <dimension name="daysLate" displayName="Days late" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="bucket" displayName="Days late" sourceExpression="##class(BasketLoop.Cube.Util).LateBucket(%source.orderStatus,%source.requestedShipDate,%source.uid)" />
    </hierarchy>
  </dimension>
  <dimension name="orderStatus" displayName="Order status" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="orderStatus" sourceProperty="orderStatus" />
    </hierarchy>
  </dimension>
  <dimension name="customer" displayName="Customer" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="customer" sourceProperty="customerId" />
    </hierarchy>
  </dimension>
  <measure name="orderValue" displayName="Order value (USD)" sourceProperty="orderValue" aggregate="SUM" type="number" formatString="#,###.##" />
  <listing name="Orders" fieldList="uid,customerId,orderStatus,orderPlacedDate,requestedShipDate,orderValue" />
</cube>
}

}
