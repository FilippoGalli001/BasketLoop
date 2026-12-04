/// Tests for MondayBrief.Rest.AutoDocs (Community Opportunity idea DPI-I-767: automatic interactive /docs for %CSP.REST).
/// Covers both spec-first (%REST.Spec, MondayBrief.API.disp) and legacy %CSP.REST (UrlMap introspection).
Class MondayBrief.Test.AutoDocs Extends %UnitTest.TestCase
{

/// Spec-first %CSP.REST dispatch class (MondayBrief.API.disp): reads XData OpenAPI from MondayBrief.API.spec
/// and populates host, basePath and x-autodocs metadata.
Method TestSpecFirstDiscovery()
{
	set spec = ##class(MondayBrief.Rest.AutoDocs).Spec("MondayBrief.API.disp", "/api/mondaybrief/v1", "localhost:52791", .sc)
	do $$$AssertStatusOK(sc, "Spec succeeds for MondayBrief.API.disp")
	do $$$AssertTrue($isobject(spec), "Returns a %DynamicObject")
	do $$$AssertEquals(spec.swagger, "2.0", "OpenAPI 2.0")
	do $$$AssertEquals(spec.basePath, "/api/mondaybrief/v1", "basePath updated")
	do $$$AssertEquals(spec.host, "localhost:52791", "host updated")
	do $$$AssertEquals(spec."x-autodocs".mode, "spec-first", "Detected spec-first mode")
	do $$$AssertEquals(spec."x-autodocs".idea, "DPI-I-767", "Idea tag present")
	do $$$AssertTrue(spec.paths.%IsDefined("/lots/next"), "Task 2 /lots/next route present")
	do $$$AssertTrue(spec.paths.%IsDefined("/picklist"), "/picklist route present")
	do $$$AssertTrue(spec.definitions.%IsDefined("NextLot"), "NextLot schema present")
}

/// Legacy %CSP.REST dispatch class (XData UrlMap only, no %REST.Spec): introspects routes, :params and method docs.
Method TestLegacyUrlMapIntrospection()
{
	set spec = ##class(MondayBrief.Rest.AutoDocs).Spec("MondayBrief.Test.LegacyRestSample", "/api/legacy", "demo.local", .sc)
	do $$$AssertStatusOK(sc, "Spec succeeds for legacy %CSP.REST class")
	do $$$AssertEquals(spec.swagger, "2.0", "OpenAPI 2.0")
	do $$$AssertEquals(spec.basePath, "/api/legacy", "basePath set")
	do $$$AssertEquals(spec.host, "demo.local", "host set")
	do $$$AssertEquals(spec."x-autodocs".mode, "urlmap-introspection", "Detected UrlMap introspection mode")
	set pathGet = "/warehouses/{siteId}/lots/{lotId}"
	do $$$AssertTrue(spec.paths.%IsDefined(pathGet), "Converted :siteId and :lotId to OpenAPI braces")
	set getOp = spec.paths.%Get(pathGet).get
	do $$$AssertEquals(getOp.operationId, "GetLot", "operationId from Route Call")
	do $$$AssertEquals(getOp.summary, "Read one warehouse lot by site and lot id.", "summary from method doc comment")
	do $$$AssertEquals(getOp.parameters.%Size(), 2, "Two path parameters discovered")
	do $$$AssertEquals(getOp.parameters.%Get(0).name, "siteId", "First path param")
	do $$$AssertEquals(getOp.parameters.%Get(1).name, "lotId", "Second path param")
	set postPath = "/warehouses/{siteId}/alerts"
	do $$$AssertTrue(spec.paths.%IsDefined(postPath), "POST route discovered")
	set postOp = spec.paths.%Get(postPath).post
	do $$$AssertEquals(postOp.operationId, "PostAlert", "POST operationId")
	do $$$AssertEquals(postOp.parameters.%Size(), 2, "Path param plus body param on POST")
	do $$$AssertEquals(postOp.parameters.%Get(1).in, "body", "Body param added for POST")
}

/// Unknown dispatch class returns an error cleanly.
Method TestUnknownDispatchFails()
{
	set spec = ##class(MondayBrief.Rest.AutoDocs).Spec("MondayBrief.DoesNotExist", "/api/none", "", .sc)
	do $$$AssertStatusNotOK(sc, "Unknown class returns error status")
	do $$$AssertEquals(spec, "", "No spec returned on error")
}

/// Self-contained DocsPage XData is present and contains the interactive explorer (no CDN script tags).
Method TestDocsPageSelfContained()
{
	set xdata = ##class(%Dictionary.CompiledXData).%OpenId("MondayBrief.Rest.AutoDocs||DocsPage")
	do $$$AssertTrue($isobject(xdata), "DocsPage XData compiled")
	do xdata.Data.Rewind()
	set html = xdata.Data.Read(32000)
	do $$$AssertTrue(html [ "openapi.json", "Fetches live openapi.json")
	do $$$AssertTrue(html [ "Try it out", "Interactive Try it out button present")
	do $$$AssertTrue(html '[ "https://unpkg.com", "No external CDN dependency")
}

}
