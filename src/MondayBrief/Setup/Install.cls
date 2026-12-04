/// One-shot installer, run at Docker build time (iris.script) and by the IPM module.
/// Every step is idempotent, so running it twice is safe. Custom objects come first and separately
/// (MondayBrief.Setup.Objects), because the cube classes compiled after them are built on their tables.
Class MondayBrief.Setup.Install
{

/// Workflow role and production host that receive Sam's decision tasks.
Parameter WORKFLOWROLE = "MondayBrief Sam";

/// Issue analysis process for lots leaving the 21-day window (KPI LotsAtRiskToday), with Workflow.
Parameter LOTRISKANALYSIS = "MondayBrief Lot At Risk Analysis";

/// Issue analysis process paired with the scarce-component scenario template (no Workflow allowed in it).
Parameter SHORTAGEANALYSIS = "MondayBriefComponentShortage";

/// Call action host run when Sam resolves a scenario analysis (name without spaces, see DEVLOG gotchas).
Parameter SAMCALLACTION = "MondayBriefSAMCallAction";

/// Issue analysis process for overdue trucks of a component short today (KPI DockCheckInToday), with Workflow.
Parameter DOCKANALYSIS = "MondayBrief Dock Check-in Analysis";

/// Operation that sends reminders to the supplier portal over REST.
Parameter PORTAL = "MondayBrief Supplier Portal";

/// Weather: service (mode replay, historical or live; every hour) and operation (Open-Meteo or the recorded week).
Parameter WEATHERSERVICE = "MondayBrief Weather";

Parameter WEATHEROPERATION = "MondayBrief Open-Meteo";

/// Recorded week of Open-Meteo data for the replay mode, in data/weather.
Parameter REPLAYFILE = "harrisburg-2026-11-20.json";

/// Issue analysis process for a humid storage zone (KPI HumidityRiskNext72h), with Workflow.
Parameter HUMIDITYANALYSIS = "MondayBrief Humidity Analysis";

/// Production service of the risk engine: refresh at start, then starts the shortage analyses (every 5 s).
Parameter RISKSERVICE = "MondayBrief Risk Engine";

/// Mock supplier portal: a service of the Production listening on this port inside the container (not published).
Parameter MOCKPORTAL = "MondayBrief Mock Supplier Portal";

Parameter MOCKPORTALPORT = 9981;

/// Outbound HTTPS configuration (Open-Meteo, IPM registry).
Parameter SSLCONFIG = "MondayBrief.SSL";

/// Pinned commit of isc-chlangle/sc-developer-contest-setup for fetching the CrunchCo CSVs cleanly on demand.
Parameter DATASETCOMMIT = "90f15b90705043aab2cd79092db925acc3604a62";

Parameter DATASETURL = "https://github.com/isc-chlangle/sc-developer-contest-setup/archive/90f15b90705043aab2cd79092db925acc3604a62.tar.gz";

/// Web application for the Brief page and IRIS BI (/csp/sc has Analytics disabled in SCO CE).
Parameter WEBAPP = "/csp/mondaybrief";

/// REST API (next-expiring lot, reservations, pick list), spec-first: MondayBrief.API.spec.
Parameter APIAPP = "/api/mondaybrief/v1";

Parameter APIRESOURCE = "MondayBrief_API";

/// Our cubes. SCO's tasks only build and synchronize SCO's own cubes, so these are built by our code.
Parameter CUBES = "MBInventoryCube,MBHumidityCube,MBRiskCube,MBOrderCube,MBRevenueCube";

/// SCO tasks paused during the install: the master task (every minute) synchronizes cubes and creates KPI issues,
/// which would race with the cube build (#20005 lock error) and leave build-time issues in the image.
Parameter SCOTASKS = "SC_MasterTask,SC_SCDailyTask";

/// Suspend (pSuspend=1) or resume (0) SCO's scheduled tasks in the SC namespace.
ClassMethod PauseTasks(pSuspend As %Boolean = 1) As %Status
{
	new $namespace
	set $namespace = "%SYS"
	set sc = $$$OK
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, Name FROM %SYS.Task WHERE NameSpace = 'SC'")
	while rs.%Next() {
		continue:(","_..#SCOTASKS_",")'[(","_rs.Name_",")
		if pSuspend { set sc = $$$ADDSC(sc, ##class(%SYS.Task).Suspend(rs.ID)) } else { set sc = $$$ADDSC(sc, ##class(%SYS.Task).Resume(rs.ID)) }
		write "Task ", rs.Name, ": ", $select(pSuspend:"suspended", 1:"resumed"), !
	}
	quit sc
}

ClassMethod Run(pDataDir As %String) As %Status
{
	set sc = $$$OK
	try {
		write !,"== Monday Brief install",!
		$$$ThrowOnError(..Security())
		$$$ThrowOnError(..SSL())
		$$$ThrowOnError(..WebApp())
		$$$ThrowOnError(..ApiApp())
		$$$ThrowOnError(##class(MondayBrief.Rest.AutoDocs).Enable(..#APIAPP))
		$$$ThrowOnError(##class(MondayBrief.Clock).Set(##class(MondayBrief.Clock).#DEFAULT))
		$$$ThrowOnError(..LoadDataset(pDataDir))
		$$$ThrowOnError(..StandardCost())
		// Declared zones and the recorded week of weather (replay mode), so the image already has the humidity readings.
		set dir = ##class(%File).NormalizeDirectory(pDataDir_"..")
		$$$ThrowOnError(##class(MondayBrief.Humidity).LoadZones(##class(%File).NormalizeDirectory(dir_"mondaybrief")))
		$$$ThrowOnError(..WeatherReplay(##class(%File).NormalizeDirectory(dir_"weather")_..#REPLAYFILE))
		$$$ThrowOnError(..BuildCubes())
		$$$ThrowOnError(..BuildOwnCubes())
		$$$ThrowOnError(..Production())
		$$$ThrowOnError(..Workflow())
		$$$ThrowOnError(##class(MondayBrief.Setup.Scenarios).CreateAll())
		$$$ThrowOnError(##class(MondayBrief.Setup.Kpis).CreateAll())
		$$$ThrowOnError(##class(MondayBrief.Setup.Dashboards).CreateAll())
		// Views and read-only user for the external BI (Metabase, compose profile "bi").
		$$$ThrowOnError(##class(MondayBrief.Setup.BI).Run())
		// Risks of the business clock, computed into the image; SCO turns them into issues once the container runs.
		$$$ThrowOnError(##class(MondayBrief.Risk.Engine).Refresh(0))
		write "Risks: ", ..Count("SC_Data.RiskItem WHERE status = 'Open'"), " open", !
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// SCO CE ships SuperUser, _SYSTEM and Admin with "change password at next login". Until that happens, REST calls
/// with the default password return 401 (SCO Workbench included). This is a local demo image, so the flag is cleared.
ClassMethod Security() As %Status
{
	new $namespace
	set $namespace = "%SYS"
	set sc = $$$OK
	for user = "SuperUser", "_SYSTEM", "Admin" {
		kill props
		set props("ChangePassword") = 0
		set sc = $$$ADDSC(sc, ##class(Security.Users).Modify(user, .props))
	}
	write "Security: default users no longer forced to change password", !
	quit sc
}

/// Entry point invoked by IPM (module.xml Activate phase). Pauses SCO tasks during install, fetches the CrunchCo
/// dataset from the pinned contest commit if not yet present, runs the full setup and resumes SCO tasks.
/// Preserves IPM's outer transaction level: LoadNewModule commits after Activate, while SCO's loaders/cubes can close it.
ClassMethod RunIpm(pBaseDir As %String) As %Status
{
	set sc = $$$OK, paused = 0, tl = $tlevel
	try {
		// Re-activations (e.g. zpm "test") do not need to rebuild every cube if the install already ran.
		if ..Count("SC_Data.Product") > 0 && (##class(%DeepSee.Utils).%GetCubeFactCount("MBInventoryCube") > 0) && ##class(%DeepSee.UserLibrary.Utils).%FolderItemExists("MondayBrief/Warehouse.dashboard") {
			write "Monday Brief: already installed", !
			quit
		}
		set base = ##class(%File).NormalizeDirectory(pBaseDir)
		$$$ThrowOnError(..PauseTasks(1))
		set paused = 1
		$$$ThrowOnError(..Run(##class(%File).NormalizeDirectory(base_"data/crunchco")))
	} catch ex {
		set sc = ex.AsStatus()
	}
	if paused { set sc = $$$ADDSC(sc, ..PauseTasks(0)) }
	if sc { while $tlevel < tl { tstart } }
	quit sc
}

/// Download the CrunchCo CSVs from the pinned contest setup commit if pDataDir does not already hold them, and check
/// each one against crunchco.sha256 in the parent folder (data/crunchco.sha256, versioned).
/// Uses Embedded Python so pure IPM installs work without shell helpers or committing the 4.5 MB CSVs.
ClassMethod EnsureDataset(pDataDir As %String) As %Status
{
	set dir = ##class(%File).NormalizeDirectory(pDataDir)
	if ##class(%File).Exists(dir_"products.csv") && ##class(%File).Exists(dir_"BOM.csv") {
		quit $$$OK
	}
	set sc = $$$OK
	try {
		set count = ..FetchDatasetPy(dir, ..#DATASETURL, ..#DATASETCOMMIT)
		write "Dataset fetched from GitHub (", $extract(..#DATASETCOMMIT, 1, 12), "): ", count, " CSV files -> ", dir, !
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

ClassMethod FetchDatasetPy(pDest As %String, pUrl As %String, pCommit As %String) As %Integer [ Language = python, Private ]
{
	import hashlib, io, os, tarfile, urllib.request
	manifest = os.path.join(os.path.dirname(os.path.normpath(pDest)), "crunchco.sha256")
	expected = {}
	with open(manifest, encoding="ascii") as f:
		for line in f:
			if line.strip():
				digest, name = line.split(None, 1)
				expected[name.strip().lstrip("*")] = digest.lower()
	os.makedirs(pDest, exist_ok=True)
	req = urllib.request.Request(pUrl, headers={"User-Agent": "sco-monday-brief/1.0"})
	with urllib.request.urlopen(req, timeout=120) as resp:
		raw = resp.read()
	prefix = f"sc-developer-contest-setup-{pCommit}/dataset/"
	written = set()
	with tarfile.open(fileobj=io.BytesIO(raw), mode="r:gz") as tf:
		for member in tf.getmembers():
			name = os.path.basename(member.name)
			if not member.isfile() or not member.name.startswith(prefix) or name not in expected:
				continue
			data = tf.extractfile(member).read()
			if hashlib.sha256(data).hexdigest() != expected[name]:
				raise RuntimeError(f"{name} does not match {manifest}")
			with open(os.path.join(pDest, name), "wb") as dst:
				dst.write(data)
			written.add(name)
	missing = sorted(set(expected) - written)
	if missing:
		raise RuntimeError(f"Missing from the download: {', '.join(missing)}")
	return len(written)
}

/// Load the CrunchCo CSVs with SCO's own loader. Skipped if products are already there.
ClassMethod LoadDataset(pDataDir As %String) As %Status
{
	set sc = $$$OK
	try {
		set dir = ##class(%File).NormalizeDirectory(pDataDir)
		if ..Count("SC_Data.Product") > 0 { write "Dataset: already loaded", ! quit }
		$$$ThrowOnError(..EnsureDataset(dir))
		$$$ThrowOnError(##class(SC.Core.Util.DataLoader).LoadData(dir))
		// LoadData does not load the BOM. DataLoader.LoadBOM expects "bom.csv" with other headers
		// (e.g. "parentitemid"), while the contest dataset ships "BOM.csv" with "Parent Item Id", "Is Alternate" YES/NO.
		// So the BOM is loaded here, mapping the contest headers onto SC.Data.BOM.
		$$$ThrowOnError(..LoadBOM(dir_"BOM.csv"))
		// LoadData reports success even when a file is missing: check what actually arrived.
		for table = "SC_Data.Product", "SC_Data.BOM", "SC_Data.ProductInventory", "SC_Data.PurchaseOrder", "SC_Data.SupplyShipment", "SC_Data.SalesOrder" {
			set n = ..Count(table)
			write "Dataset: ", table, " = ", n, !
			if n = 0 { $$$ThrowStatus($$$ERROR($$$GeneralError, "Dataset load left "_table_" empty")) }
		}
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Load the contest BOM.csv (headers: bomid, ProductId, ItemId, Parent Item Id, Quantity, Unit of Measure,
/// Is Alternate, SubstituteFor) into SC.Data.BOM. Columns are found by header name, so their order does not matter.
/// Empty optional keys become NULL (they are foreign keys in SC_Data.BOM).
ClassMethod LoadBOM(pFile As %String) As %Status
{
	set sc = $$$OK
	try {
		set file = ##class(%Stream.FileCharacter).%New()
		$$$ThrowOnError(file.LinkToFile(pFile))
		set header = $zstrip(file.ReadLine(), "<>W", $char(13))
		for i=1:1:$length(header, ",") { set col($zconvert($translate($piece(header, ",", i), " "), "L")) = i }
		for required = "bomid", "productid", "itemid", "quantity" {
			if '$data(col(required)) { $$$ThrowStatus($$$ERROR($$$GeneralError, "BOM.csv has no column "_required)) }
		}
		set n = 0
		while 'file.AtEnd {
			set line = $zstrip(file.ReadLine(), "<>W", $char(13))
			continue:line=""
			set uid = $piece(line, ",", col("bomid"))
			continue:##class(SC.Data.BOM).uidIndexExists(uid)
			set bom = ##class(SC.Data.BOM).%New()
			set bom.uid = uid
			set bom.productId = $piece(line, ",", col("productid"))
			set bom.itemId = $piece(line, ",", col("itemid"))
			set bom.quantity = +$piece(line, ",", col("quantity"))
			if $data(col("parentitemid")) { set bom.parentItemId = $piece(line, ",", col("parentitemid")) }
			if $data(col("unitofmeasure")) { set bom.unitOfMeasure = $piece(line, ",", col("unitofmeasure")) }
			if $data(col("isalternate")) { set bom.isAlternate = ($zconvert($piece(line, ",", col("isalternate")), "U") = "YES") }
			if $data(col("substitutefor")) { set bom.substituteFor = $piece(line, ",", col("substitutefor")) }
			$$$ThrowOnError(bom.%Save())
			set n = n + 1
		}
		write "Dataset: BOM rows loaded = ", n, !
	} catch ex {
		set sc = ex.AsStatus()
	}
	quit sc
}

/// Outbound HTTPS client configuration with IRIS defaults. Created by ipm.script already in the Docker image.
ClassMethod SSL() As %Status
{
	new $namespace
	set $namespace = "%SYS"
	if ##class(Security.SSLConfigs).Exists(..#SSLCONFIG) { write "SSL: ", ..#SSLCONFIG, " exists", ! quit $$$OK }
	set props("Description") = "Monday Brief outbound HTTPS"
	set sc = ##class(Security.SSLConfigs).Create(..#SSLCONFIG, .props)
	write "SSL: ", ..#SSLCONFIG, " created", !
	quit sc
}

/// Web application in the SC namespace with Analytics enabled, so IRIS BI (User Portal, Analyzer, dashboards) works.
/// Import the recorded week of weather (replay mode) for the outdoor air and every storage zone.
/// pVerbose = 0 inside a REST request (Reset demo), where a write would go into the HTTP response.
ClassMethod WeatherReplay(pFile As %String, pVerbose As %Boolean = 1) As %Status
{
	set sc = ##class(MondayBrief.Humidity).ReadReplay(pFile, .hours, .source)
	quit:'sc sc
	set sc = ##class(MondayBrief.Humidity).Import(hours, source, .count)
	write:pVerbose "Weather: ", count, " hours from ", source, !
	do:sc ##class(MondayBrief.Humidity).NoteImport("replay", "replay", source, count)
	set:sc ^MondayBrief("replayFile") = pFile
	quit sc
}

/// Where the install found the recorded week (the operation reads it again in replay mode), set by WeatherReplay.
ClassMethod ReplayPath() As %String
{
	quit $get(^MondayBrief("replayFile"))
}

/// The REST web application, dispatched by the class generated from MondayBrief.API.spec. Password login, and the
/// user needs the resource MondayBrief_API (SuperUser has it through %All). Without it any SC user could call the API,
/// the read-only BI user included.
ClassMethod ApiApp() As %Status
{
	new $namespace
	set $namespace = "%SYS"
	if '##class(Security.Resources).Exists(..#APIRESOURCE) {
		set sc = ##class(Security.Resources).Create(..#APIRESOURCE, "Monday Brief REST API: Sam's decisions", "")
		quit:'sc sc
	}
	set props("NameSpace") = "SC", props("DispatchClass") = "MondayBrief.API.disp", props("AutheEnabled") = 32
	set props("Resource") = ..#APIRESOURCE
	set props("IsNameSpaceDefault") = 0, props("Enabled") = 1, props("Description") = "Monday Brief REST API (next-expiring lot, reservations, pick list)"
	if ##class(Security.Applications).Exists(..#APIAPP) {
		set sc = ##class(Security.Applications).Modify(..#APIAPP, .props)
	} else {
		set sc = ##class(Security.Applications).Create(..#APIAPP, .props)
	}
	write "Web app: ", ..#APIAPP, " (REST)", !
	quit sc
}

ClassMethod WebApp() As %Status
{
	set dir = ##class(%File).NormalizeDirectory($system.Util.InstallDirectory()_"csp/mondaybrief")
	if '##class(%File).DirectoryExists(dir) && '##class(%File).CreateDirectoryChain(dir) {
		quit $$$ERROR($$$GeneralError, "Cannot create "_dir)
	}
	new $namespace
	set $namespace = "%SYS"
	set props("NameSpace") = "SC", props("Path") = dir, props("DeepSeeEnabled") = 1, props("CSPZENEnabled") = 1
	set props("AutheEnabled") = 32, props("IsNameSpaceDefault") = 0, props("Description") = "Monday Brief page and IRIS BI"
	if ##class(Security.Applications).Exists(..#WEBAPP) {
		set sc = ##class(Security.Applications).Modify(..#WEBAPP, .props)
	} else {
		set sc = ##class(Security.Applications).Create(..#WEBAPP, .props)
	}
	write "Web app: ", ..#WEBAPP, " (Analytics enabled)", !
	quit sc
}

/// Unit cost of each component = value / quantity of its purchase order lines (constant per component in the dataset).
/// SCO's loader leaves Product.standardCost empty; stock value and basket margin need it.
ClassMethod StandardCost() As %Status
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "UPDATE SC_Data.Product p SET standardCost = (SELECT TOP 1 l.value / l.quantity FROM SC_Data.PurchaseOrderLine l WHERE l.productId = p.uid AND l.quantity > 0) WHERE p.type = 'Part'")
	if rs.%SQLCODE < 0 { quit $$$ERROR($$$SQLCode, rs.%SQLCODE, rs.%Message) }
	set missing = ..Count("SC_Data.Product WHERE type = 'Part' AND standardCost IS NULL")
	write "Standard cost: ", rs.%ROWCOUNT, " components, ", missing, " without cost", !
	quit:missing $$$ERROR($$$GeneralError, missing_" components have no purchase order line to take the cost from")
	quit $$$OK
}

/// Build SCO's cubes. Retries on a cube lock (a task run that started before PauseTasks may still hold it).
ClassMethod BuildCubes() As %Status
{
	for attempt=1:1:6 {
		set sc = ##class(SC.Core.Tasks.BuildCubes).%New().OnTask()
		quit:sc
		quit:$system.Status.GetErrorCodes(sc)'[20005
		write "Cubes: locked, retry ", attempt, !
		hang 5
	}
	quit sc
}

/// Build our cubes (full build: cubes on custom objects do not support %SynchronizeCube).
ClassMethod BuildOwnCubes() As %Status
{
	set sc = $$$OK
	for i=1:1:$length(..#CUBES, ",") {
		set cube = $piece(..#CUBES, ",", i)
		set sc = ##class(%DeepSee.Utils).%BuildCube(cube, 0, 0)
		quit:'sc
		write "Cube ", cube, ": ", ##class(%DeepSee.Utils).%GetCubeFactCount(cube), " facts", !
	}
	quit sc
}

ClassMethod Production() As %Status
{
	set sc = ##class(MondayBrief.Setup.Production).AddItem(..#WORKFLOWROLE, "EnsLib.Workflow.Operation")
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem(..#SHORTAGEANALYSIS, "MondayBrief.BP.ComponentShortageAnalysis")
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem(..#SAMCALLACTION, "MondayBrief.SAM.CallAction")
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem(..#LOTRISKANALYSIS, "MondayBrief.BP.LotAtRiskAnalysis")
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem(..#DOCKANALYSIS, "MondayBrief.BP.DockCheckInAnalysis")
	set portal("Adapter:HTTPServer") = "localhost", portal("Adapter:HTTPPort") = ..#MOCKPORTALPORT, portal("Adapter:URL") = "/reminders"
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem(..#PORTAL, "MondayBrief.Supplier.PortalOperation", 1, 1, .portal)
	set mock("Adapter:Port") = ..#MOCKPORTALPORT
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem(..#MOCKPORTAL, "MondayBrief.Supplier.MockPortal", 1, 1, .mock)
	set engine("Adapter:CallInterval") = 5
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem(..#RISKSERVICE, "MondayBrief.Risk.Service", 1, 1, .engine)
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem(..#HUMIDITYANALYSIS, "MondayBrief.BP.HumidityAnalysis")
	set weather("Host:ReplayFile") = ..ReplayPath()
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem(..#WEATHEROPERATION, "MondayBrief.Weather.OpenMeteoOperation", 1, 1, .weather)
	set service("Host:Mode") = "replay", service("Adapter:CallInterval") = 3600
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem(..#WEATHERSERVICE, "MondayBrief.Weather.Service", 1, 1, .service)
	write:sc "Production: 11 Monday Brief hosts", !
	// SCO's issue analysis queue polls every 30 s and hands over a few issues per poll: at 2 s, the issues of a fresh
	// container reach Sam in about 30 s instead of minutes (measured 28/11).
	set queue("Adapter:CallInterval") = 2
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem("Queue Issue Analysis", "SC.Core.BP.Service.QueueIssueAnalysis", 1, 1, .queue)
	// Same for the Scenario Analysis queue (30 s by default): the shortage issue waited 30 s for its scenario run.
	set:sc sc = ##class(MondayBrief.Setup.Production).AddItem("Queue Scenario Analysis", "SC.Core.BP.Service.QueueScenarioAnalysis", 1, 1, .queue)
	write:sc "Production: issue and scenario analysis queues every 2 s", !
	quit sc
}

/// Workflow role for Sam. In the demo image SuperUser plays Sam. Idempotent.
ClassMethod Workflow() As %Status
{
	if '##class(EnsLib.Workflow.RoleDefinition).%ExistsId(..#WORKFLOWROLE) {
		$$$QuitOnError(##class(EnsLib.Workflow.RoleDefinition).CreateRole(..#WORKFLOWROLE))
	}
	if '##class(EnsLib.Workflow.UserDefinition).%ExistsId("SuperUser") {
		$$$QuitOnError(##class(EnsLib.Workflow.UserDefinition).CreateUser("SuperUser", "Sam (SuperUser)"))
	}
	if '##class(EnsLib.Workflow.RoleMembership).%ExistsId(..#WORKFLOWROLE_"||SuperUser") {
		$$$QuitOnError(##class(EnsLib.Workflow.RoleDefinition).AddUserToRole(..#WORKFLOWROLE, "SuperUser"))
	}
	quit $$$OK
}

ClassMethod Count(pTable As %String) As %Integer [ Private ]
{
	set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM "_pTable)
	quit:rs.%SQLCODE<0 0
	do rs.%Next()
	quit rs.n
}

}
