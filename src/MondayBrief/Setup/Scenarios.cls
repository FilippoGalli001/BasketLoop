/// Scenario Analysis templates, created through the implementation of the scsam API
/// (the same code that answers POST /api/SC/scsam/v1/templates).
Class MondayBrief.Setup.Scenarios
{

/// Template for the scarce Christmas components. Context parameter: shipBy (last requested ship date in scope).
/// Names are alphanumeric only (SCO rejects others).
XData Templates [ MimeType = application/json ]
{
[
  {
    "name": "MBScarceComponents",
    "transformation": {"name": "MBAllocationPolicies", "rules": [
      {"name": "OldestFirst", "description": "Oldest orders first", "type": "ObjectScript",
       "expression": "##class(MondayBrief.SAM.Allocation).OldestFirst()", "parameters": ["shipBy"], "callAction": "MondayBriefSAMCallAction"},
      {"name": "MostBaskets", "description": "Most baskets by the ship-by date", "type": "ObjectScript",
       "expression": "##class(MondayBrief.SAM.Allocation).MostBaskets()", "parameters": ["shipBy"], "callAction": "MondayBriefSAMCallAction"}]},
    "validation": {"name": "MBAllocationChecks", "rules": [
      {"name": "HasAllocation", "description": "At least one basket served", "type": "ObjectScript",
       "expression": "##class(MondayBrief.SAM.Allocation).HasAllocation()", "parameters": ["shipBy"]}]},
    "impact": {"name": "MBChristmasImpact", "rules": [
      {"name": "christmasBaskets", "description": "Baskets served by the ship-by date", "type": "ObjectScript",
       "expression": "##class(MondayBrief.SAM.Allocation).ImpactBaskets()", "parameters": ["shipBy"]},
      {"name": "christmasMargin", "description": "Margin of the baskets served", "type": "ObjectScript",
       "expression": "##class(MondayBrief.SAM.Allocation).ImpactMargin()", "parameters": ["shipBy"]},
      {"name": "lateBasketsLeftOut", "description": "Baskets already past their requested ship date left out", "type": "ObjectScript",
       "expression": "##class(MondayBrief.SAM.Allocation).ImpactLateLeftOut()", "parameters": ["shipBy"]}]},
    "recommendation": "MondayBrief.SAM.RecommendMoreBaskets",
    "transformationValidationRulesMapping": [
      {"transformationRuleName": "OldestFirst", "validationRuleNames": ["HasAllocation"]},
      {"transformationRuleName": "MostBaskets", "validationRuleNames": ["HasAllocation"]}]
  }
]
}

/// Create every template that does not exist yet. Idempotent (an existing template is left as it is).
ClassMethod CreateAll() As %Status
{
	set sc = $$$OK
	try {
		set xdata = ##class(%Dictionary.CompiledXData).%OpenId($classname()_"||Templates", , .sc)
		$$$ThrowOnError(sc)
		set defs = ##class(%DynamicAbstractObject).%FromJSON(xdata.Data)
		// samAPI.impl is a %REST.Impl: outside a REST request it needs a %response object to write its status to.
		new %response
		set %response = ##class(%CSP.Response).%New()
		set iter = defs.%GetIterator()
		while iter.%GetNext(, .def) {
			if ..Exists(def.name) { write "Scenario template ", def.name, ": exists", ! continue }
			set result = ##class(SC.Core.Analytics.SAM.samAPI.impl).CreateTemplates(def)
			set json = $select($isobject(result):result.%ToJSON(), 1:$get(result))
			write "Scenario template ", def.name, ": ", $extract(json, 1, 300), !
			if '..Exists(def.name) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Scenario template "_def.name_" not created: "_json)) }
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

ClassMethod Exists(pName As %String) As %Boolean [ Private ]
{
	set result = ##class(SC.Core.Analytics.SAM.samAPI.impl).GetTemplateByName(pName)
	quit $isobject(result) && (result.name = pName)
}

}
