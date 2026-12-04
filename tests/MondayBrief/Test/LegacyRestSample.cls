/// Minimal legacy %CSP.REST dispatch class (UrlMap only, no %REST.Spec) used by MondayBrief.Test.AutoDocs
/// to verify automatic OpenAPI introspection of non-spec-first IRIS REST applications (DPI-I-767).
Class MondayBrief.Test.LegacyRestSample Extends %CSP.REST
{

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
  <Route Url="/warehouses/:siteId/lots/:lotId" Method="GET" Call="GetLot" />
  <Route Url="/warehouses/:siteId/alerts" Method="POST" Call="PostAlert" />
</Routes>
}

/// Read one warehouse lot by site and lot id.
/// Returns the current shelf-life status for the warehouse team.
ClassMethod GetLot(siteId As %String, lotId As %String) As %Status
{
	quit $$$OK
}

/// Record a manual warehouse alert for a site.
ClassMethod PostAlert(siteId As %String) As %Status
{
	quit $$$OK
}

}
