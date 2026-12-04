/// Automatic interactive OpenAPI documentation (/docs and /docs/openapi.json) for any %CSP.REST dispatch class.
/// Implements InterSystems Community Opportunity idea DPI-I-767 ("Automatically Expose Interactive API Documentation"):
///   - Spec-first (%REST.Spec): reads the OpenAPI XData of the sibling .spec class and updates host/basePath live.
///   - Legacy %CSP.REST (UrlMap): introspects XData UrlMap routes and CompiledMethod comments/parameters on the fly.
/// Enable on any REST web application in one call: do ##class(MondayBrief.Rest.AutoDocs).Enable("/api/mondaybrief/v1")
/// Serves read-only metadata under a minimal role (%DB_<NS>:R); actual "Try it out" calls hit the target API with the
/// caller's own credentials.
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
		write "AutoDocs: ", docsUrl, " -> ", targetUrl, " (", dispatch, ")", !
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

/// Build an OpenAPI 2.0 specification for any %CSP.REST dispatch class.
/// Supports spec-first (%REST.Spec sibling .spec class) and legacy %CSP.REST classes (UrlMap introspection).
ClassMethod Spec(pDispatchClass As %String, pBasePath As %String = "", pHost As %String = "", Output pSC As %Status) As %DynamicObject
{
	set pSC = $$$OK, spec = ""
	try {
		if pDispatchClass = "" || '##class(%Dictionary.CompiledClass).%ExistsId(pDispatchClass) {
			$$$ThrowStatus($$$ERROR($$$GeneralError, "Dispatch class not found: "_pDispatchClass))
		}
		// Mode 1: Spec-first (%REST.Spec). A class <pkg>.disp compiled from <pkg>.spec has sibling XData OpenAPI.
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
			if pBasePath '= "" { set spec.basePath = ..NormalizePath(pBasePath) }
			if pHost '= "" { set spec.host = pHost }
			set spec."x-autodocs" = {
				"mode": "spec-first",
				"dispatchClass": (pDispatchClass),
				"specClass": (specClass),
				"idea": "DPI-I-767"
			}
			quit
		}
		// Mode 2: Legacy %CSP.REST (XData UrlMap + CompiledMethod introspection).
		set spec = ..SpecFromUrlMap(pDispatchClass, pBasePath, pHost, .sc)
		$$$ThrowOnError(sc)
	} catch ex {
		set pSC = ex.AsStatus()
		set spec = ""
	}
	quit spec
}

