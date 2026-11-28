/// Business clock. The CrunchCo data is a snapshot taken on Friday 11 Dec 2026, so every business calculation
/// uses this clock instead of the system date (SCO's built-in cubes use the system date).
/// Default: Monday 14 Dec 2026, 07:30, the "Monday morning" of the contest brief.
Class MondayBrief.Clock
{

Parameter DEFAULT = "2026-12-14 07:30:00";

/// Current business timestamp, ODBC format (YYYY-MM-DD HH:MM:SS).
ClassMethod Now() As %String
{
	quit $get(^MondayBrief.Config("asOf"), ..#DEFAULT)
}

/// Current business date in $horolog day format.
ClassMethod Today() As %Integer
{
	quit $zdateh($piece(..Now(), " ", 1), 3)
}

/// Set the business timestamp (ODBC format). Empty string restores the default.
ClassMethod Set(pTimestamp As %String = "") As %Status
{
	if pTimestamp = "" { kill ^MondayBrief.Config("asOf") quit $$$OK }
	set sc = $$$OK
	try {
		set ^MondayBrief.Config("asOf") = $zdatetime($zdatetimeh(pTimestamp, 3), 3)
	} catch {
		set sc = $$$ERROR($$$GeneralError, "Invalid timestamp (expected YYYY-MM-DD HH:MM:SS): "_pTimestamp)
	}
	quit sc
}

}
