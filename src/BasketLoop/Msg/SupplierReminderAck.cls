/// The supplier portal's answer to a reminder.
Class BasketLoop.Msg.SupplierReminderAck Extends Ens.Response
{

Property ticket As %String(MAXLEN = 100);

Property status As %String;

Property receivedAt As %String;
}
