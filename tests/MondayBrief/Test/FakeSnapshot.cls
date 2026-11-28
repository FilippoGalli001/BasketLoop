/// Test double for a Scenario Analysis snapshot: SELECTs run on the real tables, UPDATEs are recorded and never
/// executed. Lets the allocation rules run in a unit test without the Scenario Analysis Module.
Class MondayBrief.Test.FakeSnapshot Extends %RegisteredObject
{

Property uid As %String [ InitialExpression = "test" ];

/// Line uids the rules marked as served.
Property Marked As array Of %String;

Method Query(sql As %String, params As %DynamicArray) As %SQL.StatementResult
{
	if $zconvert($extract(sql, 1, 6), "U") = "UPDATE" {
		do ..Marked.SetAt(1, params.%Get(1))
		set sql = "SELECT 1 AS x FROM SC_Data.Product WHERE 1 = 0", params = []
	} elseif sql [ "WHERE status = ?" {
		// The marks live in this object, not in the table: answer the impact query from them.
		quit ..MarkedLines()
	}
	set st = ##class(%SQL.Statement).%New()
	$$$ThrowOnError(st.%Prepare(sql))
	set n = params.%Size()
	for i=1:1:n { set args(i) = params.%Get(i-1) }
	set args = n
	quit st.%Execute(args...)
}

Method MarkedLines() As %SQL.StatementResult [ Private ]
{
	set list = "", key = ""
	for { set key = ..Marked.Next(key) quit:key=""  set list = list_$select(list="":"", 1:",")_"'"_key_"'" }
	set:list="" list = "''"
	quit ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.SalesOrderLine WHERE uid IN ("_list_")")
}

}
