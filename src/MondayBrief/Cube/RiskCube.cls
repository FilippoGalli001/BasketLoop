/// Risks found by the Monday Brief engine (custom SCO object RiskItem). The KPIs with issues on this cube turn open
/// risks into SCO issues.
Class MondayBrief.Cube.RiskCube Extends %DeepSee.CubeDefinition
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="MBRiskCube" displayName="Monday Brief risks" sourceClass="SC.Data.RiskItem" countMeasureName="%COUNT" defaultListing="Risks">
  <dimension name="riskType" displayName="Risk type" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="riskType" sourceProperty="riskType" />
    </hierarchy>
  </dimension>
  <dimension name="status" displayName="Status" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="status" sourceProperty="status" />
    </hierarchy>
  </dimension>
  <dimension name="product" displayName="Component" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="product" sourceProperty="productId" />
    </hierarchy>
  </dimension>
  <measure name="quantity" displayName="Units at risk" sourceProperty="quantity" aggregate="SUM" type="number" />
  <measure name="riskValue" displayName="Value at risk" sourceProperty="riskValue" aggregate="SUM" type="number" />
  <listing name="Risks" fieldList="uid,riskType,subjectId,productId,deadline,quantity,riskValue,status" />
</cube>
}

}