/// Introspect a legacy %CSP.REST class (XData UrlMap + compiled method comments) into an OpenAPI 2.0 document.
ClassMethod SpecFromUrlMap(pDispatchClass As %String, pBasePath As %String = "", pHost As %String = "", Output pSC As %Status) As %DynamicObject [ Private ]
{
	set pSC = $$$OK
	set cls = ##class(%Dictionary.CompiledClass).%OpenId(pDispatchClass, , .pSC)
	quit:'pSC ""
	set xdata = ##class(%Dictionary.CompiledXData).%OpenId(pDispatchClass_"||UrlMap", , .pSC)
	if 'pSC || '$isobject(xdata) {
		set pSC = $$$ERROR($$$GeneralError, "No OpenAPI or UrlMap XData found in "_pDispatchClass)
		quit ""
	}
	set clsDesc = $zstrip($translate(cls.Description, $char(13), ""), "<>W")
	set spec = {
		"swagger": "2.0",
		"info": {
			"title": (pDispatchClass_" API"),
			"description": ($select(clsDesc'="":clsDesc, 1:"Auto-generated OpenAPI specification from %CSP.REST UrlMap.")),
			"version": "1.0.0"
		},
		"basePath": ($select(pBasePath'="":..NormalizePath(pBasePath), 1:"/")),
		"schemes": ["http", "https"],
		"consumes": ["application/json"],
		"produces": ["application/json"],
		"securityDefinitions": {"basicAuth": {"type": "basic"}},
		"security": [{"basicAuth": []}],
		"paths": {},
		"definitions": {},
		"x-autodocs": {
			"mode": "urlmap-introspection",
			"dispatchClass": (pDispatchClass),
			"idea": "DPI-I-767"
		}
	}
	if pHost '= "" { set spec.host = pHost }
	do xdata.Data.Rewind()
	set pSC = ##class(%XML.XPATH.Document).CreateFromStream(xdata.Data, .xpath)
	quit:'pSC ""
	set pSC = xpath.EvaluateExpression("/Routes", "count(Route)", .cntRes)
	quit:'pSC ""
	set count = $select(cntRes.Count()>0:+cntRes.GetAt(1).Value, 1:0)
	for i=1:1:count {
		set url = ..XPathAttr(xpath, "/Routes/Route["_i_"]/@Url")
		set method = $zconvert(..XPathAttr(xpath, "/Routes/Route["_i_"]/@Method"), "L")
		set call = ..XPathAttr(xpath, "/Routes/Route["_i_"]/@Call")
		continue:(url="")||(method="")
		set oaPath = ..ConvertRoutePath(url, .pathParams)
		if 'spec.paths.%IsDefined(oaPath) { do spec.paths.%Set(oaPath, {}) }
		set pathObj = spec.paths.%Get(oaPath)
		set op = {"operationId": (call), "parameters": [], "responses": {
			"200": {"description": "OK"},
			"400": {"description": "Bad request"},
			"401": {"description": "Unauthorized"}
		}}
		// Extract summary and full description from the compiled method's /// doc comment.
		if call '= "" {
			set m = ##class(%Dictionary.CompiledMethod).%OpenId(pDispatchClass_"||"_call)
			if $isobject(m) {
				set desc = $zstrip($translate(m.Description, $char(13), ""), "<>W")
				set first = $zstrip($piece(desc, $char(10), 1), "<>W")
				if first '= "" { set op.summary = first }
				if desc '= "" && (desc '= first) { set op.description = desc }
			}
		}
		if 'op.%IsDefined("summary") { set op.summary = $zconvert(method, "U")_" "_oaPath }
		// Add path parameters discovered from :param segments.
		for p=1:1:$get(pathParams) {
			do op.parameters.%Push({"name": (pathParams(p)), "in": "path", "required": true, "type": "string"})
		}
		if (method = "post") || (method = "put") || (method = "patch") {
			do op.parameters.%Push({"name": "body", "in": "body", "required": false, "schema": {"type": "object"}})
		}
		do pathObj.%Set(method, op)
	}
	quit spec
}

/// Convert IRIS UrlMap path "/items/:id/lots/:lot" to OpenAPI "/items/{id}/lots/{lot}" and return param names.
ClassMethod ConvertRoutePath(pUrl As %String, Output pParams) As %String [ Private ]
{
	kill pParams
	set pParams = 0, out = ""
	for i=1:1:$length(pUrl, "/") {
		set seg = $piece(pUrl, "/", i)
		if $extract(seg) = ":" {
			set name = $extract(seg, 2, *)
			set pParams = pParams + 1, pParams(pParams) = name
			set seg = "{"_name_"}"
		}
		set out = out_$select(i>1:"/", 1:"")_seg
	}
	quit $select(out="":"/", 1:out)
}

ClassMethod XPathAttr(pDoc As %XML.XPATH.Document, pExpr As %String) As %String [ Private ]
{
	set sc = pDoc.EvaluateExpression("/", pExpr, .res)
	quit:'sc ""
	quit:res.Count()<1 ""
	quit res.GetAt(1).Value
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
      <a href="/brief/">Monday Brief</a>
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

function defaultValue(p) {
  if (p.name === 'item') return 'PART004';
  if (p.name === 'shipDate') return '2026-12-14';
  return '';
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
  } catch (e) {
    document.getElementById('title').textContent = 'Failed to load OpenAPI spec: ' + e.message;
  }
})();
</script>
</body>
</html>
}

}
