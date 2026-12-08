/// Base of the BasketLoop test classes. The tests run on the live data of the instance, each in a transaction that is
/// rolled back, while the Production runs, and SQL reads of other processes see uncommitted rows. Seen on 6/12: the
/// risk service refreshed during a test and turned the test's closed issue into a real new episode, so SCO closed the
/// real shortage issue. While a test class runs it holds ^BasketLoop.Testing (shared) and the services skip their run
/// (BasketLoop.Risk.Engine.TestsRunning); a refresh already running is waited for.
Class BasketLoop.Test.Case Extends %UnitTest.TestCase [ Abstract ]
{

Method OnBeforeAllTests() As %Status
{
	lock +^BasketLoop.Testing#"S":30
	quit:'$test $$$ERROR($$$GeneralError, "Lock ^BasketLoop.Testing not granted in 30 s")
	lock +^BasketLoop.RiskRefresh:60
	quit:'$test $$$ERROR($$$GeneralError, "A risk refresh still running after 60 s")
	lock -^BasketLoop.RiskRefresh
	quit $$$OK
}

Method OnAfterAllTests() As %Status
{
	lock -^BasketLoop.Testing#"S"
	quit $$$OK
}

}
