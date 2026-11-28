/// Read-only stand-in for a Scenario Analysis snapshot that queries the real tables. Lets the same allocation code
/// that runs inside Scenario Analysis compute a plan on the live data (for example when Sam's choice is applied).
/// Writes are refused: changes to the live data go through MondayBrief.Reservations.
Class MondayBrief.SAM.LiveTables Extends %RegisteredObject
{

Property uid As %String [ InitialExpression = "live" ];

Method Query(sql As %String, params As %DynamicArray) As %SQL.StatementResult
{
	if $zconvert($zstrip($extract(sql, 1, 10), "<W"), "U") '[ "SELECT" {
		$$$ThrowStatus($$$ERROR($$$GeneralError, "LiveTables is read-only: "_$extract(sql, 1, 60)))
	}
	set st = ##class(%SQL.Statement).%New()
	$$$ThrowOnError(st.%Prepare(sql))
	set n = params.%Size()
	for i=1:1:n { set args(i) = params.%Get(i-1) }
	set args = n
	quit st.%Execute(args...)
}

}
