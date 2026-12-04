/// Rules for the reproduction of: Scenario Analysis reports a transformation rule that returns an error status as
/// "completed successfully" and keeps going with the snapshot unchanged.
Class Repro.SamRules
{

/// Transformation that works: marks every product of the snapshot.
ClassMethod Works(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status
{
	set rs = snapshot.Query("UPDATE SC_Data.Product SET description = ?", [].%Push("changed by Works"))
	quit $select(rs.%SQLCODE < 0:$$$ERROR($$$SQLCode, rs.%SQLCODE, rs.%Message), 1:$$$OK)
}

/// Transformation that fails: changes nothing and returns an error status.
ClassMethod Fails(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status
{
	quit $$$ERROR($$$GeneralError, "Fails: this transformation could not be applied")
}

/// Validation: accepts every snapshot.
ClassMethod Accept(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Integer
{
	quit 1
}

/// Impact: how many products the transformation changed.
ClassMethod Changed(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %String
{
	set rs = snapshot.Query("SELECT COUNT(*) AS n FROM SC_Data.Product WHERE description = ?", [].%Push("changed by Works"))
	do rs.%Next()
	quit rs.n
}

}
