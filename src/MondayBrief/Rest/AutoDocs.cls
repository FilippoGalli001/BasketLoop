/// Interactive OpenAPI documentation (<app>/docs/ and <app>/docs/openapi.json) for a %CSP.REST web application.
/// Implements the InterSystems Community Opportunity idea DPI-I-767 ("Automatically Expose Interactive API Documentation").
///   - Spec-first (%REST.Spec): the OpenAPI XData of the .spec class, with host and basePath of the running app.
///   - Legacy %CSP.REST (UrlMap only): the spec IRIS generates from the UrlMap and the method comments
///     (%REST.API.GetWebRESTApplication, the same as /api/mgmnt/v1/:ns/spec/:app).
/// Automatic: add "Projection AutoDocs As MondayBrief.Rest.AutoDocsProjection;" to the dispatch class (or to the .impl
/// class of a spec-first API), and every web application that dispatches to it gets /docs when the class compiles.
/// By hand: do ##class(MondayBrief.Rest.AutoDocs).Enable("/api/mondaybrief/v1").
/// The docs application opens without a password and only reads class metadata (role with %DB_<NS>:R); "Try it out"
/// calls the API itself with the caller's own credentials.
Class MondayBrief.Rest.AutoDocs Extends %CSP.REST
{

Parameter HandleCorsRequest = 0;

Parameter CONTENTTYPE = "application/json";

Parameter DOCSROLE = "MondayBriefDocs";

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
  <Route Url="/" Method="GET" Call="DocsUI" />
  <Route Url="/openapi.json" Method="GET" Call="OpenApiJson" />
</Routes>
}

