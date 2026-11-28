/// Sends a reminder to the supplier portal over REST (POST <URL> with a JSON body). In this demo the portal is
/// MondayBrief.Supplier.MockPortal, a service of the same Production listening on localhost.
Class MondayBrief.Supplier.PortalOperation Extends Ens.BusinessOperation
{

Parameter ADAPTER = "EnsLib.HTTP.OutboundAdapter";

Property Adapter As EnsLib.HTTP.OutboundAdapter;

Parameter INVOCATION = "Queue";

Method Remind(pRequest As MondayBrief.Msg.SupplierReminder, Output pResponse As MondayBrief.Msg.SupplierReminderAck) As %Status
{
	set sc = $$$OK
	try {
		set http = ##class(%Net.HttpRequest).%New()
		set http.ContentType = "application/json"
		do http.EntityBody.Write(pRequest.ToJSON())
		$$$ThrowOnError(..Adapter.SendFormDataArray(.resp, "POST", http, , , ..Adapter.URL))
		if resp.StatusCode '= 200 { $$$ThrowStatus($$$ERROR($$$GeneralError, "Supplier portal answered HTTP "_resp.StatusCode)) }
		set body = ##class(%DynamicObject).%FromJSON(resp.Data)
		set pResponse = ##class(MondayBrief.Msg.SupplierReminderAck).%New()
		set pResponse.ticket = body.ticket, pResponse.status = body.status, pResponse.receivedAt = body.receivedAt
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

XData MessageMap
{
<MapItems>
<MapItem MessageType="MondayBrief.Msg.SupplierReminder">
<Method>Remind</Method>
</MapItem>
</MapItems>
}

}
