/// Reminder to a supplier about an overdue truck, sent by Sam's decision (dock check-in issue, or option C of the
/// scarce-component scenario) to the supplier portal through the Production.
Class MondayBrief.Msg.SupplierReminder Extends Ens.Request
{

Property supplierId As %String;

Property shipmentId As %String(MAXLEN = 100);

Property componentId As %String;

/// Units of the component on the truck.
Property units As %Numeric;

/// Estimated time of arrival the supplier gave (already passed).
Property eta As %String;

/// Issue (or scenario analysis) of the decision.
Property decisionId As %String(MAXLEN = 100);

Property reason As %String(MAXLEN = 1000);

/// JSON body for the supplier portal.
Method ToJSON() As %String
{
	quit {"supplierId": (..supplierId), "shipmentId": (..shipmentId), "componentId": (..componentId), "units": (+..units), "eta": (..eta), "decisionId": (..decisionId), "reason": (..reason)}.%ToJSON()
}
}
