/// Inventory lots with shelf status computed on the business clock and the contest's 21-day rule.
/// SCO's built-in ProductInventoryCube uses the system date and a 7-day "Expiring" bucket.
Class MondayBrief.Cube.InventoryCube Extends %DeepSee.CubeDefinition [ DependsOn = MondayBrief.Cube.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="MBInventoryCube" displayName="Monday Brief inventory" sourceClass="SC.Data.ProductInventory" countMeasureName="%COUNT" defaultListing="Lots">
  <dimension name="shelfStatus" displayName="Shelf status" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="status" displayName="Shelf status" sourceExpression="##class(MondayBrief.Cube.Util).ShelfStatus(%source.expirationDate,%source.quantity)" />
    </hierarchy>
  </dimension>
  <dimension name="product" displayName="Product" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="category" displayName="Category" sourceExpression="##class(MondayBrief.Cube.Util).ProductCategory(%source.productId)" />
      <level name="name" displayName="Product" sourceExpression="##class(MondayBrief.Cube.Util).ProductName(%source.productId)" />
    </hierarchy>
  </dimension>
  <dimension name="site" displayName="Site" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="site" sourceProperty="siteLocationId" />
    </hierarchy>
  </dimension>
  <measure name="quantity" displayName="Quantity" sourceProperty="quantity" aggregate="SUM" type="number" />
  <measure name="stockValue" displayName="Stock value (USD)" sourceExpression="##class(MondayBrief.Cube.Util).StockValue(%source.productId,%source.quantity)" aggregate="SUM" type="number" formatString="#,###.##" />
  <listing name="Lots" fieldList="uid,productId,quantity,expirationDate,siteLocationId" />
</cube>
}

}