/// Enable /docs (and /docs/openapi.json) for an existing %CSP.REST web application. Idempotent.
/// Creates a nested read-only web application <pWebAppUrl><pDocsSuffix> backed by this class and stores the
/// target dispatch class in ^MondayBrief.AutoDocs in the target namespace.
ClassMethod Enable(pWebAppUrl As %String, pDocsSuffix As %String = "/docs") As %Status
{
	set sc = $$$OK
	try {
		set targetUrl = ..NormalizePath(pWebAppUrl)
		set suffix = ..NormalizePath(pDocsSuffix)
		if targetUrl = "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "Web application path is required")) }
		set docsUrl = targetUrl_suffix
		new $namespace
		set $namespace = "%SYS"
		if '##class(Security.Applications).Exists(targetUrl) {
			$$$ThrowStatus($$$ERROR($$$GeneralError, "Web application not found: "_targetUrl))
		}
		$$$ThrowOnError(##class(Security.Applications).Get(targetUrl, .appProps))
		set ns = $get(appProps("NameSpace"))
		set dispatch = $get(appProps("DispatchClass"))
		if dispatch = "" {
			$$$ThrowStatus($$$ERROR($$$GeneralError, "Web application "_targetUrl_" has no DispatchClass"))
		}
		// Minimal read-only role on the target namespace database so the docs UI can read compiled class metadata
		// without giving UnknownUser any write or global privilege.
		set role = ..#DOCSROLE_"_"_$zconvert(ns, "U")
		set res = "%DB_"_$zconvert(ns, "U")_":R"
		if '##class(Security.Roles).Exists(role) {
			$$$ThrowOnError(##class(Security.Roles).Create(role, "Read-only compiled metadata for AutoDocs (DPI-I-767)", res))
		}
		kill props
		set props("NameSpace") = ns
		set props("DispatchClass") = $classname()
		set props("AutheEnabled") = 64
		set props("MatchRoles") = ":"_role
		set props("IsNameSpaceDefault") = 0
		set props("Enabled") = 1
		set props("Description") = "Interactive OpenAPI documentation for "_targetUrl_" (DPI-I-767)"
		if ##class(Security.Applications).Exists(docsUrl) {
			$$$ThrowOnError(##class(Security.Applications).Modify(docsUrl, .props))
		} else {
			$$$ThrowOnError(##class(Security.Applications).Create(docsUrl, .props))
		}
		set $namespace = ns
		set ^MondayBrief.AutoDocs(docsUrl) = $listbuild(targetUrl, dispatch)
		write:$x>0 !
		write "AutoDocs: ", docsUrl, " -> ", targetUrl, " (", dispatch, ")", !
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Remove the docs application of a web application, if AutoDocs created it.
ClassMethod Disable(pWebAppUrl As %String, pDocsSuffix As %String = "/docs") As %Status
{
	set sc = $$$OK
	try {
		set docsUrl = ..NormalizePath(pWebAppUrl)_..NormalizePath(pDocsSuffix)
		new $namespace
		set $namespace = "%SYS"
		quit:'##class(Security.Applications).Exists(docsUrl)
		$$$ThrowOnError(##class(Security.Applications).Get(docsUrl, .props))
		quit:$get(props("DispatchClass"))'=$classname()
		$$$ThrowOnError(##class(Security.Applications).Delete(docsUrl))
		set ns = $get(props("NameSpace"))
		if ns '= "" { set $namespace = ns  kill ^MondayBrief.AutoDocs(docsUrl) }
		write:$x>0 !
		write "AutoDocs: ", docsUrl, " removed", !
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Enable /docs for every web application that dispatches to pClass. pClass may also be the .impl or .spec class of a
/// spec-first API: then the web applications of its .disp class. pApps = how many were enabled. Used by
/// AutoDocsProjection when the class compiles.
ClassMethod EnableFor(pClass As %String, Output pApps As %Integer) As %Status
{
	set sc = $$$OK, pApps = 0
	try {
		$$$ThrowOnError(..AppsFor(pClass, .apps))
		for i = 1:1:apps {
			$$$ThrowOnError(..Enable(apps(i)))
			set pApps = pApps + 1
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Remove /docs from every web application that dispatches to pClass (see EnableFor).
ClassMethod DisableFor(pClass As %String) As %Status
{
	set sc = $$$OK
	try {
		$$$ThrowOnError(..AppsFor(pClass, .apps))
		for i = 1:1:apps { $$$ThrowOnError(..Disable(apps(i))) }
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// The web applications whose dispatch class is pClass, or the .disp sibling of a .impl or .spec class.
ClassMethod AppsFor(pClass As %String, Output pApps) As %Status [ Private ]
{
	kill pApps
	set pApps = 0, sc = $$$OK
	set last = $piece(pClass, ".", *), dispatch = pClass
	if (last = "impl") || (last = "spec") { set dispatch = $piece(pClass, ".", 1, *-1)_".disp" }
	try {
		new $namespace
		set $namespace = "%SYS"
		set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT Name FROM Security.Applications WHERE DispatchClass = ?", dispatch)
		$$$ThrowSQLIfError(rs.%SQLCODE, rs.%Message)
		while rs.%Next() { set pApps = pApps + 1, pApps(pApps) = rs.Name }
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Serve the self-contained interactive OpenAPI Explorer UI (GET /docs or /docs/).
ClassMethod DocsUI() As %Status
{
	set %response.ContentType = "text/html; charset=utf-8"
	set xdata = ##class(%Dictionary.CompiledXData).%OpenId($classname()_"||DocsPage")
	if '$isobject(xdata) {
		set %response.Status = "500 Internal Server Error"
		write "DocsPage XData missing"
		quit $$$OK
	}
	do xdata.Data.Rewind()
	while 'xdata.Data.AtEnd {
		write xdata.Data.Read(16000)
	}
	quit $$$OK
}

/// Serve the live OpenAPI 2.0 specification for the registered %CSP.REST dispatch class (GET /docs/openapi.json).
ClassMethod OpenApiJson() As %Status
{
	set %response.ContentType = "application/json; charset=utf-8"
	set sc = ..ResolveCurrent(.targetUrl, .dispatch)
	if 'sc {
		set %response.Status = "404 Not Found"
		write ({"error": ($system.Status.GetOneErrorText(sc))}).%ToJSON()
		quit $$$OK
	}
	set host = $select($isobject($get(%request)):%request.GetCgiEnv("HTTP_HOST"), 1:"")
	set spec = ..Spec(dispatch, targetUrl, host, .sc)
	if 'sc || '$isobject(spec) {
		set %response.Status = "500 Internal Server Error"
		write ({"error": ($system.Status.GetOneErrorText(sc))}).%ToJSON()
		quit $$$OK
	}
	write spec.%ToJSON()
	quit $$$OK
}

/// The OpenAPI 2.0 specification of a %CSP.REST dispatch class, for the web application pBasePath.
/// Spec-first (a %REST.Spec class): its OpenAPI XData, which keeps the schemas and the query parameters. Legacy
/// (UrlMap only): the spec IRIS generates for the web application, which must exist.
ClassMethod Spec(pDispatchClass As %String, pBasePath As %String = "", pHost As %String = "", Output pSC As %Status) As %DynamicObject
{
	set pSC = $$$OK, spec = ""
	try {
		if pDispatchClass = "" || '##class(%Dictionary.CompiledClass).%ExistsId(pDispatchClass) {
			$$$ThrowStatus($$$ERROR($$$GeneralError, "Dispatch class not found: "_pDispatchClass))
		}
		// Spec-first: a class <pkg>.disp compiled from <pkg>.spec, whose XData OpenAPI is the source.
		set specClass = ""
		if $piece(pDispatchClass, ".", *) = "disp" {
			set candidate = $piece(pDispatchClass, ".", 1, *-1)_".spec"
			if ##class(%Dictionary.CompiledXData).%ExistsId(candidate_"||OpenAPI") { set specClass = candidate }
		} elseif ##class(%Dictionary.CompiledXData).%ExistsId(pDispatchClass_"||OpenAPI") {
			set specClass = pDispatchClass
		}
		if specClass '= "" {
			set xdata = ##class(%Dictionary.CompiledXData).%OpenId(specClass_"||OpenAPI", , .sc)
			$$$ThrowOnError(sc)
			set spec = ##class(%DynamicObject).%FromJSON(xdata.Data)
			set spec."x-autodocs" = {"mode": "spec-first", "dispatchClass": (pDispatchClass), "specClass": (specClass), "idea": "DPI-I-767"}
		} else {
			if pBasePath = "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "A legacy REST class needs its web application")) }
			$$$ThrowOnError(##class(%REST.API).GetWebRESTApplication("", ..NormalizePath(pBasePath), .spec))
			do ..Complete(spec, pDispatchClass)
			set spec."x-autodocs" = {"mode": "iris-urlmap", "dispatchClass": (pDispatchClass), "idea": "DPI-I-767"}
		}
		if pBasePath '= "" { set spec.basePath = ..NormalizePath(pBasePath) }
		if pHost '= "" { set spec.host = pHost }
	} catch ex {
		set pSC = ex.AsStatus()
		set spec = ""
	}
	quit spec
}

/// Fill what the spec IRIS generates from a UrlMap leaves out: title and description from the class comment, Basic
/// auth, a summary (the first sentence of the method comment) and a JSON body for POST, PUT and PATCH.
ClassMethod Complete(pSpec As %DynamicObject, pDispatchClass As %String) [ Private ]
{
	set:pSpec.swagger="" pSpec.swagger = "2.0"
	set cls = ##class(%Dictionary.CompiledClass).%OpenId(pDispatchClass)
	set desc = $select($isobject(cls):$zstrip($translate(cls.Description, $char(13,10), "  "), "<>W"), 1:"")
	if '$isobject(pSpec.info) { set pSpec.info = {} }
	set:pSpec.info.title="" pSpec.info.title = pDispatchClass_" API"
	set:pSpec.info.version="" pSpec.info.version = "1.0.0"
	set:(pSpec.info.description="")&&(desc'="") pSpec.info.description = desc
	if '$isobject(pSpec.securityDefinitions) {
		set pSpec.securityDefinitions = {"basicAuth": {"type": "basic"}}, pSpec.security = [{"basicAuth": []}]
	}
	set paths = pSpec.paths.%GetIterator()
	while paths.%GetNext(.path, .ops) {
		set it = ops.%GetIterator()
		while it.%GetNext(.method, .op) {
			continue:'$isobject(op)
			set text = $zstrip(op.description, "<>W")
			set op.description = text
			if (op.summary = "") && (text '= "") {
				set first = $piece(text, ". ", 1)
				set op.summary = first_$select(first=text:"", 1:".")
			}
			continue:'$listfind($listbuild("post", "put", "patch"), method)
			if '$isobject(op.parameters) { set op.parameters = [] }
			set hasBody = 0, pit = op.parameters.%GetIterator()
			while pit.%GetNext(, .prm) { set:prm.in="body" hasBody = 1 }
			do:'hasBody op.parameters.%Push({"name": "body", "in": "body", "required": false, "schema": {"type": "object"}})
		}
	}
}

ClassMethod ResolveCurrent(Output pTargetUrl As %String, Output pDispatch As %String) As %Status [ Private ]
{
	set pTargetUrl = "", pDispatch = ""
	set app = ..NormalizePath($select($isobject($get(%request)):%request.Application, 1:""))
	if app = "" || '$data(^MondayBrief.AutoDocs(app), info) {
		quit $$$ERROR($$$GeneralError, "No REST web application registered for AutoDocs at "_app)
	}
	set pTargetUrl = $list(info, 1), pDispatch = $list(info, 2)
	quit $$$OK
}

ClassMethod NormalizePath(pPath As %String) As %String [ Private ]
{
	set p = $zstrip(pPath, "<>W")
	while ($length(p) > 1) && ($extract(p, *) = "/") { set p = $extract(p, 1, *-1) }
	if p '= "" && ($extract(p) '= "/") { set p = "/"_p }
	quit p
}

/// Self-contained interactive OpenAPI Explorer UI (no CDN dependency, works offline and inside Docker).
XData DocsPage [ MimeType = text/html ]
{
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Interactive API Docs · AutoDocs (DPI-I-767)</title>
<style>
  :root {
    --bg: #f6f7f9; --card: #ffffff; --ink: #1d2330; --muted: #5d6677; --line: #dfe4ec;
    --chip: #eef2f8; --accent: #1f5fbf; --accent-ink: #ffffff;
    --get: #1b7f4b; --post: #1f5fbf; --put: #a15c00; --delete: #c62828;
    --ok-bg: #e7f5ec; --err-bg: #fdecec;
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #12151b; --card: #1b2029; --ink: #e8ebf0; --muted: #a3acbb; --line: #2c3340;
      --chip: #242b37; --accent: #6fa3ff; --accent-ink: #0d1117;
      --get: #4cc38a; --post: #6fa3ff; --put: #e0a44a; --delete: #ef6b6b;
      --ok-bg: #172b20; --err-bg: #321b1d;
    }
  }
  * { box-sizing: border-box; }
  body { margin: 0; background: var(--bg); color: var(--ink); font: 14.5px/1.45 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
  .wrap { max-width: 1100px; margin: 0 auto; padding: 20px 16px 48px; }
  header { border-bottom: 1px solid var(--line); padding-bottom: 16px; margin-bottom: 18px; }
  h1 { margin: 0; font-size: 24px; letter-spacing: -0.01em; }
  h2 { margin: 24px 0 10px; font-size: 16px; }
  .meta { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin-top: 8px; }
  .chip { background: var(--chip); border-radius: 999px; padding: 3px 10px; font-size: 12.5px; }
  .muted { color: var(--muted); }
  a { color: var(--accent); text-decoration: none; }
  a:hover { text-decoration: underline; }
  .spacer { flex: 1; }
  .auth { background: var(--card); border: 1px solid var(--line); border-radius: 10px; padding: 12px 14px; display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin-bottom: 18px; }
  input, textarea, button { font: inherit; }
  input, textarea { border: 1px solid var(--line); background: var(--bg); color: var(--ink); border-radius: 7px; padding: 5px 9px; }
  textarea { width: 100%; font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 12.5px; min-height: 84px; }
  button { border: 1px solid var(--line); background: var(--card); color: var(--ink); border-radius: 7px; padding: 5px 12px; cursor: pointer; white-space: nowrap; }
  button.primary { background: var(--accent); color: var(--accent-ink); border-color: var(--accent); font-weight: 600; }
  .ep { background: var(--card); border: 1px solid var(--line); border-radius: 10px; margin-bottom: 10px; overflow: hidden; }
  .ep-head { display: flex; gap: 10px; align-items: center; padding: 10px 14px; cursor: pointer; user-select: none; }
  .ep-head:hover { background: var(--chip); }
  .m { font-weight: 700; font-size: 12px; text-transform: uppercase; padding: 3px 8px; border-radius: 6px; min-width: 64px; text-align: center; color: #fff; }
  .m.get { background: var(--get); } .m.post { background: var(--post); } .m.put, .m.patch { background: var(--put); } .m.delete { background: var(--delete); }
  .path { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-weight: 600; }
  .sum { color: var(--muted); font-size: 13.5px; flex: 1; }
  .ep-body { display: none; border-top: 1px solid var(--line); padding: 12px 14px; }
  .ep.open .ep-body { display: block; }
  .params { display: grid; gap: 8px; margin: 10px 0; }
  .param { display: grid; grid-template-columns: 180px 1fr; gap: 8px; align-items: center; }
  @media (max-width: 640px) { .param { grid-template-columns: 1fr; } }
  .req { color: var(--delete); font-weight: 700; margin-left: 3px; }
  pre { background: var(--chip); border-radius: 8px; padding: 10px 12px; overflow-x: auto; font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 12.5px; margin: 8px 0; white-space: pre-wrap; word-break: break-word; }
  .resp { margin-top: 10px; border-radius: 8px; padding: 10px 12px; }
  .resp.ok { background: var(--ok-bg); } .resp.err { background: var(--err-bg); }
  .resp-head { display: flex; gap: 10px; align-items: center; font-weight: 600; font-size: 13px; }
  details.schema { background: var(--card); border: 1px solid var(--line); border-radius: 10px; padding: 10px 14px; margin-bottom: 8px; }
  details.schema summary { cursor: pointer; font-weight: 600; }
</style>
</head>
<body>
<div class="wrap">
  <header>
    <h1 id="title">Loading OpenAPI specification…</h1>
    <p id="desc" class="muted" style="margin:6px 0 0"></p>
    <div class="meta">
      <span class="chip" id="version"></span>
      <span class="chip" id="basePath"></span>
      <span class="chip" id="mode"></span>
      <span class="spacer"></span>
      <a id="home" href="#" hidden></a>
      <a id="rawSpec" href="#" target="_blank" rel="noopener">openapi.json</a>
    </div>
  </header>

  <div class="auth">
    <b>Basic Auth</b>
    <input id="authUser" placeholder="User (e.g. SuperUser)" autocomplete="username" style="width:170px">
    <input id="authPass" type="password" placeholder="Password (e.g. SYS)" autocomplete="current-password" style="width:150px">
    <button id="authSave" class="primary">Authorize</button>
    <button id="authClear">Clear</button>
    <span id="authState" class="muted" style="font-size:13px"></span>
  </div>

  <h2>Endpoints</h2>
  <div id="endpoints"></div>

  <div id="schemasWrap" style="display:none">
    <h2>Schemas</h2>
    <div id="schemas"></div>
  </div>
</div>

<script>
const base = location.pathname.replace(/\/+$/, '');
const specUrl = base + '/openapi.json';
document.getElementById('rawSpec').href = specUrl;

let spec = null;
let auth = null;
try { auth = sessionStorage.getItem('mbAuth'); } catch (e) {}

function updateAuthUI() {
  const st = document.getElementById('authState');
  if (auth) {
    let who = 'credentials set';
    try { who = 'signed in as ' + atob(auth).split(':')[0]; } catch (e) {}
    st.textContent = 'Authorized (' + who + ')';
  } else {
    st.textContent = 'Not authorized (required by protected API endpoints)';
  }
}
document.getElementById('authSave').addEventListener('click', () => {
  const u = document.getElementById('authUser').value, p = document.getElementById('authPass').value;
  if (!u) return;
  auth = btoa(u + ':' + p);
  try { sessionStorage.setItem('mbAuth', auth); } catch (e) {}
  updateAuthUI();
});
document.getElementById('authClear').addEventListener('click', () => {
  auth = null;
  try { sessionStorage.removeItem('mbAuth'); } catch (e) {}
  document.getElementById('authUser').value = '';
  document.getElementById('authPass').value = '';
  updateAuthUI();
});
updateAuthUI();

function h(tag, attrs, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k === 'class') el.className = v;
    else if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else el.setAttribute(k, v);
  }
  for (const kid of kids.flat()) {
    if (kid !== null && kid !== undefined) el.append(kid instanceof Node ? kid : String(kid));
  }
  return el;
}

function exampleFromSchema(schema) {
  if (!schema) return {};
  if (schema.example !== undefined) return schema.example;
  if (schema.$ref && spec && spec.definitions) {
    const name = schema.$ref.split('/').pop();
    return exampleFromSchema(spec.definitions[name]);
  }
  if (schema.type === 'object' && schema.properties) {
    const out = {};
    for (const [k, v] of Object.entries(schema.properties)) {
      if (v.enum && v.enum.length) out[k] = v.enum[0];
      else if (v.type === 'number' || v.type === 'integer') out[k] = 1;
      else if (v.type === 'boolean') out[k] = true;
      else if (v.type === 'array') out[k] = [];
      else out[k] = '';
    }
    return out;
  }
  return {};
}

// Example values come from the spec: x-example, then default.
function defaultValue(p) {
  if (p['x-example'] !== undefined) return String(p['x-example']);
  if (p.default !== undefined) return String(p.default);
  return '';
}

// externalDocs (OpenAPI 2.0) links back to the application, shown only if it answers.
async function showHome(docs) {
  if (!docs || !docs.url) return;
  try {
    const res = await fetch(docs.url, {method: 'HEAD'});
    if (!res.ok) return;
    const a = document.getElementById('home');
    a.href = docs.url;
    a.textContent = docs.description || docs.url;
    a.hidden = false;
  } catch (e) {}
}

function renderEndpoints() {
  const box = document.getElementById('endpoints');
  box.replaceChildren();
  let idx = 0;
  for (const [path, methods] of Object.entries(spec.paths || {})) {
    for (const [method, op] of Object.entries(methods)) {
      idx++;
      const inputs = {};
      let bodyArea = null;
      const paramsBox = h('div', {class: 'params'});
      for (const p of (op.parameters || [])) {
        if (p.in === 'body') {
          bodyArea = h('textarea', {}, JSON.stringify(exampleFromSchema(p.schema), null, 2));
          paramsBox.append(h('div', {}, h('div', {class: 'muted', style: 'margin-bottom:4px'}, 'Request body (JSON)', p.required ? h('span', {class: 'req'}, '*') : null), bodyArea));
        } else {
          const inp = h('input', {value: defaultValue(p), placeholder: p.description || p.type || ''});
          inputs[p.in + ':' + p.name] = {param: p, el: inp};
          paramsBox.append(h('div', {class: 'param'},
            h('label', {}, h('code', {}, p.name), ' ', h('span', {class: 'muted'}, '(' + p.in + ')'), p.required ? h('span', {class: 'req'}, '*') : null),
            inp));
        }
      }
      const curlEl = h('pre', {});
      const respBox = h('div', {});

      function buildRequest() {
        let url = (spec.basePath || '').replace(/\/+$/, '') + path;
        const qs = [];
        for (const {param, el} of Object.values(inputs)) {
          const val = el.value.trim();
          if (param.in === 'path') url = url.replace('{' + param.name + '}', encodeURIComponent(val || '{' + param.name + '}'));
          else if (param.in === 'query' && val !== '') qs.push(encodeURIComponent(param.name) + '=' + encodeURIComponent(val));
        }
        if (qs.length) url += '?' + qs.join('&');
        const body = bodyArea ? bodyArea.value : null;
        let cmd = 'curl -u <user>:<password>';
        if (method.toUpperCase() !== 'GET') cmd += ' -X ' + method.toUpperCase();
        if (body !== null) cmd += " -H 'Content-Type: application/json' -d '" + body.replace(/\s+/g, ' ').trim() + "'";
        cmd += ' "' + location.origin + url + '"';
        curlEl.textContent = cmd;
        return {url, body};
      }

      for (const {el} of Object.values(inputs)) el.addEventListener('input', buildRequest);
      if (bodyArea) bodyArea.addEventListener('input', buildRequest);
      buildRequest();

      const tryBtn = h('button', {class: 'primary', onclick: async () => {
        const {url, body} = buildRequest();
        const opts = {method: method.toUpperCase(), headers: {}};
        if (auth) opts.headers['Authorization'] = 'Basic ' + auth;
        if (body !== null) { opts.headers['Content-Type'] = 'application/json'; opts.body = body; }
        const t0 = performance.now();
        tryBtn.disabled = true;
        try {
          const res = await fetch(url, opts);
          const ms = Math.round(performance.now() - t0);
          const text = await res.text();
          let shown = text;
          try { shown = JSON.stringify(JSON.parse(text), null, 2); } catch (e) {}
          respBox.replaceChildren(h('div', {class: 'resp ' + (res.ok ? 'ok' : 'err')},
            h('div', {class: 'resp-head'}, 'HTTP ' + res.status + ' ' + res.statusText, h('span', {class: 'muted'}, ms + ' ms')),
            h('pre', {}, shown || '(empty body)')));
        } catch (e) {
          respBox.replaceChildren(h('div', {class: 'resp err'}, e.message));
        }
        tryBtn.disabled = false;
      }}, 'Try it out');

      const responses = Object.entries(op.responses || {}).map(([code, r]) =>
        h('div', {class: 'muted', style: 'font-size:13px'}, h('b', {}, code), ' · ', r.description || ''));

      const card = h('div', {class: 'ep' + (idx === 1 ? ' open' : '')},
        h('div', {class: 'ep-head', onclick: () => card.classList.toggle('open')},
          h('span', {class: 'm ' + method}, method),
          h('span', {class: 'path'}, path),
          h('span', {class: 'sum'}, op.summary || '')),
        h('div', {class: 'ep-body'},
          op.description ? h('p', {style: 'margin:0 0 8px'}, op.description) : null,
          paramsBox,
          h('div', {style: 'display:flex;gap:8px;align-items:center;margin:8px 0'}, tryBtn),
          curlEl,
          respBox,
          responses.length ? h('div', {style: 'margin-top:8px'}, h('div', {style: 'font-weight:600;font-size:13px;margin-bottom:3px'}, 'Documented responses'), responses) : null));
      box.append(card);
    }
  }
}

function renderSchemas() {
  const defs = spec.definitions || {};
  const keys = Object.keys(defs);
  if (!keys.length) return;
  document.getElementById('schemasWrap').style.display = 'block';
  const box = document.getElementById('schemas');
  box.replaceChildren();
  for (const name of keys) {
    box.append(h('details', {class: 'schema'},
      h('summary', {}, name),
      h('pre', {}, JSON.stringify(defs[name], null, 2))));
  }
}

(async () => {
  try {
    const res = await fetch(specUrl);
    if (!res.ok) throw new Error('HTTP ' + res.status);
    spec = await res.json();
    document.title = (spec.info && spec.info.title ? spec.info.title + ' · ' : '') + 'API Docs';
    document.getElementById('title').textContent = (spec.info && spec.info.title) || 'API Documentation';
    document.getElementById('desc').textContent = (spec.info && spec.info.description) || '';
    document.getElementById('version').textContent = 'v' + ((spec.info && spec.info.version) || '1.0');
    document.getElementById('basePath').textContent = 'basePath ' + (spec.basePath || '/');
    const ad = spec['x-autodocs'] || {};
    document.getElementById('mode').textContent = 'AutoDocs (' + (ad.mode || 'live') + ' · DPI-I-767)';
    renderEndpoints();
    renderSchemas();
    showHome(spec.externalDocs);
  } catch (e) {
    document.getElementById('title').textContent = 'Failed to load OpenAPI spec: ' + e.message;
  }
})();
</script>
</body>
</html>
}

}
