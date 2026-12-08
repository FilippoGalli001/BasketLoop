/// BasketLoop REST API (spec: BasketLoop.API.spec). Thin layer over BasketLoop.Lots and BasketLoop.Reservations:
/// the same rules as Sam's decisions, so the API and the issues never disagree on what is free.
Class BasketLoop.API.impl Extends %REST.Impl [ ProcedureBlock ]
{

/// Interactive docs at /api/basketloop/v1/docs/, enabled again each time this class compiles (idea DPI-I-767).
Projection AutoDocs As BasketLoop.Rest.AutoDocsProjection;

Parameter ExposeServerExceptions = 0;

/// Decision type and id written on reservations made through the API.
Parameter DECISION = "API";

/// GET /lots/next?item=&shipDate=
ClassMethod GetNextLot(item As %String, shipDate As %String) As %DynamicObject
{
	if $get(item) = "" { quit ..Fail(400, "item is required") }
	set sc = ##class(BasketLoop.Lots).Next(item, $get(shipDate), .result)
	if 'sc {
		set msg = ..Message(sc)
		quit ..Fail($select(msg [ "Unknown item":404, 1:400), msg)
	}
	quit result
}

/// POST /reservations {"salesOrderLineId": ...}: the whole basket of the line, or nothing.
ClassMethod CreateReservation(body As %DynamicObject) As %DynamicObject
{
	set lineId = $select($isobject($get(body)):body.salesOrderLineId, 1:"")
	if lineId = "" { quit ..Fail(400, "salesOrderLineId is required") }
	set line = ##class(BasketLoop.Reservations).OpenByUid("SC.Data.SalesOrderLine", lineId)
	if '$isobject(line) { quit ..Fail(404, "Unknown order line "_lineId) }
	set order = ##class(BasketLoop.Reservations).OpenByUid("SC.Data.SalesOrder", line.salesOrderId)
	if '$isobject(order) || '$listfind($listbuild("Open", "PartialShip"), order.orderStatus) {
		quit ..Fail(409, "Order "_line.salesOrderId_" is not open")
	}
	kill prefer
	set sc = ##class(BasketLoop.Reservations).ReserveLine(lineId, ..#DECISION, ..#DECISION, .prefer, .plan)
	if 'sc { quit ..Fail(409, ..Message(sc)) }
	do ..Refresh()
	set result = {"salesOrderLineId": (lineId), "status": "Reserved", "components": []}
	for i=1:1:$order(plan(""), -1) {
		do result.components.%Push({"componentId": ($list(plan(i), 1)), "lotId": ($list(plan(i), 2)), "quantity": (+$list(plan(i), 3)), "pickBy": ($list(plan(i), 4))})
	}
	do ..%SetStatusCode("201")
	quit result
}

/// DELETE /reservations/{salesOrderLineId}
ClassMethod ReleaseReservation(salesOrderLineId As %String) As %DynamicObject
{
	set result = {"salesOrderLineId": (salesOrderLineId), "status": "Released", "components": []}
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT componentId, lotId, quantity, pickBy FROM SC_Data.Reservation WHERE salesOrderLineId = ? AND status = 'Reserved'", salesOrderLineId)
	while rs.%Next() { do result.components.%Push({"componentId": (rs.componentId), "lotId": (rs.lotId), "quantity": (+rs.quantity), "pickBy": (rs.pickBy)}) }
	if result.components.%Size() = 0 { quit ..Fail(404, "No active reservation for order line "_salesOrderLineId) }
	set sc = ##class(BasketLoop.Reservations).ReleaseLine(salesOrderLineId)
	if 'sc { quit ..Fail(500, ..Message(sc)) }
	do ..Refresh()
	quit result
}

/// GET /picklist
ClassMethod GetPickList() As %DynamicObject
{
	set sc = ##class(BasketLoop.Lots).PickList(.result)
	if 'sc { quit ..Fail(500, ..Message(sc)) }
	quit result
}

/// GET /baskets
ClassMethod GetBaskets() As %DynamicObject
{
	set sc = ##class(BasketLoop.Baskets).View(.result)
	if 'sc { quit ..Fail(500, ..Message(sc)) }
	quit result
}

/// GET /humidity
ClassMethod GetHumidity() As %DynamicObject
{
	set sc = ##class(BasketLoop.Humidity).Next72h(.result)
	if 'sc { quit ..Fail(500, ..Message(sc)) }
	quit result
}

/// GET /brief
ClassMethod GetBrief() As %DynamicObject
{
	set sc = ##class(BasketLoop.Brief).State(.result)
	if 'sc { quit ..Fail(500, ..Message(sc)) }
	quit result
}

/// POST /decisions/{issueId} {"option": "1"}
ClassMethod Decide(issueId As %String, body As %DynamicObject) As %DynamicObject
{
	set option = $select($isobject($get(body)):body.option, 1:"")
	if option = "" { quit ..Fail(400, "option is required") }
	set sc = ##class(BasketLoop.Brief).Decide(issueId, option, .result, .code)
	if 'sc { quit ..Fail(500, ..Message(sc)) }
	if code >= 300 { quit ..Fail(409, $select(result.Message'="":result.Message, result.message'="":result.message, 1:result.%ToJSON())) }
	do ..%SetStatusCode("202")
	quit {"issueId": (issueId), "option": (option), "sco": (result)}
}

/// POST /reset
ClassMethod ResetDemo() As %DynamicObject
{
	set sc = ##class(BasketLoop.Demo).Reset(.result)
	if 'sc { quit ..Fail(500, ..Message(sc)) }
	quit result
}

/// POST /weather {"mode": "replay" | "historical" | "live"}
ClassMethod SetWeather(body As %DynamicObject) As %DynamicObject
{
	set mode = $select($isobject($get(body)):body.mode, 1:"")
	set sc = ##class(BasketLoop.Brief).SetWeatherMode(mode)
	if 'sc { quit ..Fail(400, ..Message(sc)) }
	quit {"weatherMode": (mode)}
}

/// GET /_spec: the specification in BasketLoop.API.spec, with the host of the request.
ClassMethod GetSpec() As %DynamicObject
{
	set spec = ##class(%DynamicObject).%FromJSON(##class(%Dictionary.CompiledXData).%OpenId("BasketLoop.API.spec||OpenAPI").Data)
	if $isobject($get(%request)) && (%request.GetCgiEnv("HTTP_HOST") '= "") { set spec.host = %request.GetCgiEnv("HTTP_HOST") }
	quit spec
}

/// After a write the risks change (a lot may no longer be at risk, a shortage may change): refresh them and the issues.
ClassMethod Refresh() [ Private ]
{
	set sc = ##class(BasketLoop.Risk.Engine).Refresh(1)
	if 'sc { do ##class(%SYS.System).WriteToConsoleLog("BasketLoop API refresh: "_$system.Status.GetErrorText(sc), , 1) }
}

ClassMethod Fail(pCode As %Integer, pMessage As %String) As %DynamicObject [ Private ]
{
	do ..%SetStatusCode(pCode)
	quit {"error": (pMessage)}
}

/// Error text without the "ERROR #5001: " prefix.
ClassMethod Message(pStatus As %Status) As %String [ Private ]
{
	set text = $system.Status.GetOneErrorText(pStatus)
	quit $select(text?1"ERROR #"1.N1": ".E:$piece(text, ": ", 2, *), 1:text)
}

}
