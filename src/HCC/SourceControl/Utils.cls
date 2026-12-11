Include HCC.SourceControl.Errors

/// The shared GitLab/local-state engine of HCC.SourceControl.
/// <p>Every member is a <b>Private ClassMethod</b>: there is no instance state. <class>HCC.SourceControl.Hooks</class>
/// and <class>HCC.SourceControl.UI</class> list this class as a secondary superclass and call its members as
/// <code>..Name()</code>; nothing outside that hierarchy can.</p>
/// <p>GitLab is the single source of truth. There is no local working copy: every save is a direct call to the
/// GitLab REST API (v4), and the namespace keeps only a small amount of bookkeeping in
/// <code>^IRIS.HCC.SourceControl</code> (see the README for every node).</p>
Class HCC.SourceControl.Utils [ Abstract, Hidden ]
{

/// Message Dictionary domain of all user-visible text.
Parameter DOMAIN = "HCCSourceControl";

/// The six settings. See <method>RequiredSetting</method>.
Parameter SETTINGS = "GitLabBaseURL,GitLabProjectID,SSLConfiguration,WalletCollection,DefaultBranch,LocalHistoryLimit";

/// Seconds to wait for one GitLab call.
Parameter HTTPTIMEOUT = 30;

// ---------------------------------------------------------------------------------------------
// Settings and access
// ---------------------------------------------------------------------------------------------

/// Returns one of the six settings in <var>value</var>. A per-namespace value in
/// <code>^SYS("HCCSourceControl", name)</code> wins over the shared one in
/// <code>^%SYS("HCCSourceControl", name)</code>. There are no built-in defaults: when neither is set the
/// caller gets the "Contact your administrator" error rather than a guess. An empty string that was
/// set on purpose (for example <code>SSLConfiguration</code>) is a value.
ClassMethod RequiredSetting(name As %String, Output value As %String) As %Status [ Private ]
{
    Set value = ""
    If $Data(^SYS("HCCSourceControl", name))#2 {
        Set value = ^SYS("HCCSourceControl", name)
        Return $$$OK
    }
    If $Data(^%SYS("HCCSourceControl", name))#2 {
        Set value = ^%SYS("HCCSourceControl", name)
        Return $$$OK
    }
    Return $$$ERROR($$$HCCSourceControlNotConfigured, name)
}

/// The username this namespace is locked to, or "" when no one is assigned.
ClassMethod Owner() As %String [ Private ]
{
    Return $Get(^%SYS("HCCSourceControl", $Namespace))
}

/// One developer per namespace: every mutating operation calls this first. It fails for anyone but the
/// assigned owner, and for everyone while no owner is assigned.
ClassMethod CheckOwner() As %Status [ Private ]
{
    Set owner = ..Owner()
    If owner = "" Return $$$ERROR($$$HCCSourceControlNoOwner, $Namespace)
    If $ZConvert(owner, "L") '= $ZConvert($Username, "L") Return $$$ERROR($$$HCCSourceControlNotOwner, $Namespace, owner)
    Return $$$OK
}

/// The branch that means "no task in progress".
ClassMethod DefaultBranch(Output branch As %String) As %Status [ Private ]
{
    Return ..RequiredSetting("DefaultBranch", .branch)
}

/// The task in progress (its branch name), or "" for general work.
ClassMethod CurrentTask() As %String [ Private ]
{
    Return $Get(^IRIS.HCC.SourceControl("Task"))
}

/// The branch local work belongs to: the current task's, or the default branch.
ClassMethod CurrentBranch(Output branch As %String) As %Status [ Private ]
{
    Set branch = ..CurrentTask()
    If branch '= "" Return $$$OK
    Return ..DefaultBranch(.branch)
}

/// The text of a %Status for showing to the user, without the "ERROR #nnn:" prefix.
ClassMethod Friendly(sc As %Status) As %String [ Private ]
{
    Set text = $System.Status.GetErrorText(sc)
    If $Extract(text, 1, 6) = "ERROR " Set text = $ZStrip($Piece(text, ": ", 2, *), "<W")
    Return text
}

/// Now, in <code>$ZDateTime</code> format 3.
ClassMethod Now() As %String [ Private ]
{
    Return $ZDateTime($Horolog, 3)
}

// ---------------------------------------------------------------------------------------------
// Names, paths and task titles
// ---------------------------------------------------------------------------------------------

/// Internal names are kept with an uppercase extension, the internal name's own convention.
ClassMethod NormalizeName(name As %String) As %String [ Private ]
{
    If $Length(name, ".") < 2 Return name
    Return $Piece(name, ".", 1, *-1)_"."_$ZConvert($Piece(name, ".", *), "U")
}

/// Whether an item belongs in source control: user documents only, not system (%) items, not this
/// tool itself, and not projects or generated intermediate code.
ClassMethod IsTrackable(name As %String) As %Boolean [ Private ]
{
    If (name = "") || ($Length(name, ".") < 2) Return 0
    If $Extract(name) = "%" Return 0
    If $Extract(name, 1, 18) = "HCC.SourceControl." Return 0
    Set ext = $ZConvert($Piece(name, ".", *), "U")
    If (ext = "PRJ") || (ext = "PKG") || (ext = "OBJ") || (ext = "INT") Return 0
    Return 1
}

