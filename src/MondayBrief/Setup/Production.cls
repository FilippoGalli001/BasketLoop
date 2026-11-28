/// Adds Monday Brief hosts to the SCO default production.
/// SCO runs issue analysis only for business processes that live in the running SC production,
/// so our hosts are added to SC.Core.BP.SCDefaultProduction (the same thing SCO Workbench does).
Class MondayBrief.Setup.Production
{

Parameter PRODUCTION = "SC.Core.BP.SCDefaultProduction";

/// Add (or update) one host. Idempotent: an existing item with the same name is updated, not duplicated.
ClassMethod AddItem(pName As %String, pClassName As %String, pEnabled As %Boolean = 1, pPoolSize As %Integer = 1, ByRef pSettings) As %Status
{
	set sc = $$$OK
	try {
		set prod = ##class(Ens.Config.Production).%OpenId(..#PRODUCTION, , .sc)
		$$$ThrowOnError(sc)
		set item = ""
		for i=1:1:prod.Items.Count() {
			if prod.Items.GetAt(i).Name = pName { set item = prod.Items.GetAt(i) quit }
		}
		if item = "" {
			set item = ##class(Ens.Config.Item).%New()
			set item.Name = pName
			do prod.Items.Insert(item)
		}
		set item.ClassName = pClassName
		set item.Enabled = pEnabled
		set item.PoolSize = pPoolSize
		set key = ""
		for {
			set key = $order(pSettings(key)) quit:key=""
			set target = $piece(key, ":", 1), name = $piece(key, ":", 2)
			do item.UpdateSetting(name, pSettings(key), target)
		}
		$$$ThrowOnError(prod.%Save())
		$$$ThrowOnError(prod.SaveToClass())
		if ##class(Ens.Director).IsProductionRunning() {
			$$$ThrowOnError(##class(Ens.Director).UpdateProduction())
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

}
