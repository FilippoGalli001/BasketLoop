/// Interactive API docs that appear by themselves (idea DPI-I-767). Add one line to a %CSP.REST dispatch class, or to
/// the .impl class of a spec-first API:
///   Projection AutoDocs As MondayBrief.Rest.AutoDocsProjection;
/// Each time the class compiles, every web application that dispatches to it gets <app>/docs/ (AutoDocs.EnableFor).
/// When the class is deleted, the docs applications go too. A web application created after the compile gets its docs
/// at the next compile, or with AutoDocs.Enable(app). A compile never fails because of the docs: without the security
/// privileges to create web applications, the projection only writes a warning.
Class MondayBrief.Rest.AutoDocsProjection Extends %Projection.AbstractProjection
{

ClassMethod CreateProjection(classname As %String, ByRef parameters As %String, modified As %String, qstruct) As %Status
{
	try {
		set sc = ##class(MondayBrief.Rest.AutoDocs).EnableFor(classname, .apps)
		if 'sc { write !, "AutoDocs: no /docs for ", classname, ": ", $system.Status.GetOneErrorText(sc), ! }
	} catch ex {
		write !, "AutoDocs: no /docs for ", classname, ": ", ex.DisplayString(), !
	}
	quit $$$OK
}

ClassMethod RemoveProjection(classname As %String, ByRef parameters As %String, recompile As %Boolean, modified As %String, qstruct) As %Status
{
	quit:recompile $$$OK
	try {
		set sc = ##class(MondayBrief.Rest.AutoDocs).DisableFor(classname)
		if 'sc { write !, "AutoDocs: /docs not removed for ", classname, ": ", $system.Status.GetOneErrorText(sc), ! }
	} catch ex {
		write !, "AutoDocs: /docs not removed for ", classname, ": ", ex.DisplayString(), !
	}
	quit $$$OK
}

}