/// Computes a GitLab path from the internal name alone: the last "."-segment is the extension, the one
/// before it the base name, everything earlier becomes nested directories under <code>src/</code>.
/// <example>HCC.SourceControl.Hooks.CLS -> src/HCC/SourceControl/Hooks.cls</example>
ClassMethod PathForInternalName(name As %String) As %String [ Private ]
{
    Set n = $Length(name, ".")
    Set ext = $ZConvert($Piece(name, ".", n), "L")
    Set base = $Piece(name, ".", n - 1)
    Set package = $Piece(name, ".", 1, n - 2)
    Return "src/"_$Select(package '= "": $Translate(package, ".", "/")_"/", 1: "")_base_"."_ext
}

/// The inverse of <method>PathForInternalName</method>, used to pick up files that reached GitLab some
/// other way. A path not under <code>src/</code> (a README, a CI file...) maps to "". The extension is
/// always normalized to uppercase, so this is lossy about the file's real extension case.
ClassMethod InternalNameForPath(path As %String) As %String [ Private ]
{
    If $Extract(path, 1, 4) '= "src/" Return ""
    Set rest = $Extract(path, 5, *)
    Set file = $Piece(rest, "/", *)
    If ($Length(file, ".") < 2) || ($Piece(file, ".", 1) = "") Return ""
    Set dirs = $Piece(rest, "/", 1, *-1)
    Set base = $Piece(file, ".", 1, *-1)
    If base [ "." Return ""
    Set name = $Select(dirs '= "": $Translate(dirs, "/", ".")_".", 1: "")_base_"."_$ZConvert($Piece(file, ".", *), "U")
    Return name
}

/// The item's real, established GitLab path when it is known, otherwise a newly computed one.
ClassMethod GitLabPath(name As %String) As %String [ Private ]
{
    Set path = $Get(^IRIS.HCC.SourceControl("Item", name, "Path"))
    If path '= "" Return path
    Return ..PathForInternalName(name)
}

/// Builds <var>byPath</var>(path) = internal name for every item whose GitLab path is known.
ClassMethod PathIndex(Output byPath) [ Private ]
{
    Kill byPath
    Set name = ""
    For {
        Set name = $Order(^IRIS.HCC.SourceControl("Item", name))
        Quit:name=""
        Set path = $Get(^IRIS.HCC.SourceControl("Item", name, "Path"))
        If path '= "" Set byPath(path) = name
    }
}

/// The branch name for a task title the user typed: letters, digits, "_" and "." kept, every run of
/// anything else becomes one "-". Returns "" when nothing usable is left.
ClassMethod BranchForTitle(title As %String) As %String [ Private ]
{
    Set out = "", gap = 0
    For i = 1:1:$Length(title) {
        Set c = $Extract(title, i)
        If (($Ascii(c) < 128) && (c?1AN)) || (c = "_") || (c = ".") {
            If gap && (out '= "") Set out = out_"-"
            Set out = out_c, gap = 0
        } Else {
            Set gap = 1
        }
    }
    Set out = $ZStrip(out, "<>", ".")
    Return $Extract(out, 1, 100)
}

/// The title shown for a task branch.
ClassMethod TaskTitle(branch As %String) As %String [ Private ]
{
    Return $Translate(branch, "-", " ")
}

/// Percent-encodes one URL path segment or query value (UTF-8), "/" included.
ClassMethod EncodePart(s As %String) As %String [ Private ]
{
    Set u = $ZConvert(s, "O", "UTF8"), out = ""
    For i = 1:1:$Length(u) {
        Set c = $Extract(u, i)
        If (($Ascii(c) < 128) && (c?1AN)) || ("-._~" [ c) {
            Set out = out_c
        } Else {
            Set out = out_"%"_$Extract("0"_$ZHex($Ascii(c)), *-1, *)
        }
    }
    Return out
}

// ---------------------------------------------------------------------------------------------
// Local item state
// ---------------------------------------------------------------------------------------------

/// Whether the item has local changes not yet pushed (an edit or a deletion).
ClassMethod IsDirty(name As %String) As %Boolean [ Private ]
{
    Return ''$Get(^IRIS.HCC.SourceControl("Item", name, "Dirty")) || ''$Get(^IRIS.HCC.SourceControl("Item", name, "Deleted"))
}

/// Fills <var>list</var>(name) = "" for every item with unsaved changes; returns how many.
ClassMethod DirtyList(Output list) As %Integer [ Private ]
{
    Kill list
    Set name = "", count = 0
    For {
        Set name = $Order(^IRIS.HCC.SourceControl("Item", name))
        Quit:name=""
        If ..IsDirty(name) Set list(name) = "", count = count + 1
    }
    Return count
}

/// Whether there is anything unsaved at all.
ClassMethod AnyDirty() As %Boolean [ Private ]
{
    Return ..DirtyList() > 0
}

/// Whether a write is GitLab-driven (Get Changes, Undo, Switch Task, accepting "theirs"...).
ClassMethod Suppressed() As %Boolean [ Private ]
{
    Return ''$Get(^IRIS.HCC.SourceControl("SuppressDirty"))
}

/// Records a real edit: the item is now dirty, and a snapshot of it is kept in its local history.
ClassMethod MarkEdited(name As %String) As %Status [ Private ]
{
    Set ^IRIS.HCC.SourceControl("Item", name, "Dirty") = 1
    Kill ^IRIS.HCC.SourceControl("Item", name, "Deleted")
    Set sc = ..GetDocText(name, .text)
    If $$$ISERR(sc) Return $$$OK
    Return ..Snapshot(name, text)
}

/// Records a local deletion. An item never pushed is simply forgotten.
ClassMethod MarkDeleted(name As %String) [ Private ]
{
    If $Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab")) {
        Set ^IRIS.HCC.SourceControl("Item", name, "Deleted") = 1
        Kill ^IRIS.HCC.SourceControl("Item", name, "Dirty")
    } Else {
        Kill ^IRIS.HCC.SourceControl("Item", name)
        Kill ^IRIS.HCC.SourceControl("History", name)
    }
}

/// The item now matches GitLab at <var>commit</var>: clean, linked to <var>path</var>, history dropped.
/// Also keeps a fingerprint of its text, so <method>ScanOutside</method> can tell a real change made
/// outside the editors from a mere rewrite or recompile.
ClassMethod MarkSynced(name As %String, path As %String, commit As %String) [ Private ]
{
    Set ^IRIS.HCC.SourceControl("Item", name, "OnGitLab") = 1
    Set ^IRIS.HCC.SourceControl("Item", name, "Path") = path
    Set ^IRIS.HCC.SourceControl("Item", name, "LastCommit") = commit
    Set ^IRIS.HCC.SourceControl("Item", name, "Hash") = ..Fingerprint(name)
    Kill ^IRIS.HCC.SourceControl("Item", name, "Dirty")
    Kill ^IRIS.HCC.SourceControl("Item", name, "Deleted")
    Kill ^IRIS.HCC.SourceControl("History", name)
    Kill ^IRIS.HCC.SourceControl("Conflict", name)
}

/// Forgets an item entirely (it no longer exists anywhere that matters).
ClassMethod Forget(name As %String) [ Private ]
{
    Kill ^IRIS.HCC.SourceControl("Item", name)
    Kill ^IRIS.HCC.SourceControl("History", name)
    Kill ^IRIS.HCC.SourceControl("Conflict", name)
}

/// Keeps a compressed snapshot of <var>text</var> as the item's newest local version, dropping the
/// oldest beyond <code>LocalHistoryLimit</code>. Snapshots only live between syncs.
ClassMethod Snapshot(name As %String, text As %String) As %Status [ Private ]
{
    Set sc = ..RequiredSetting("LocalHistoryLimit", .limit)
    If $$$ISERR(sc) Return sc
    Set limit = +limit
    Set next = +$Get(^IRIS.HCC.SourceControl("History", name, "Next"), 1)
    Set first = +$Get(^IRIS.HCC.SourceControl("History", name, "First"), 1)
    If next > first {
        Set last = $Get(^IRIS.HCC.SourceControl("History", name, next - 1, "Content"))
        If (last '= "") && ($System.Util.Decompress(last) = text) Return $$$OK
    }
    Set ^IRIS.HCC.SourceControl("History", name, next, "Content") = $System.Util.Compress(text)
    Set ^IRIS.HCC.SourceControl("History", name, next, "When") = ..Now()
    Set ^IRIS.HCC.SourceControl("History", name, "Next") = next + 1
    Set ^IRIS.HCC.SourceControl("History", name, "First") = first
    If limit > 0 {
        While (next + 1 - first) > limit {
            Kill ^IRIS.HCC.SourceControl("History", name, first)
            Set first = first + 1
        }
        Set ^IRIS.HCC.SourceControl("History", name, "First") = first
    }
    Return $$$OK
}

/// Whether the item has any local history.
ClassMethod HasHistory(name As %String) As %Boolean [ Private ]
{
    Return $Get(^IRIS.HCC.SourceControl("History", name, "Next"), 1) > $Get(^IRIS.HCC.SourceControl("History", name, "First"), 1)
}

/// A fingerprint of the document's current text, or "" when it cannot be read.
ClassMethod Fingerprint(name As %String) As %String [ Private ]
{
    If $$$ISERR(..GetDocText(name, .text)) Return ""
    Return $System.Encryption.Base64Encode($System.Encryption.SHA1Hash($ZConvert(text, "O", "UTF8")))
}

/// The document types <method>ScanOutside</method> looks at: classes (productions, transformations,
/// business processes and rules are classes), routines, include files, lookup tables and HL7/X12 schemas.
Parameter SCANTYPES = "cls,mac,inc,lut,hl7,x12";

/// Picks up changes made outside the editors -- by an AI agent such as the Agentic Integration Builder,
/// a terminal script, a package install -- which never pass through the save hooks.
/// <p>The first scan only records a baseline: what already exists when source control is switched on is
/// left alone. After that, every document created or changed (its text, not just its time stamp) since
/// the previous scan becomes an unsaved change, and a document on GitLab that disappeared becomes an
/// unsaved deletion. Writes this tool makes itself (Get Changes, Undo...) are not counted: their text
/// matches the fingerprint kept by <method>MarkSynced</method>. Runs at most every few seconds unless
/// <var>force</var> is set.</p>
ClassMethod ScanOutside(force As %Boolean = 0) [ Private ]
{
    Set now = $ZDateTime($Horolog, 3), tick = $ZTimeStamp
    Set tick = ($Piece(tick, ",") * 86400) + $Piece(tick, ",", 2)
    If 'force && ((tick - $Get(^IRIS.HCC.SourceControl("Scan", "Tick"), 0)) < 5) Return
    Set ^IRIS.HCC.SourceControl("Scan", "Tick") = tick
    Set baseline = '$Data(^IRIS.HCC.SourceControl("Scan", "Since"))
    Set last = $Get(^IRIS.HCC.SourceControl("Scan", "Last"), now)
    Set rs = ##class(%ResultSet).%New("%Library.RoutineMgr:StudioOpenDialog")
    For t = 1:1:$Length(..#SCANTYPES, ",") {
        ; Spec, Dir, OrderBy, SystemFiles, Flat, NotStudio, ShowGenerated, Filter, RoundTime, Mapped
        Continue:'rs.Execute("*."_$Piece(..#SCANTYPES, ",", t), 1, 1, 0, 1, 0, 0, "", 0, 0)
        While rs.Next() {
            Set name = ..NormalizeName(rs.Get("Name"))
            Continue:'..IsTrackable(name)
            Set seen(name) = "", date = rs.Get("Date")
            If baseline {
                Set ^IRIS.HCC.SourceControl("Scan", "Known", name) = ""
                Continue
            }
            If $Data(^IRIS.HCC.SourceControl("Item", name)) {
                Continue:..IsDirty(name)
                Continue:'$Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab"))
                ; unchanged since the previous scan: nothing to compare
                Continue:((date '= "") && (last ] date))
                Set hash = ..Fingerprint(name)
                Continue:((hash '= "") && (hash = $Get(^IRIS.HCC.SourceControl("Item", name, "Hash"))))
                Do ..MarkEdited(name)
            } Else {
                ; there before source control was switched on, and not touched since
                Continue:($Data(^IRIS.HCC.SourceControl("Scan", "Known", name)) && ((date = "") || ($Get(^IRIS.HCC.SourceControl("Scan", "Since")) ] date)))
                Do ..MarkEdited(name)
            }
        }
    }
    If baseline {
        Set ^IRIS.HCC.SourceControl("Scan", "Since") = now
    } Else {
        ; deleted outside the editors: a document of a scanned type that is on GitLab but gone here
        Set name = ""
        For {
            Set name = $Order(^IRIS.HCC.SourceControl("Item", name))
            Quit:name=""
            Continue:$Data(seen(name))
            Continue:'$Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab"))
            Continue:$Get(^IRIS.HCC.SourceControl("Item", name, "Deleted"))
            Continue:(("," _ ..#SCANTYPES _ ",") '[ ("," _ $ZConvert($Piece(name, ".", *), "L") _ ","))
            Continue:##class(%Library.RoutineMgr).Exists(name)
            Do ..MarkDeleted(name)
        }
    }
    Set ^IRIS.HCC.SourceControl("Scan", "Last") = now
}

/// Number of items waiting in conflict resolution.
ClassMethod ConflictCount() As %Integer [ Private ]
{
    Set name = "", count = 0
    For {
        Set name = $Order(^IRIS.HCC.SourceControl("Conflict", name))
        Quit:name=""
        Set count = count + 1
    }
    Return count
}

// ---------------------------------------------------------------------------------------------
// Documents in this namespace
// ---------------------------------------------------------------------------------------------

/// Removes carriage returns and trailing line feeds, so local and GitLab text compare equal.
ClassMethod NormalizeText(text As %String) As %String [ Private ]
{
    Set text = $Translate(text, $Char(13))
    Return $ZStrip(text, ">", $Char(10))
}

/// The document's source text (classes as UDL), lines joined with LF.
ClassMethod GetDocText(name As %String, Output text As %String) As %Status [ Private ]
{
    Set text = ""
    Kill lines
    Set sc = ##class(%Atelier.v1.Utils.TextServices).GetTextAsArray(name, 0, .lines)
    If $$$ISERR(sc) Return sc
    For i = 1:1:+$Get(lines(0)) {
        Set text = text_$Select(i > 1: $Char(10), 1: "")_$Get(lines(i))
    }
    Set text = ..NormalizeText(text)
    Return $$$OK
}

/// Replaces (or creates) the document with <var>text</var>. Callers that write GitLab's content set
/// SuppressDirty around this; see <method>WriteFromGitLab</method>.
ClassMethod SetDocText(name As %String, text As %String) As %Status [ Private ]
{
    Kill lines
    Set text = ..NormalizeText(text)
    Set n = $Length(text, $Char(10))
    For i = 1:1:n Set lines(i) = $Piece(text, $Char(10), i)
    Set lines(0) = n
    Set ext = $Piece(name, ".", *)
    Set category = $Case(ext, "CLS": "CLS", "MAC": "RTN", "INC": "RTN", "INT": "RTN", "BAS": "RTN", "MVB": "RTN", "MVI": "RTN", : "OTH")
    Set sc = ##class(%Atelier.v1.Utils.TextServices).SetTextFromArray(.lines, 0, name, category)
    If $$$ISERR(sc) Return $$$ERROR($$$HCCSourceControlWriteFailed, name, $System.Status.GetErrorText(sc))
    Return $$$OK
}

/// Deletes a document from the namespace (no error when it is already gone).
ClassMethod RemoveDoc(name As %String) As %Status [ Private ]
{
    If '##class(%RoutineMgr).Exists(name) Return $$$OK
    If $Piece(name, ".", *) = "CLS" {
        Set sc = $System.OBJ.Delete($Piece(name, ".", 1, *-1), "-d")
    } Else {
        Set sc = ##class(%RoutineMgr).Delete(name)
    }
    Return sc
}

/// Writes GitLab's content into the namespace without it counting as an edit, deletes what GitLab
/// deleted, then compiles what changed in one pass. <var>write</var>(name) = text, <var>remove</var>(name) = "".
/// Compile problems are reported in <var>compileErrors</var> but do not undo the write: the source now
/// matches GitLab, which is the point.
ClassMethod WriteFromGitLab(ByRef write, ByRef remove, Output compileErrors As %String) As %Status [ Private ]
{
    Set sc = $$$OK, compileErrors = ""
    Set ^IRIS.HCC.SourceControl("SuppressDirty") = 1
    Try {
        Set list = ""
        Set name = ""
        For {
            Set name = $Order(write(name))
            Quit:name=""
            Set sc = ..SetDocText(name, write(name))
            Quit:$$$ISERR(sc)
            Set list = list_$Select(list '= "": ",", 1: "")_name
        }
        Quit:$$$ISERR(sc)
        Set name = ""
        For {
            Set name = $Order(remove(name))
            Quit:name=""
            Set sc = ..RemoveDoc(name)
            Quit:$$$ISERR(sc)
        }
        Quit:$$$ISERR(sc)
        If list '= "" {
            Set csc = $System.OBJ.CompileList(list, "ck-d", .errorlog)
            If $$$ISERR(csc) Set compileErrors = $System.Status.GetErrorText(csc)
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Kill ^IRIS.HCC.SourceControl("SuppressDirty")
    Return sc
}

// ---------------------------------------------------------------------------------------------
// GitLab REST
// ---------------------------------------------------------------------------------------------

/// One call to the GitLab project API. <var>path</var> is relative to <code>/api/v4/projects/:id</code>.
/// <var>body</var> is a %DynamicObject sent as JSON. On success <var>result</var> is the parsed JSON
/// (or the raw text when <var>raw</var> is 1) and <var>response</var> the %Net.HttpResponse.
/// A 404 is returned as success with <var>code</var> = 404 when <var>allow404</var> is 1.
ClassMethod GitLab(method As %String, path As %String, query As %String = "", body As %DynamicObject = "", Output result, Output code As %Integer, raw As %Boolean = 0, allow404 As %Boolean = 0, Output response As %Net.HttpResponse) As %Status [ Private ]
{
    Set sc = $$$OK, result = "", code = 0, response = ""
    Try {
        For setting = "GitLabBaseURL", "GitLabProjectID", "SSLConfiguration", "WalletCollection" {
            Set sc = ..RequiredSetting(setting, .value)
            Quit:$$$ISERR(sc)
            Set cfg(setting) = value
        }
        Quit:$$$ISERR(sc)
        Set request = ##class(%Net.HttpRequest).%New()
        Set request.Server = $Piece(cfg("GitLabBaseURL"), ":", 1)
        Set request.Port = $Select($Piece(cfg("GitLabBaseURL"), ":", 2) '= "": +$Piece(cfg("GitLabBaseURL"), ":", 2), 1: 443)
        Set request.Https = 1
        If cfg("SSLConfiguration") '= "" Set request.SSLConfiguration = cfg("SSLConfiguration")
        Set request.Timeout = ..#HTTPTIMEOUT
        Set request.ReadRawMode = 1
        Set sc = request.UseSecret(cfg("WalletCollection")_"."_$Namespace, "header", "PRIVATE-TOKEN", "token")
        If $$$ISERR(sc) {
            Set sc = $$$ERROR($$$HCCSourceControlNotConfigured, cfg("WalletCollection")_"."_$Namespace)
            Quit
        }
        If $IsObject(body) {
            Set request.ContentType = "application/json; charset=utf-8"
            Do request.EntityBody.Write($ZConvert(body.%ToJSON(), "O", "UTF8"))
        }
        Set url = "/api/v4/projects/"_cfg("GitLabProjectID")_path_$Select(query '= "": "?"_query, 1: "")
        Set ssc = request.Send(method, url)
        If $$$ISERR(ssc) {
            Set sc = $$$ERROR($$$HCCSourceControlUnreachable, $System.Status.GetErrorText(ssc))
            Quit
        }
        Set response = request.HttpResponse
        Set code = response.StatusCode
        Set data = ""
        If $IsObject(response.Data) {
            Do response.Data.Rewind()
            While 'response.Data.AtEnd { Set data = data_response.Data.Read(32000) }
        } Else {
            Set data = response.Data
        }
        Set data = $ZConvert(data, "I", "UTF8")
        If (code = 404) && allow404 Quit
        If raw && (code < 300) {
            Set result = data
            Quit
        }
        If ($ZStrip(data, "<>W") '= "") && ("{[" [ $Extract($ZStrip(data, "<W"))) {
            Set result = ##class(%DynamicAbstractObject).%FromJSON(data)
        } Else {
            Set result = data
        }
        If code >= 300 {
            Set message = data
            If $IsObject(result) && result.%IsA("%DynamicObject") {
                If result.%IsDefined("message") {
                    Set message = result.message
                    If $IsObject(message) Set message = message.%ToJSON()
                } ElseIf result.%IsDefined("error") {
                    Set message = result.error
                }
            }
            Set sc = $$$ERROR($$$HCCSourceControlRefused, code, $Extract(message, 1, 500))
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Return sc
}

/// GETs every page of a list endpoint into <var>list</var> (a %DynamicArray).
/// A 404 (for example a folder that does not exist yet) gives an empty list.
ClassMethod GitLabList(path As %String, query As %String = "", Output list As %DynamicArray, maxPages As %Integer = 50) As %Status [ Private ]
{
    Set list = [], sc = $$$OK, page = 1
    While page && (page <= maxPages) {
        Set q = query_$Select(query '= "": "&", 1: "")_"per_page=100&page="_page
        Set sc = ..GitLab("GET", path, q, , .result, .code, 0, 1, .response)
        Quit:$$$ISERR(sc)
        Quit:code=404
        If $IsObject(result) && result.%IsA("%DynamicArray") {
            Set iter = result.%GetIterator()
            While iter.%GetNext(, .item) { Do list.%Push(item) }
        }
        Set page = +response.GetHeader("X-NEXT-PAGE")
    }
    Return sc
}

/// The head commit of <var>branch</var>; <var>exists</var> is 0 when GitLab has no such branch.
ClassMethod BranchHead(branch As %String, Output head As %String, Output exists As %Boolean) As %Status [ Private ]
{
    Set head = "", exists = 0
    Set sc = ..GitLab("GET", "/repository/branches/"_..EncodePart(branch), , , .result, .code, 0, 1)
    If $$$ISERR(sc) || (code = 404) Return sc
    Set exists = 1, head = result.commit.id
    Return $$$OK
}

/// Creates <var>branch</var> at <var>ref</var> (a branch or commit); returns its head commit.
ClassMethod CreateBranch(branch As %String, ref As %String, Output commit As %String) As %Status [ Private ]
{
    Set commit = ""
    Set sc = ..GitLab("POST", "/repository/branches", "branch="_..EncodePart(branch)_"&ref="_..EncodePart(ref), , .result)
    If $$$ISERR(sc) Return sc
    Set commit = result.commit.id
    Return $$$OK
}

/// Deletes a branch; a branch that is already gone is fine.
ClassMethod DeleteBranch(branch As %String) As %Status [ Private ]
{
    Return ..GitLab("DELETE", "/repository/branches/"_..EncodePart(branch), , , , , 0, 1)
}

/// The file's text and the last commit that touched it, as of <var>ref</var>.
ClassMethod FileAt(path As %String, ref As %String, Output text As %String, Output lastCommit As %String, Output exists As %Boolean) As %Status [ Private ]
{
    Set text = "", lastCommit = "", exists = 0
    Set sc = ..GitLab("GET", "/repository/files/"_..EncodePart(path), "ref="_..EncodePart(ref), , .result, .code, 0, 1)
    If $$$ISERR(sc) || (code = 404) Return sc
    Set exists = 1, lastCommit = result."last_commit_id"
    Set text = ..NormalizeText($ZConvert($System.Encryption.Base64Decode(result.content), "I", "UTF8"))
    Return $$$OK
}

/// Only the last commit that touched the file as of <var>ref</var> (a HEAD request, no content).
ClassMethod FileLastCommit(path As %String, ref As %String, Output lastCommit As %String, Output exists As %Boolean) As %Status [ Private ]
{
    Set lastCommit = "", exists = 0
    Set sc = ..GitLab("HEAD", "/repository/files/"_..EncodePart(path), "ref="_..EncodePart(ref), , , .code, 1, 1, .response)
    If $$$ISERR(sc) || (code = 404) Return sc
    Set exists = 1, lastCommit = response.GetHeader("X-GITLAB-LAST-COMMIT-ID")
    Return $$$OK
}

/// Every branch name in the project.
ClassMethod ListBranches(Output names As %DynamicArray) As %Status [ Private ]
{
    Set names = []
    Set sc = ..GitLabList("/repository/branches", "", .list)
    If $$$ISERR(sc) Return sc
    Set iter = list.%GetIterator()
    While iter.%GetNext(, .b) { Do names.%Push(b.name) }
    Return $$$OK
}

/// <var>byBranch</var>(source branch) = the open merge request (%DynamicObject) for it.
ClassMethod OpenMergeRequests(Output byBranch) As %Status [ Private ]
{
    Kill byBranch
    Set sc = ..GitLabList("/merge_requests", "state=opened", .list)
    If $$$ISERR(sc) Return sc
    Set iter = list.%GetIterator()
    While iter.%GetNext(, .mr) { Set byBranch(mr."source_branch") = mr }
    Return $$$OK
}

/// The open merge request of <var>branch</var>, or "" when there is none.
ClassMethod FindMergeRequest(branch As %String, Output mr) As %Status [ Private ]
{
    Set mr = ""
    Set sc = ..GitLab("GET", "/merge_requests", "state=opened&source_branch="_..EncodePart(branch), , .list)
    If $$$ISERR(sc) Return sc
    If $IsObject(list) && (list.%Size() > 0) Set mr = list.%Get(0)
    Return $$$OK
}

/// What a task's review state means to a non-technical user.
ClassMethod ReviewStatus(mr) As %String [ Private ]
{
    If '$IsObject(mr) Return "in progress"
    Set status = mr."detailed_merge_status"
    If mr."has_conflicts" || (mr."blocking_discussions_resolved" = 0) Return "needs your attention"
    If $ListFind($ListBuild("conflict", "discussions_not_resolved", "need_rebase", "requested_changes", "ci_must_pass", "jira_association_missing"), status) Return "needs your attention"
    Return "ready for review"
}

/// Every open task across the project: [{branch, title, status, current, url}], sorted by title.
ClassMethod TaskList(Output tasks As %DynamicArray) As %Status [ Private ]
{
    Set tasks = []
    Set sc = ..DefaultBranch(.default)
    If $$$ISERR(sc) Return sc
    Set sc = ..ListBranches(.names)
    If $$$ISERR(sc) Return sc
    Set sc = ..OpenMergeRequests(.mrs)
    If $$$ISERR(sc) Return sc
    Set current = ..CurrentTask()
    Kill sorted
    Set iter = names.%GetIterator()
    While iter.%GetNext(, .branch) {
        Continue:branch=default
        Set mr = $Get(mrs(branch))
        Set task = {"branch": (branch), "title": (..TaskTitle(branch)), "status": (..ReviewStatus(mr)), "current": (branch = current)}
        If $IsObject(mr) Set task.url = mr."web_url", task.iid = mr.iid
        Set sorted($ZConvert(task.title, "U"), branch) = task
    }
    Set t = ""
    For {
        Set t = $Order(sorted(t))
        Quit:t=""
        Set b = ""
        For {
            Set b = $Order(sorted(t, b), 1, task)
            Quit:b=""
            Do tasks.%Push(task)
        }
    }
    Return $$$OK
}

// ---------------------------------------------------------------------------------------------
// Getting changes
// ---------------------------------------------------------------------------------------------

/// Brings local items from what GitLab had at <var>fromHead</var> to what it has at <var>toHead</var> on
/// <var>branch</var>. With <var>fromHead</var> = "" every file under <code>src/</code> is checked (and
/// anything there not tracked yet is imported). An item with unsaved changes that GitLab also changed
/// (or deleted) becomes a conflict instead of being overwritten, unless <var>force</var> is 1, in which
/// case GitLab wins. Sets <code>TaskHead(branch)</code> = <var>toHead</var>.
/// <var>summary</var>("Changed"), <var>summary</var>("Conflicts"), <var>summary</var>("Names", name), <var>summary</var>("CompileErrors").
ClassMethod Sync(branch As %String, fromHead As %String, toHead As %String, force As %Boolean, ByRef summary) As %Status [ Private ]
{
    Set sc = $$$OK
    Set summary("Changed") = +$Get(summary("Changed"))
    Try {
        If (fromHead '= "") && (fromHead = toHead) {
            Set ^IRIS.HCC.SourceControl("TaskHead", branch) = toHead
            Quit
        }
        Do ..PathIndex(.byPath)
        Kill changed, removed
        If fromHead '= "" {
            Set sc = ..GitLab("GET", "/repository/compare", "from="_..EncodePart(fromHead)_"&to="_..EncodePart(toHead)_"&straight=true", , .compare)
            Quit:$$$ISERR(sc)
            Set iter = compare.diffs.%GetIterator()
            While iter.%GetNext(, .d) {
                If d."deleted_file" {
                    Set removed(d."old_path") = ""
                } Else {
                    Set changed(d."new_path") = ""
                    If d."renamed_file" Set removed(d."old_path") = ""
                }
            }
        } Else {
            Set sc = ..GitLabList("/repository/tree", "ref="_..EncodePart(toHead)_"&path=src&recursive=true", .tree, 200)
            Quit:$$$ISERR(sc)
            Set iter = tree.%GetIterator()
            While iter.%GetNext(, .entry) {
                If entry.type = "blob" Set changed(entry.path) = "", seen(entry.path) = ""
            }
            Set path = ""
            For {
                Set path = $Order(byPath(path), 1, name)
                Quit:path=""
                If '$Data(seen(path)) && $Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab")) Set removed(path) = ""
            }
        }
        Kill write, remove, synced
        Set path = ""
        For {
            Set path = $Order(changed(path))
            Quit:path=""
            Set name = $Get(byPath(path))
            If name = "" Set name = ..InternalNameForPath(path)
            Continue:'..IsTrackable(name)
            Set sc = ..FileAt(path, toHead, .theirs, .lastCommit, .exists)
            Quit:$$$ISERR(sc)
            Continue:'exists
            Set hasLocal = ##class(%RoutineMgr).Exists(name), mine = ""
            If hasLocal {
                Set sc = ..GetDocText(name, .mine)
                Quit:$$$ISERR(sc)
            }
            If ..IsDirty(name) && 'force {
                If hasLocal && (mine = theirs) {
                    Do ..MarkSynced(name, path, lastCommit)
                    Continue
                }
                If $Get(^IRIS.HCC.SourceControl("Item", name, "Deleted")) || 'hasLocal {
                    ; deleted here but changed there: bring theirs back rather than lose their change
                    Set write(name) = theirs, synced(name) = $ListBuild(path, lastCommit)
                    Continue
                }
                Kill ^IRIS.HCC.SourceControl("Conflict", name)
                Set ^IRIS.HCC.SourceControl("Conflict", name, "Mine") = mine
                Set ^IRIS.HCC.SourceControl("Conflict", name, "Theirs") = theirs
                Set ^IRIS.HCC.SourceControl("Conflict", name, "TheirsCommit") = lastCommit
                Continue
            }
            If hasLocal && (mine = theirs) {
                Do ..MarkSynced(name, path, lastCommit)
                Continue
            }
            Set write(name) = theirs, synced(name) = $ListBuild(path, lastCommit)
        }
        Quit:$$$ISERR(sc)
        Set path = ""
        For {
            Set path = $Order(removed(path))
            Quit:path=""
            Continue:$Data(changed(path))
            Set name = $Get(byPath(path))
            Continue:name=""
            If ..IsDirty(name) && '$Get(^IRIS.HCC.SourceControl("Item", name, "Deleted")) && 'force {
                Set mine = ""
                Set sc = ..GetDocText(name, .mine)
                Kill ^IRIS.HCC.SourceControl("Conflict", name)
                Set ^IRIS.HCC.SourceControl("Conflict", name, "Mine") = mine
                Set ^IRIS.HCC.SourceControl("Conflict", name, "TheirsDeleted") = 1
                Set sc = $$$OK
                Continue
            }
            Set remove(name) = ""
        }
        Set sc = ..WriteFromGitLab(.write, .remove, .compileErrors)
        Quit:$$$ISERR(sc)
        If compileErrors '= "" Set summary("CompileErrors") = compileErrors
        Set name = ""
        For {
            Set name = $Order(synced(name), 1, info)
            Quit:name=""
            Do ..MarkSynced(name, $List(info, 1), $List(info, 2))
            Set summary("Names", name) = "", summary("Changed") = summary("Changed") + 1
        }
        Set name = ""
        For {
            Set name = $Order(remove(name))
            Quit:name=""
            Do ..Forget(name)
            Set summary("Names", name) = "", summary("Changed") = summary("Changed") + 1
        }
        Set ^IRIS.HCC.SourceControl("TaskHead", branch) = toHead
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Set summary("Conflicts") = ..ConflictCount()
    Return sc
}

/// Get Changes: pulls the latest version of the current task (or of general work).
ClassMethod DoGetChanges(ByRef summary) As %Status [ Private ]
{
    Set sc = ..CurrentBranch(.branch)
    If $$$ISERR(sc) Return sc
    Set sc = ..BranchHead(branch, .head, .exists)
    If $$$ISERR(sc) Return sc
    If 'exists Return $$$ERROR($$$HCCSourceControlTaskGone, ..TaskTitle(branch))
    Return ..Sync(branch, $Get(^IRIS.HCC.SourceControl("TaskHead", branch)), head, 0, .summary)
}

/// Imports everything on the current branch that is not tracked locally yet (setup step 7).
ClassMethod DiscoverNewItems(ByRef summary) As %Status [ Private ]
{
    Set sc = ..CurrentBranch(.branch)
    If $$$ISERR(sc) Return sc
    Set sc = ..BranchHead(branch, .head, .exists)
    If $$$ISERR(sc) Return sc
    If 'exists Return $$$ERROR($$$HCCSourceControlTaskGone, ..TaskTitle(branch))
    Return ..Sync(branch, "", head, 0, .summary)
}

// ---------------------------------------------------------------------------------------------
// Saving
// ---------------------------------------------------------------------------------------------

/// Pushes every unsaved item to the current branch as one commit with <var>message</var>.
ClassMethod PushItems(message As %String, Output commit As %String, Output count As %Integer) As %Status [ Private ]
{
    Set commit = "", count = 0
    Set sc = ..CurrentBranch(.branch)
    If $$$ISERR(sc) Return sc
    Set actions = []
    Kill pushed
    Set name = ""
    For {
        Set name = $Order(^IRIS.HCC.SourceControl("Item", name))
        Quit:name=""
        Set onGitLab = +$Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab"))
        Set lastCommit = $Get(^IRIS.HCC.SourceControl("Item", name, "LastCommit"))
        Set path = ..GitLabPath(name)
        If $Get(^IRIS.HCC.SourceControl("Item", name, "Deleted")) {
            If 'onGitLab {
                Do ..Forget(name)
                Continue
            }
            Set action = {"action": "delete", "file_path": (path)}
            If lastCommit '= "" Set action."last_commit_id" = lastCommit
            Do actions.%Push(action)
            Set pushed(name) = $ListBuild("D", path)
            Continue
        }
        Continue:'$Get(^IRIS.HCC.SourceControl("Item", name, "Dirty"))
        If '##class(%RoutineMgr).Exists(name) {
            Do ..MarkDeleted(name)
            Continue:'onGitLab
            Set action = {"action": "delete", "file_path": (path)}
            If lastCommit '= "" Set action."last_commit_id" = lastCommit
            Do actions.%Push(action)
            Set pushed(name) = $ListBuild("D", path)
            Continue
        }
        Set sc = ..GetDocText(name, .text)
        Quit:$$$ISERR(sc)
        Set action = {"action": ($Select(onGitLab: "update", 1: "create")), "file_path": (path), "content": (text_$Char(10))}
        If onGitLab && (lastCommit '= "") Set action."last_commit_id" = lastCommit
        Do actions.%Push(action)
        Set pushed(name) = $ListBuild("U", path)
    }
    If $$$ISERR(sc) Return sc
    If actions.%Size() = 0 Return $$$ERROR($$$HCCSourceControlNothingToSave)
    Set body = {"branch": (branch), "commit_message": (message), "actions": (actions)}
    Set sc = ..GitLab("POST", "/repository/commits", , body, .result, .code)
    If $$$ISERR(sc) {
        If code = 400 {
            Set text = $ZConvert($System.Status.GetErrorText(sc), "L")
            If (text [ "changed since") || (text [ "already exists") || (text [ "does not exist") || (text [ "has been changed") {
                Return $$$ERROR($$$HCCSourceControlChangedElsewhere, $$$Text("Something you changed", "HCCSourceControl", "en-us"))
            }
        }
        Return sc
    }
    Set commit = result.id
    Set name = ""
    For {
        Set name = $Order(pushed(name), 1, info)
        Quit:name=""
        Set count = count + 1
        If $List(info, 1) = "D" {
            Do ..Forget(name)
        } Else {
            Do ..MarkSynced(name, $List(info, 2), commit)
        }
    }
    Set parents = result."parent_ids"
    If $IsObject(parents) && (parents.%Get(0) = $Get(^IRIS.HCC.SourceControl("TaskHead", branch))) {
        Set ^IRIS.HCC.SourceControl("TaskHead", branch) = commit
    }
    Return $$$OK
}

/// Save My Work (and every flow that saves first): gets changes, stops if anything clashes, then
/// pushes all unsaved items as one commit.
ClassMethod SaveWork(message As %String, Output count As %Integer) As %Status [ Private ]
{
    Set count = 0
    Set sc = ..CheckOwner()
    If $$$ISERR(sc) Return sc
    Set message = $ZStrip(message, "<>W")
    If message = "" Return $$$ERROR($$$HCCSourceControlDescriptionRequired)
    If '..AnyDirty() Return $$$ERROR($$$HCCSourceControlNothingToSave)
    Set sc = ..CurrentBranch(.branch)
    If $$$ISERR(sc) Return sc
    Set sc = ..BranchHead(branch, .head, .exists)
    If $$$ISERR(sc) Return sc
    If 'exists Return $$$ERROR($$$HCCSourceControlTaskGone, ..TaskTitle(branch))
    Set sc = ..Sync(branch, $Get(^IRIS.HCC.SourceControl("TaskHead", branch)), head, 0, .summary)
    If $$$ISERR(sc) Return sc
    If summary("Conflicts") > 0 Return $$$ERROR($$$HCCSourceControlConflictsPending)
    ; The local basis now matches the branch head, so the guard each update carries is the file's
    ; last commit as of that head.
    Do ..DirtyList(.dirty)
    Set name = ""
    For {
        Set name = $Order(dirty(name))
        Quit:name=""
        Continue:'$Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab"))
        Set sc = ..FileLastCommit(..GitLabPath(name), head, .lastCommit, .fileExists)
        Quit:$$$ISERR(sc)
        If fileExists {
            Set ^IRIS.HCC.SourceControl("Item", name, "LastCommit") = lastCommit
        } Else {
            ; gone on GitLab although the diff did not say so: push it as new
            Set ^IRIS.HCC.SourceControl("Item", name, "OnGitLab") = 0
            Kill ^IRIS.HCC.SourceControl("Item", name, "LastCommit")
            If $Get(^IRIS.HCC.SourceControl("Item", name, "Deleted")) Do ..Forget(name)
        }
    }
    If $$$ISERR(sc) Return sc
    Return ..PushItems(message, , .count)
}

/// Put Work Aside: saves work-in-progress without a description of its own.
ClassMethod PutAside(reason As %String) As %Status [ Private ]
{
    Return ..SaveWork("[Work in progress] "_reason_" on "_..Now())
}

/// Text listing every unsaved item that another open task is also changing, or "" when none.
ClassMethod Overlaps(Output warning As %String) As %Status [ Private ]
{
    Set warning = ""
    If ..DirtyList(.dirty) = 0 Return $$$OK
    Set sc = ..DefaultBranch(.default)
    If $$$ISERR(sc) Return sc
    Set current = ..CurrentTask()
    Set name = ""
    For {
        Set name = $Order(dirty(name))
        Quit:name=""
        Set mine(..GitLabPath(name)) = name
    }
    Set sc = ..ListBranches(.branches)
    If $$$ISERR(sc) Return sc
    Set iter = branches.%GetIterator()
    While iter.%GetNext(, .branch) {
        Continue:(branch=default)||(branch=current)
        Set sc = ..GitLab("GET", "/repository/compare", "from="_..EncodePart(default)_"&to="_..EncodePart(branch), , .compare)
        Quit:$$$ISERR(sc)
        Set diffs = compare.diffs.%GetIterator()
        While diffs.%GetNext(, .d) {
            For path = d."new_path", d."old_path" {
                If $Data(mine(path)) Set hits(mine(path), ..TaskTitle(branch)) = ""
            }
        }
    }
    If $$$ISERR(sc) Return sc
    Set name = ""
    For {
        Set name = $Order(hits(name))
        Quit:name=""
        Set title = ""
        For {
            Set title = $Order(hits(name, title))
            Quit:title=""
            Set warning = warning_$Char(10)_"  - "_$$$FormatText($$$Text("%1 is also being changed in the task ""%2""", "HCCSourceControl", "en-us"), name, title)
        }
    }
    If warning '= "" Set warning = $$$Text("Heads up: someone else is working on the same items.", "HCCSourceControl", "en-us")_warning
    Return $$$OK
}

/// Undo My Changes: puts the item back the way it was at the last save.
ClassMethod UndoItem(name As %String) As %Status [ Private ]
{
    Set sc = ..CheckOwner()
    If $$$ISERR(sc) Return sc
    Kill write, remove
    If $Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab")) {
        Set sc = ..CurrentBranch(.branch)
        If $$$ISERR(sc) Return sc
        Set ref = $Get(^IRIS.HCC.SourceControl("TaskHead", branch), branch)
        Set path = ..GitLabPath(name)
        Set sc = ..FileAt(path, ref, .text, .lastCommit, .exists)
        If $$$ISERR(sc) Return sc
        If exists {
            Set write(name) = text
            Set sc = ..WriteFromGitLab(.write, .remove)
            If $$$ISERR(sc) Return sc
            Do ..MarkSynced(name, path, lastCommit)
            Return $$$OK
        }
    }
    Set remove(name) = ""
    Set sc = ..WriteFromGitLab(.write, .remove)
    If $$$ISERR(sc) Return sc
    Do ..Forget(name)
    Return $$$OK
}

// ---------------------------------------------------------------------------------------------
// Tasks
// ---------------------------------------------------------------------------------------------

/// Makes <var>newBranch</var> the one local work belongs to, bringing items to its head.
/// Unsaved items come along unless the new branch changed them too (then they are conflicts).
ClassMethod MoveToBranch(newBranch As %String, ByRef summary) As %Status [ Private ]
{
    Set sc = ..CurrentBranch(.oldBranch)
    If $$$ISERR(sc) Return sc
    Set sc = ..DefaultBranch(.default)
    If $$$ISERR(sc) Return sc
    Set sc = ..BranchHead(newBranch, .newHead, .exists)
    If $$$ISERR(sc) Return sc
    If 'exists Return $$$ERROR($$$HCCSourceControlTaskGone, ..TaskTitle(newBranch))
    Set fromHead = $Get(^IRIS.HCC.SourceControl("TaskHead", oldBranch))
    If newBranch = default {
        Kill ^IRIS.HCC.SourceControl("Task")
    } Else {
        Set ^IRIS.HCC.SourceControl("Task") = newBranch
    }
    Return ..Sync(newBranch, fromHead, newHead, 0, .summary)
}

/// Start New Task: a new branch off the default branch, switched to at once.
ClassMethod StartTask(title As %String, ByRef summary) As %Status [ Private ]
{
    Set sc = ..CheckOwner()
    If $$$ISERR(sc) Return sc
    Set branch = ..BranchForTitle(title)
    If branch = "" Return $$$ERROR($$$HCCSourceControlTaskNameRequired)
    Set sc = ..DefaultBranch(.default)
    If $$$ISERR(sc) Return sc
    If $ZConvert(branch, "L") = $ZConvert(default, "L") Return $$$ERROR($$$HCCSourceControlTaskExists, ..TaskTitle(branch))
    Set sc = ..BranchHead(branch, , .exists)
    If $$$ISERR(sc) Return sc
    If exists Return $$$ERROR($$$HCCSourceControlTaskExists, ..TaskTitle(branch))
    If (..CurrentTask() '= "") && ..AnyDirty() {
        Set sc = ..PutAside($$$Text("saved before starting a new task", "HCCSourceControl", "en-us"))
        If $$$ISERR(sc) Return sc
    }
    Set sc = ..CreateBranch(branch, default, .base)
    If $$$ISERR(sc) Return sc
    Set ^IRIS.HCC.SourceControl("TaskBase", branch) = base
    Return ..MoveToBranch(branch, .summary)
}

/// Switch Task: to another open task, or back to general work when <var>branch</var> is "".
ClassMethod SwitchTo(branch As %String, ByRef summary) As %Status [ Private ]
{
    Set sc = ..CheckOwner()
    If $$$ISERR(sc) Return sc
    Set sc = ..DefaultBranch(.default)
    If $$$ISERR(sc) Return sc
    If branch = "" Set branch = default
    Set sc = ..CurrentBranch(.current)
    If $$$ISERR(sc) Return sc
    If branch = current Return $$$OK
    If ..ConflictCount() > 0 Return $$$ERROR($$$HCCSourceControlConflictsPending)
    If (..CurrentTask() '= "") && ..AnyDirty() {
        Set sc = ..PutAside($$$Text("saved before switching tasks", "HCCSourceControl", "en-us"))
        If $$$ISERR(sc) Return sc
    }
    ; a task started elsewhere: its history starts where it left the general work
    If (branch '= default) && '$Data(^IRIS.HCC.SourceControl("TaskBase", branch)) {
        If $$$ISOK(..GitLab("GET", "/repository/merge_base", "refs[]="_..EncodePart(default)_"&refs[]="_..EncodePart(branch), , .base)) && $IsObject($Get(base)) {
            Set ^IRIS.HCC.SourceControl("TaskBase", branch) = base.id
        }
    }
    Return ..MoveToBranch(branch, .summary)
}

/// Share My Work For Review: saves anything unsaved, then opens (or reuses) a merge request.
ClassMethod ShareForReview(Output mr) As %Status [ Private ]
{
    Set mr = ""
    Set sc = ..CheckOwner()
    If $$$ISERR(sc) Return sc
    Set task = ..CurrentTask()
    If task = "" Return $$$ERROR($$$HCCSourceControlNotOnTask)
    If ..AnyDirty() {
        Set sc = ..SaveWork($$$FormatText($$$Text("Shared for review: %1", "HCCSourceControl", "en-us"), ..TaskTitle(task)))
        If $$$ISERR(sc) Return sc
    }
    Return ..EnsureMergeRequest(task, .mr)
}

/// The open merge request of <var>task</var>, created when there is none.
ClassMethod EnsureMergeRequest(task As %String, Output mr) As %Status [ Private ]
{
    Set sc = ..FindMergeRequest(task, .mr)
    If $$$ISERR(sc) || $IsObject(mr) Return sc
    Set sc = ..DefaultBranch(.default)
    If $$$ISERR(sc) Return sc
    Set body = {"source_branch": (task), "target_branch": (default), "title": (..TaskTitle(task)), "remove_source_branch": true}
    Return ..GitLab("POST", "/merge_requests", , body, .mr)
}

/// Why GitLab will not merge, in plain words.
ClassMethod MergeBlocker(mr) As %String [ Private ]
{
    Set status = mr."detailed_merge_status"
    If mr."has_conflicts" || (status = "conflict") Return $$$Text("it clashes with work someone else already finished. Get help to combine the two.", "HCCSourceControl", "en-us")
    If status = "discussions_not_resolved" Return $$$Text("a reviewer left comments that are still open. See Review Feedback.", "HCCSourceControl", "en-us")
    If (status = "not_approved") || (status = "requested_changes") Return $$$Text("it is waiting for a reviewer to approve it.", "HCCSourceControl", "en-us")
    If (status = "ci_must_pass") || (status = "ci_still_running") Return $$$Text("the automatic checks have not passed yet.", "HCCSourceControl", "en-us")
    If status = "need_rebase" Return $$$Text("it needs to be brought up to date with finished work first. Get help to do that.", "HCCSourceControl", "en-us")
    If mr."draft" Return $$$Text("it is still marked as a draft.", "HCCSourceControl", "en-us")
    Return $$$FormatText($$$Text("the shared copy says ""%1"".", "HCCSourceControl", "en-us"), status)
}

/// Finish Task: shares the task if needed, merges it, then returns to general work.
ClassMethod FinishTask(ByRef summary) As %Status [ Private ]
{
    Set sc = ..CheckOwner()
    If $$$ISERR(sc) Return sc
    Set task = ..CurrentTask()
    If task = "" Return $$$ERROR($$$HCCSourceControlNotOnTask)
    If ..AnyDirty() {
        Set sc = ..SaveWork($$$FormatText($$$Text("Finish task: %1", "HCCSourceControl", "en-us"), ..TaskTitle(task)))
        If $$$ISERR(sc) Return sc
    }
    Set sc = ..EnsureMergeRequest(task, .mr)
    If $$$ISERR(sc) Return sc
    ; GitLab works out mergeability in the background: wait for it to settle
    Set iid = mr.iid
    For i = 1:1:30 {
        Set sc = ..GitLab("GET", "/merge_requests/"_iid, , , .mr)
        Quit:$$$ISERR(sc)
        Quit:'$ListFind($ListBuild("unchecked", "checking", "preparing", "approvals_syncing", "cannot_be_merged_recheck"), mr."detailed_merge_status")
        Hang 1
    }
    If $$$ISERR(sc) Return sc
    If mr.state '= "merged" {
        If mr."detailed_merge_status" '= "mergeable" Return $$$ERROR($$$HCCSourceControlCannotFinish, ..MergeBlocker(mr))
        Set sc = ..GitLab("PUT", "/merge_requests/"_iid_"/merge", , {"should_remove_source_branch": true}, .merged, .code)
        If $$$ISERR(sc) {
            Set again = ..GitLab("GET", "/merge_requests/"_iid, , , .mr)
            Return $$$ERROR($$$HCCSourceControlCannotFinish, $Select($$$ISOK(again): ..MergeBlocker(mr), 1: ..Friendly(sc)))
        }
    }
    Set sc = ..DefaultBranch(.default)
    If $$$ISERR(sc) Return sc
    Set sc = ..MoveToBranch(default, .summary)
    If $$$ISERR(sc) Return sc
    Do ..DeleteBranch(task)
    Kill ^IRIS.HCC.SourceControl("TaskHead", task), ^IRIS.HCC.SourceControl("TaskBase", task)
    Return $$$OK
}

/// Rename This Task: GitLab cannot rename a branch, so a new branch is made at the same commit and the
/// old one deleted. An existing review request is closed, not carried over.
ClassMethod RenameTask(title As %String) As %Status [ Private ]
{
    Set sc = ..CheckOwner()
    If $$$ISERR(sc) Return sc
    Set old = ..CurrentTask()
    If old = "" Return $$$ERROR($$$HCCSourceControlNotOnTask)
    Set new = ..BranchForTitle(title)
    If new = "" Return $$$ERROR($$$HCCSourceControlTaskNameRequired)
    If new = old Return $$$OK
    Set sc = ..DefaultBranch(.default)
    If $$$ISERR(sc) Return sc
    If $ZConvert(new, "L") = $ZConvert(default, "L") Return $$$ERROR($$$HCCSourceControlTaskExists, ..TaskTitle(new))
    Set sc = ..BranchHead(new, , .exists)
    If $$$ISERR(sc) Return sc
    If exists Return $$$ERROR($$$HCCSourceControlTaskExists, ..TaskTitle(new))
    Set sc = ..BranchHead(old, .head, .exists)
    If $$$ISERR(sc) Return sc
    If 'exists Return $$$ERROR($$$HCCSourceControlTaskGone, ..TaskTitle(old))
    Set sc = ..CreateBranch(new, head)
    If $$$ISERR(sc) Return sc
    Set sc = ..FindMergeRequest(old, .mr)
    If $$$ISERR(sc) Return sc
    If $IsObject(mr) {
        Set sc = ..GitLab("PUT", "/merge_requests/"_mr.iid, , {"state_event": "close"})
        If $$$ISERR(sc) Return sc
    }
    Set sc = ..DeleteBranch(old)
    If $$$ISERR(sc) Return sc
    If $Data(^IRIS.HCC.SourceControl("TaskBase", old)) Set ^IRIS.HCC.SourceControl("TaskBase", new) = ^IRIS.HCC.SourceControl("TaskBase", old)
    If $Data(^IRIS.HCC.SourceControl("TaskHead", old)) Set ^IRIS.HCC.SourceControl("TaskHead", new) = ^IRIS.HCC.SourceControl("TaskHead", old)
    Kill ^IRIS.HCC.SourceControl("TaskBase", old), ^IRIS.HCC.SourceControl("TaskHead", old)
    Set ^IRIS.HCC.SourceControl("Task") = new
    Return $$$OK
}

/// Abandon This Task: deletes the task and everything saved to it that was not merged, including any
/// item that only ever existed within it, then returns to general work. Cannot be undone.
ClassMethod AbandonTask(ByRef summary) As %Status [ Private ]
{
    Set sc = ..CheckOwner()
    If $$$ISERR(sc) Return sc
    Set task = ..CurrentTask()
    If task = "" Return $$$ERROR($$$HCCSourceControlNotOnTask)
    Set sc = ..DefaultBranch(.default)
    If $$$ISERR(sc) Return sc
    Set sc = ..BranchHead(default, .defaultHead)
    If $$$ISERR(sc) Return sc
    Set sc = ..FindMergeRequest(task, .mr)
    If $$$ISERR(sc) Return sc
    If $IsObject(mr) {
        Set sc = ..GitLab("PUT", "/merge_requests/"_mr.iid, , {"state_event": "close"})
        If $$$ISERR(sc) Return sc
    }
    Kill ^IRIS.HCC.SourceControl("Conflict")
    Kill ^IRIS.HCC.SourceControl("Task")
    Set sc = ..Sync(default, $Get(^IRIS.HCC.SourceControl("TaskHead", task)), defaultHead, 1, .summary)
    If $$$ISERR(sc) Return sc
    ; whatever is still unsaved goes back to the general-work version, or away if it has none
    Do ..DirtyList(.dirty)
    Kill write, remove, synced
    Set name = ""
    For {
        Set name = $Order(dirty(name))
        Quit:name=""
        Set exists = 0
        If $Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab")) {
            Set path = ..GitLabPath(name)
            Set sc = ..FileAt(path, defaultHead, .text, .lastCommit, .exists)
            Quit:$$$ISERR(sc)
        }
        If exists {
            Set write(name) = text, synced(name) = $ListBuild(path, lastCommit)
        } Else {
            Set remove(name) = ""
        }
    }
    If $$$ISERR(sc) Return sc
    Set sc = ..WriteFromGitLab(.write, .remove)
    If $$$ISERR(sc) Return sc
    Set name = ""
    For {
        Set name = $Order(synced(name), 1, info)
        Quit:name=""
        Do ..MarkSynced(name, $List(info, 1), $List(info, 2))
    }
    Set name = ""
    For {
        Set name = $Order(remove(name))
        Quit:name=""
        Do ..Forget(name)
    }
    Set sc = ..DeleteBranch(task)
    If $$$ISERR(sc) Return sc
    Kill ^IRIS.HCC.SourceControl("TaskHead", task), ^IRIS.HCC.SourceControl("TaskBase", task)
    Return $$$OK
}

// ---------------------------------------------------------------------------------------------
// Conflicts
// ---------------------------------------------------------------------------------------------

/// Settles one conflict. <var>choice</var>: "mine" (keep local, saved over theirs next time),
/// "theirs" (take GitLab's), "merge" (<var>merged</var> is the combined text), "keep" (theirs was
/// deleted: keep mine, saved as new next time) or "delete" (go along with the deletion).
ClassMethod ResolveConflict(name As %String, choice As %String, merged As %String = "") As %Status [ Private ]
{
    Set sc = ..CheckOwner()
    If $$$ISERR(sc) Return sc
    If '$Data(^IRIS.HCC.SourceControl("Conflict", name)) Return $$$ERROR($$$HCCSourceControlNoConflict, name)
    Set theirsDeleted = +$Get(^IRIS.HCC.SourceControl("Conflict", name, "TheirsDeleted"))
    Set theirsCommit = $Get(^IRIS.HCC.SourceControl("Conflict", name, "TheirsCommit"))
    Set path = ..GitLabPath(name)
    Kill write, remove
    If theirsDeleted {
        If choice = "delete" {
            Set remove(name) = ""
            Set sc = ..WriteFromGitLab(.write, .remove)
            If $$$ISERR(sc) Return sc
            Do ..Forget(name)
            Return $$$OK
        }
        ; keep mine: it no longer exists on GitLab, so it is saved as new next time
        Set ^IRIS.HCC.SourceControl("Item", name, "OnGitLab") = 0
        Set ^IRIS.HCC.SourceControl("Item", name, "Dirty") = 1
        Kill ^IRIS.HCC.SourceControl("Item", name, "LastCommit"), ^IRIS.HCC.SourceControl("Item", name, "Deleted")
        Kill ^IRIS.HCC.SourceControl("Conflict", name)
        Return $$$OK
    }
    If choice = "theirs" {
        Set write(name) = $Get(^IRIS.HCC.SourceControl("Conflict", name, "Theirs"))
        Set sc = ..WriteFromGitLab(.write, .remove)
        If $$$ISERR(sc) Return sc
        Do ..MarkSynced(name, path, theirsCommit)
        Return $$$OK
    }
    If choice = "merge" {
        Set write(name) = merged
        Set sc = ..WriteFromGitLab(.write, .remove)
        If $$$ISERR(sc) Return sc
        Set sc = ..Snapshot(name, ..NormalizeText(merged))
    }
    ; mine (or the merge): local wins, on top of their commit
    Set ^IRIS.HCC.SourceControl("Item", name, "OnGitLab") = 1
    Set ^IRIS.HCC.SourceControl("Item", name, "Path") = path
    Set ^IRIS.HCC.SourceControl("Item", name, "LastCommit") = theirsCommit
    Set ^IRIS.HCC.SourceControl("Item", name, "Dirty") = 1
    Kill ^IRIS.HCC.SourceControl("Conflict", name)
    Return $$$OK
}

// ---------------------------------------------------------------------------------------------
// Comparing text
// ---------------------------------------------------------------------------------------------

/// Line diff of <var>a</var> and <var>b</var> (arrays with the line count at (0)). Fills
/// <var>ops</var>(i) = $ListBuild(type, text) with type " " (same), "-" (only in a) or "+" (only in b);
/// returns the number of ops.
ClassMethod DiffLines(ByRef a, ByRef b, Output ops) As %Integer [ Private ]
{
    Kill ops
    Set n = +$Get(a(0)), m = +$Get(b(0)), k = 0
    Set p = 0
    While (p < n) && (p < m) && ($Get(a(p + 1)) = $Get(b(p + 1))) { Set p = p + 1 }
    Set s = 0
    While (s < (n - p)) && (s < (m - p)) && ($Get(a(n - s)) = $Get(b(m - s))) { Set s = s + 1 }
    For i = 1:1:p Set k = k + 1, ops(k) = $ListBuild(" ", a(i))
    Set an = n - p - s, bn = m - p - s
    If (an * bn) > 1000000 {
        For i = 1:1:an Set k = k + 1, ops(k) = $ListBuild("-", a(p + i))
        For j = 1:1:bn Set k = k + 1, ops(k) = $ListBuild("+", b(p + j))
    } Else {
        Kill L
        For i = an:-1:1 {
            For j = bn:-1:1 {
                If a(p + i) = b(p + j) {
                    Set L(i, j) = $Get(L(i + 1, j + 1)) + 1
                } Else {
                    Set x = $Get(L(i + 1, j)), y = $Get(L(i, j + 1))
                    Set L(i, j) = $Select(x >= y: x, 1: y)
                }
            }
        }
        Set i = 1, j = 1
        While (i <= an) && (j <= bn) {
            If a(p + i) = b(p + j) {
                Set k = k + 1, ops(k) = $ListBuild(" ", a(p + i)), i = i + 1, j = j + 1
            } ElseIf $Get(L(i + 1, j)) >= $Get(L(i, j + 1)) {
                Set k = k + 1, ops(k) = $ListBuild("-", a(p + i)), i = i + 1
            } Else {
                Set k = k + 1, ops(k) = $ListBuild("+", b(p + j)), j = j + 1
            }
        }
        While i <= an { Set k = k + 1, ops(k) = $ListBuild("-", a(p + i)), i = i + 1 }
        While j <= bn { Set k = k + 1, ops(k) = $ListBuild("+", b(p + j)), j = j + 1 }
    }
    For i = n - s + 1:1:n Set k = k + 1, ops(k) = $ListBuild(" ", a(i))
    Return k
}

/// Splits text into <var>lines</var>(1..n), with n at (0).
ClassMethod ToLines(text As %String, Output lines) [ Private ]
{
    Kill lines
    If text = "" Set lines(0) = 0 Quit
    Set n = $Length(text, $Char(10))
    For i = 1:1:n Set lines(i) = $Piece(text, $Char(10), i)
    Set lines(0) = n
}

// ---------------------------------------------------------------------------------------------
// XML documents (DTL, BPL, rules, productions, any pure-XML document or class with an XData block)
// ---------------------------------------------------------------------------------------------

/// Finds the XML part of a document: the whole text when it is pure XML, otherwise the first XData
/// block whose content is XML. <var>pre</var> and <var>post</var> are the text around it.
ClassMethod XmlPart(text As %String, Output pre As %String, Output xml As %String, Output post As %String) As %Boolean [ Private ]
{
    Set pre = "", xml = "", post = ""
    If $Extract($ZStrip(text, "<W")) = "<" {
        Set xml = text
        Return 1
    }
    Set n = $Length(text, $Char(10)), start = 0
    For i = 1:1:n {
        Set line = $Piece(text, $Char(10), i)
        If start = 0 {
            If ($Extract(line, 1, 6) = "XData ") && ($Piece(text, $Char(10), i + 1) = "{") Set start = i + 2, i = i + 1
            Continue
        }
        If line = "}" {
            Set body = $Piece(text, $Char(10), start, i - 1)
            If $Extract($ZStrip(body, "<W")) = "<" {
                Set pre = $Piece(text, $Char(10), 1, start - 1)_$Char(10)
                Set xml = body
                Set post = $Char(10)_$Piece(text, $Char(10), i, n)
                Return 1
            }
            Set start = 0
        }
    }
    Return 0
}

/// Scans <var>xml</var> between positions <var>from</var> and <var>to</var> (exclusive) for elements at
/// the top level. <var>list</var>(k) = $ListBuild(start, openEnd, closeStart, end, name), positions
/// 1-based, end exclusive; for an empty element closeStart = end. Comments, CDATA, processing
/// instructions and quoted attribute values are skipped correctly. Returns the count.
ClassMethod XmlElements(xml As %String, from As %Integer, to As %Integer, Output list) As %Integer [ Private ]
{
    Kill list
    Set count = 0, depth = 0, pos = from
    While pos < to {
        Set lt = $Find(xml, "<", pos)
        Quit:(lt=0)||(lt>to)
        Set tagStart = lt - 1
        If $Extract(xml, lt, lt + 2) = "!--" {
            Set e = $Find(xml, "-->", lt)
            Set pos = $Select(e: e, 1: to)
            Continue
        }
        If $Extract(xml, lt, lt + 7) = "![CDATA[" {
            Set e = $Find(xml, "]]>", lt)
            Set pos = $Select(e: e, 1: to)
            Continue
        }
        If ($Extract(xml, lt) = "?") || ($Extract(xml, lt) = "!") {
            Set e = $Find(xml, ">", lt)
            Set pos = $Select(e: e, 1: to)
            Continue
        }
        ; a tag: find its end outside quotes
        Set q = "", e = lt
        While e <= to {
            Set c = $Extract(xml, e)
            If q '= "" {
                If c = q Set q = ""
            } ElseIf (c = """") || (c = "'") {
                Set q = c
            } ElseIf c = ">" {
                Quit
            }
            Set e = e + 1
        }
        Set tagEnd = e + 1
        Set closing = ($Extract(xml, lt) = "/")
        Set empty = ($Extract(xml, e - 1) = "/")
        If closing {
            Set depth = depth - 1
            If depth = 0 {
                Set $List(list(count), 3) = tagStart
                Set $List(list(count), 4) = tagEnd
            }
        } Else {
            If depth = 0 {
                Set name = $Piece($Piece($Piece($Translate($Extract(xml, lt, e - 1), $Char(9, 10, 13), "   "), " "), "/"), ">")
                Set count = count + 1, list(count) = $ListBuild(tagStart, tagEnd, tagEnd, tagEnd, name)
            }
            If 'empty Set depth = depth + 1
        }
        Set pos = tagEnd
    }
    Return count
}

/// Splits XML into the rows a reader compares: the children of the first element that has more than
/// one child (descending through single-child wrappers such as RuleDefinition > ruleSet).
/// <var>rows</var>(k) = exact text of row k, <var>rows</var>(k, "ws") = whitespace before it;
/// <var>head</var> and <var>tail</var> = the text before the first row and after the last one.
ClassMethod XmlRows(xml As %String, Output rows, Output head As %String, Output tail As %String) As %Integer [ Private ]
{
    Kill rows
    Set head = "", tail = ""
    If ..XmlElements(xml, 1, $Length(xml) + 1, .top) '= 1 Return 0
    Set container = top(1)
    For {
        Set n = ..XmlElements(xml, $List(container, 2), $List(container, 3), .kids)
        If (n = 1) && ($List(kids(1), 2) < $List(kids(1), 3)) && (..XmlElements(xml, $List(kids(1), 2), $List(kids(1), 3)) > 0) {
            Set container = kids(1)
            Continue
        }
        Quit
    }
    If n = 0 Return 0
    Set prevEnd = $List(container, 2)
    For k = 1:1:n {
        Set rows(k, "ws") = $Extract(xml, prevEnd, $List(kids(k), 1) - 1)
        Set rows(k) = $Extract(xml, $List(kids(k), 1), $List(kids(k), 4) - 1)
        Set prevEnd = $List(kids(k), 4)
    }
    Set head = $Extract(xml, 1, $List(container, 2) - 1)
    Set tail = $Extract(xml, prevEnd, *)
    Set rows = n
    Return n
}

/// Row-level alignment of two versions of an XML document. <var>units</var>(u) = $ListBuild(type,
/// mineRow, theirsRow) with type "same", "changed" (a row on both sides that differs), "mine" (only in
/// my version) or "theirs" (only in theirs). <var>m</var> and <var>t</var> are the rows of each side.
/// <var>mergeable</var> is 1 when everything outside the rows is identical, so rows can be picked one by one.
/// Returns 0 when either version is not XML that splits into rows.
ClassMethod XmlAlign(mine As %String, theirs As %String, Output units, Output m, Output t, Output mergeable As %Boolean) As %Boolean [ Private ]
{
    Kill units, m, t
    Set mergeable = 0
    Return:'..XmlPart(mine, .mPre, .mXml, .mPost) 0
    Return:'..XmlPart(theirs, .tPre, .tXml, .tPost) 0
    Set mn = ..XmlRows(mXml, .m, .mHead, .mTail)
    Set tn = ..XmlRows(tXml, .t, .tHead, .tTail)
    Return:(mn=0)||(tn=0) 0
    Set mergeable = (mPre = tPre) && (mPost = tPost) && ($ZStrip(mHead, "*W") = $ZStrip(tHead, "*W")) && ($ZStrip(mTail, "*W") = $ZStrip(tTail, "*W"))
    For i = 1:1:mn Set a(i) = $ZStrip(m(i), "<=>W")
    For j = 1:1:tn Set b(j) = $ZStrip(t(j), "<=>W")
    Set a(0) = mn, b(0) = tn
    Set count = ..DiffLines(.a, .b, .ops)
    ; walk the ops; between equal rows, a row only I have and a row only they have count as one
    ; changed row when they are the same kind of element (see RowKey), kept in both sides' order
    Set u = 0, i = 0, j = 0, k = 1
    While k <= count {
        If $List(ops(k), 1) = " " {
            Set i = i + 1, j = j + 1, u = u + 1, units(u) = $ListBuild("same", i, j), k = k + 1
            Continue
        }
        Kill minus, plus, pairOf, pairedPlus
        Set mc = 0, pc = 0
        While (k <= count) && ($List(ops(k), 1) '= " ") {
            If $List(ops(k), 1) = "-" { Set i = i + 1, mc = mc + 1, minus(mc) = i }
            Else { Set j = j + 1, pc = pc + 1, plus(pc) = j }
            Set k = k + 1
        }
        Set last = 0
        For x = 1:1:mc {
            Set key = ..RowKey(m(minus(x)))
            For y = last + 1:1:pc {
                If ..RowKey(t(plus(y))) = key Set pairOf(x) = y, pairedPlus(y) = 1, last = y Quit
            }
        }
        Set x = 1, y = 1
        While (x <= mc) || (y <= pc) {
            If (x <= mc) && '$Data(pairOf(x)) {
                Set u = u + 1, units(u) = $ListBuild("mine", minus(x), ""), x = x + 1
            } ElseIf (y <= pc) && '$Data(pairedPlus(y)) {
                Set u = u + 1, units(u) = $ListBuild("theirs", "", plus(y)), y = y + 1
            } Else {
                Set u = u + 1, units(u) = $ListBuild("changed", minus(x), plus(pairOf(x))), x = x + 1, y = pairOf(x - 1) + 1
            }
        }
    }
    Set units = u
    Set m("head") = mHead, m("tail") = mTail, m("pre") = mPre, m("post") = mPost
    Return 1
}

/// What kind of row this is, for pairing an edited row with its other version: the element name plus
/// its identifying attribute (name or property) when it has one. <code>assign property="X"</code> pairs
/// only with another assign to X; an <code>if</code> pairs with an <code>if</code>.
ClassMethod RowKey(row As %String) As %String [ Private ]
{
    If ..XmlElements(row, 1, $Length(row) + 1, .el) = 0 Return ""
    Set tag = $Extract(row, $List(el(1), 1), $List(el(1), 2) - 1)
    Set matcher = ##class(%Regex.Matcher).%New("\s(name|Name|property)\s*=\s*(""([^""]*)""|'([^']*)')", tag)
    Set id = ""
    If matcher.Locate() Set id = matcher.Group(3)_matcher.Group(4)
    Return $List(el(1), 5)_"|"_id
}

/// Builds the merged text from the per-row <var>choices</var>: choices(u) = "mine" or "theirs" for a
/// changed row; 1 or 0 for a row only one side has (include it or not).
ClassMethod XmlMerge(mine As %String, theirs As %String, ByRef choices, Output merged As %String) As %Status [ Private ]
{
    Set merged = ""
    If '..XmlAlign(mine, theirs, .units, .m, .t, .mergeable) || 'mergeable Return $$$ERROR($$$HCCSourceControlMergeUnavailable)
    Set out = m("pre")_m("head")
    For u = 1:1:units {
        Set type = $List(units(u), 1), i = $List(units(u), 2), j = $List(units(u), 3)
        If type = "same" {
            Set out = out_m(i, "ws")_m(i)
        } ElseIf type = "changed" {
            If $Get(choices(u), "mine") = "theirs" { Set out = out_m(i, "ws")_t(j) }
            Else { Set out = out_m(i, "ws")_m(i) }
        } ElseIf type = "mine" {
            If $Get(choices(u), 1) Set out = out_m(i, "ws")_m(i)
        } Else {
            If $Get(choices(u), 1) Set out = out_t(j, "ws")_t(j)
        }
    }
    Set merged = out_m("tail")_m("post")
    Return $$$OK
}

}
