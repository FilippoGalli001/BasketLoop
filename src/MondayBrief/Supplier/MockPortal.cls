/// Mock supplier portal (declared as a mock: no real supplier is contacted). A Production service with an HTTP
/// listener on localhost that accepts POST /reminders with a JSON reminder, logs it and answers with a ticket.
/// Reminders received: ^MondayBrief.MockPortal(n) = JSON.
Class MondayBrief.Supplier.MockPortal Extends Ens.BusinessService
{

Parameter ADAPTER = "EnsLib.HTTP.InboundAdapter";

Method OnProcessInput(pInput As %Stream.Object, Output pOutput As %Stream.Object) As %Status
{
	set sc = $$$OK
	try {
		set json = pInput.Read($$$MaxLocalLength)
		set reminder = ##class(%DynamicObject).%FromJSON(json)
		set n = $increment(^MondayBrief.MockPortal), ^MondayBrief.MockPortal(n) = json
		set ticket = "MOCK-"_reminder.supplierId_"-"_$translate($justify(n, 4), " ", "0")
		$$$LOGINFO("Mock supplier portal: reminder "_ticket_" for shipment "_reminder.shipmentId_" ("_reminder.supplierId_")")
		set pOutput = ##class(%GlobalCharacterStream).%New()
		do pOutput.Write({"ticket": (ticket), "status": "received", "receivedAt": (##class(MondayBrief.Clock).Now())}.%ToJSON())
		do pOutput.SetAttribute("Content-Type", "application/json")
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

}
