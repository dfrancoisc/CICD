Include HCC.SourceControl.Errors

/// The screens of HCC.SourceControl that need more than a simple dialog. Served from
/// <code>/isc/studio/usertemplates/HCC.SourceControl.UI.cls?view=...</code>; the editors pass the
/// Namespace (and User, Document) parameters. Plain HTML forms, no JavaScript.
/// <table>
/// <tr><td>switchtask</td><td>Switch Task</td></tr>
/// <tr><td>history</td><td>View Task History</td></tr>
/// <tr><td>changes</td><td>See What I've Changed</td></tr>
/// <tr><td>who</td><td>Who's Working on What</td></tr>
/// <tr><td>feedback</td><td>See Review Feedback</td></tr>
/// <tr><td>conflict</td><td>Resolve Conflicts</td></tr>
/// <tr><td>documenthistory</td><td>View Document History</td></tr>
/// </table>
Class HCC.SourceControl.UI Extends (%CSP.Page, HCC.SourceControl.Utils) [ Final, Hidden ]
{

Parameter CHARSET = "utf-8";

Parameter CONTENTTYPE = "text/html";

Parameter DOMAIN = "HCCSourceControl";

/// Most rows a long list shows.
Parameter MAXROWS = 100;

/// Writes the requested page. Any failure is shown on the page in plain words.
ClassMethod OnPage() As %Status
{
    Set view = %request.Get("view")
    Set title = ..ViewTitle(view)
    Try {
        Set sc = ..EnterNamespace()
        If $$$ISERR(sc) {
            Do ..Head(title)
            Do ..Notice(..Friendly(sc), "error")
            Do ..Foot()
            Quit
        }
        Do ..ScanOutside()
        Set notice = "", kind = "ok"
        If %request.Method = "POST" {
            Set sc = ..CheckNonce()
            If $$$ISOK(sc) Set sc = ..HandlePost(view, .notice, .kind)
            If $$$ISERR(sc) Set notice = ..Friendly(sc), kind = "error"
        }
        Do ..Head(title)
        If notice '= "" Do ..Notice(notice, kind)
        If view = "switchtask" {
            Do ..SwitchTaskView()
        } ElseIf view = "history" {
            Do ..TaskHistoryView()
        } ElseIf view = "changes" {
            Do ..ChangesView()
        } ElseIf view = "who" {
            Do ..WhoView()
        } ElseIf view = "feedback" {
            Do ..FeedbackView()
        } ElseIf view = "conflict" {
            Do ..ConflictView()
        } ElseIf view = "documenthistory" {
            Do ..DocumentHistoryView()
        } Else {
            Do ..Notice($$$Text("There is nothing to show here.", "HCCSourceControl", "en-us"), "info")
        }
        Do ..Foot()
    } Catch ex {
        Do ..Notice(..Friendly(ex.AsStatus()), "error")
        Do ..Foot()
    }
    Quit $$$OK
}

/// The page title of each view.
ClassMethod ViewTitle(view As %String) As %String [ Private ]
{
    Quit $Case(view,
        "switchtask": $$$Text("Switch Task", "HCCSourceControl", "en-us"),
        "history": $$$Text("View Task History", "HCCSourceControl", "en-us"),
        "changes": $$$Text("See What I've Changed", "HCCSourceControl", "en-us"),
        "who": $$$Text("Who's Working on What", "HCCSourceControl", "en-us"),
        "feedback": $$$Text("Review Feedback", "HCCSourceControl", "en-us"),
        "conflict": $$$Text("Resolve Conflicts", "HCCSourceControl", "en-us"),
        "documenthistory": $$$Text("View Document History", "HCCSourceControl", "en-us"),
        : $$$Text("Source Control", "HCCSourceControl", "en-us"))
}

/// The page is served from a %SYS web application; the work happens in the editor's namespace.
ClassMethod EnterNamespace() As %Status [ Private ]
{
    Set ns = %request.Get("Namespace")
    If ns = "" Return $$$ERROR($$$HCCSourceControlUnknownNamespace, """""")
    If '##class(%SYS.Namespace).Exists(ns) Return $$$ERROR($$$HCCSourceControlUnknownNamespace, ns)
    Try {
        Set $Namespace = ns
    } Catch {
        Return $$$ERROR($$$HCCSourceControlUnknownNamespace, ns)
    }
    Return $$$OK
}

/// Forms carry a per-session value so a page from elsewhere cannot post here.
ClassMethod Nonce() As %String [ Private ]
{
    Quit:'$IsObject($Get(%session)) ""
    If $Get(%session.Data("HCCSourceControl", "nonce")) = "" Set %session.Data("HCCSourceControl", "nonce") = $System.Encryption.GenCryptToken()
    Quit %session.Data("HCCSourceControl", "nonce")
}

ClassMethod CheckNonce() As %Status [ Private ]
{
    Quit:'$IsObject($Get(%session)) $$$OK
    If (%request.Get("nonce") = "") || (%request.Get("nonce") '= ..Nonce()) Quit $$$ERROR($$$HCCSourceControlVersionGone)
    Quit $$$OK
}

/// Hidden fields every form posts back.
ClassMethod Hidden(extra As %String = "") [ Private ]
{
    &html<<input type="hidden" name="nonce" value="#(..EscapeHTML(..Nonce()))#">>
    If %request.Get("item") '= "" &html<<input type="hidden" name="item" value="#(..EscapeHTML(%request.Get("item")))#">>
}

/// Runs the form a view posted. <var>notice</var> is the sentence to show above the page.
ClassMethod HandlePost(view As %String, Output notice As %String, Output kind As %String) As %Status [ Private ]
{
    Set notice = "", kind = "ok"
    Set do = %request.Get("do")
    If (do = "cancel") || (do = "") {
        Set notice = $$$Text("Nothing was changed.", "HCCSourceControl", "en-us"), kind = "info"
        Quit $$$OK
    }
    If view = "switchtask" {
        If '$Data(%request.Data("target", 1)) {
            Set notice = $$$Text("Pick a task first.", "HCCSourceControl", "en-us"), kind = "info"
            Quit $$$OK
        }
        Set target = %request.Get("target")
        Set sc = ..SwitchTo(target, .summary)
        Quit:$$$ISERR(sc) sc
        If target = "" {
            Set notice = $$$Text("You are back to general work. Reopen your documents to see this version.", "HCCSourceControl", "en-us")
        } Else {
            Set notice = $$$FormatText($$$Text("You are now working on the task ""%1"". Reopen your documents to see this version.", "HCCSourceControl", "en-us"), ..TaskTitle(target))
        }
        If $Get(summary("Conflicts")) Set notice = notice_" "_$$$Text("Some of your unsaved changes clash with this task: choose Get Changes to sort them out.", "HCCSourceControl", "en-us"), kind = "warn"
        Quit $$$OK
    }
    If view = "feedback" {
        Set sc = ..CheckOwner()
        Quit:$$$ISERR(sc) sc
        Set reply = $ZStrip(%request.Get("reply"), "<>W")
        Quit:reply="" $$$ERROR($$$HCCSourceControlReplyRequired)
        Set task = ..CurrentTask()
        Quit:task="" $$$ERROR($$$HCCSourceControlNotOnTask)
        Set sc = ..FindMergeRequest(task, .mr)
        Quit:$$$ISERR(sc) sc
        Quit:'$IsObject(mr) $$$ERROR($$$HCCSourceControlNotReviewed)
        Set sc = ..GitLab("POST", "/merge_requests/"_mr.iid_"/notes", , {"body": (reply)})
        Quit:$$$ISERR(sc) sc
        Set notice = $$$Text("Your reply was posted.", "HCCSourceControl", "en-us")
        Quit $$$OK
    }
    If view = "conflict" {
        Set name = ..ConflictItem()
        Quit:name="" $$$OK
        If do = "merge" {
            Set mine = $Get(^IRIS.HCC.SourceControl("Conflict", name, "Mine"))
            Set theirs = $Get(^IRIS.HCC.SourceControl("Conflict", name, "Theirs"))
            Do ..XmlAlign(mine, theirs, .units)
            Kill choices
            For u = 1:1:+$Get(units) {
                Set type = $List(units(u), 1)
                If type = "changed" Set choices(u) = $Select(%request.Get("c"_u) = "theirs": "theirs", 1: "mine")
                If (type = "mine") || (type = "theirs") Set choices(u) = (%request.Get("a"_u) '= "")
            }
            Set sc = ..XmlMerge(mine, theirs, .choices, .merged)
            Quit:$$$ISERR(sc) sc
            Set sc = ..ResolveConflict(name, "merge", merged)
            Quit:$$$ISERR(sc) sc
            Set notice = $$$FormatText($$$Text("%1 now holds the combination you picked. It counts as an unsaved change until you save your work.", "HCCSourceControl", "en-us"), name)
        } Else {
            Set choice = $Case(do, "theirs": "theirs", "keep": "keep", "delete": "delete", : "mine")
            Set sc = ..ResolveConflict(name, choice)
            Quit:$$$ISERR(sc) sc
            Set notice = $Case(choice,
                "theirs": $$$FormatText($$$Text("%1 now has the saved version.", "HCCSourceControl", "en-us"), name),
                "delete": $$$FormatText($$$Text("%1 was deleted, as it was elsewhere.", "HCCSourceControl", "en-us"), name),
                : $$$FormatText($$$Text("Your version of %1 was kept. It is saved over the other one the next time you save your work.", "HCCSourceControl", "en-us"), name))
        }
        Kill %request.Data("item")
        Quit $$$OK
    }
    If view = "documenthistory" {
        Set sc = ..CheckOwner()
        Quit:$$$ISERR(sc) sc
        Set name = ..NormalizeName(%request.Get("item"))
        Set restore = %request.Get("restore")
        If $Piece(restore, ":") = "local" {
            Set content = $Get(^IRIS.HCC.SourceControl("History", name, +$Piece(restore, ":", 2), "Content"))
            Quit:content="" $$$ERROR($$$HCCSourceControlVersionGone)
            Set text = $System.Util.Decompress(content)
        } Else {
            Set sc = ..FileAt(..GitLabPath(name), $Piece(restore, ":", 2), .text, , .exists)
            Quit:$$$ISERR(sc) sc
            Quit:'exists $$$ERROR($$$HCCSourceControlVersionGone)
        }
        Set sc = ..SetDocText(name, text)
        Quit:$$$ISERR(sc) sc
        Set csc = $System.OBJ.CompileList(name, "ck-d")
        Set sc = ..MarkEdited(name)
        Quit:$$$ISERR(sc) sc
        Set notice = $$$FormatText($$$Text("%1 was put back to that version. Reopen it to see it; it counts as an unsaved change.", "HCCSourceControl", "en-us"), name)
        If $$$ISERR(csc) Set notice = notice_" "_$$$Text("It did not compile:", "HCCSourceControl", "en-us")_" "_..Friendly(csc), kind = "warn"
        Quit $$$OK
    }
    Quit $$$OK
}

// ---------------------------------------------------------------------------------------------
// Views
// ---------------------------------------------------------------------------------------------

/// Switch Task: every other open task in the project, plus general work when on a task.
ClassMethod SwitchTaskView() [ Private ]
{
    Set sc = ..TaskList(.tasks)
    If $$$ISERR(sc) Do ..Notice(..Friendly(sc), "error") Quit
    Set current = ..CurrentTask()
    &html<<form method="post">>
    Do ..Hidden()
    &html<<p class="label-strong">#($$$Text("Choose a task to work on", "HCCSourceControl", "en-us"))#</p>>
    Set shown = 0
    If current '= "" {
        Set shown = 1
        &html<<label class="card choice"><input type="radio" name="target" value=""> <span class="name">#($$$Text("Back to general work (no specific task)", "HCCSourceControl", "en-us"))#</span></label>>
    }
    Set iter = tasks.%GetIterator()
    While iter.%GetNext(, .task) {
        Continue:task.branch=current
        Set shown = 1
        &html<<label class="card choice"><input type="radio" name="target" value="#(..EscapeHTML(task.branch))#"> <span class="name">#(..EscapeHTML(task.title))#</span> #(..Badge(task.status))#</label>>
    }
    If 'shown &html<<div class="card muted">#($$$Text("There are no other open tasks. Use Start New Task to begin one.", "HCCSourceControl", "en-us"))#</div>>
    &html<<div class="buttons"><button class="primary" name="do" value="switch">#($$$Text("Switch to this task", "HCCSourceControl", "en-us"))#</button> <button class="secondary" name="do" value="cancel">#($$$Text("Cancel", "HCCSourceControl", "en-us"))#</button></div></form>>
}

/// Who's Working on What: every open task and whether it waits on review.
ClassMethod WhoView() [ Private ]
{
    Set sc = ..TaskList(.tasks)
    If $$$ISERR(sc) Do ..Notice(..Friendly(sc), "error") Quit
    If tasks.%Size() = 0 &html<<div class="card muted">#($$$Text("No one has a task open right now.", "HCCSourceControl", "en-us"))#</div>> Quit
    Set iter = tasks.%GetIterator()
    While iter.%GetNext(, .task) {
        &html<<div class="card"><span class="name">#(..EscapeHTML(task.title))#</span> #(..Badge(task.status))##($Select(task.current: " "_..Badge($$$Text("your current task", "HCCSourceControl", "en-us"), "current"), 1: ""))#</div>>
    }
}

/// View Task History: commits on the current branch, newest first; those from before the task started
/// are collapsed.
ClassMethod TaskHistoryView() [ Private ]
{
    Set sc = ..CurrentBranch(.branch)
    If $$$ISERR(sc) Do ..Notice(..Friendly(sc), "error") Quit
    Set sc = ..GitLab("GET", "/repository/commits", "ref_name="_..EncodePart(branch)_"&with_stats=true&per_page="_..#MAXROWS, , .commits)
    If $$$ISERR(sc) Do ..Notice(..Friendly(sc), "error") Quit
    Do ..CommitList(commits, $Get(^IRIS.HCC.SourceControl("TaskBase", branch)), 1, "")
}

/// Writes commit cards; the ones from <var>base</var> on go in a collapsed section. With
/// <var>restoreItem</var> each card gets a restore button for that item.
ClassMethod CommitList(commits As %DynamicArray, base As %String, stats As %Boolean, restoreItem As %String) [ Private ]
{
    If commits.%Size() = 0 &html<<div class="card muted">#($$$Text("Nothing has been saved here yet.", "HCCSourceControl", "en-us"))#</div>> Quit
    Set before = 0, count = 0
    Set iter = commits.%GetIterator()
    While iter.%GetNext(, .c) {
        If (base '= "") && (c.id = base) Set before = 1
        If before Set older($Increment(count)) = c Continue
        Do ..CommitCard(c, stats, restoreItem)
    }
    If count {
        &html<<details class="older"><summary>#($$$FormatText($$$Text("Show %1 version(s) from before this task started", "HCCSourceControl", "en-us"), count))#</summary>>
        For i = 1:1:count Do ..CommitCard(older(i), stats, restoreItem)
        &html<</details>>
    }
}

ClassMethod CommitCard(c As %DynamicObject, stats As %Boolean, restoreItem As %String) [ Private ]
{
    &html<<div class="card">>
    Do ..Byline(c."author_name", c."created_at")
    &html<<p class="message">#(..EscapeHTML(c.title))#</p>>
    If stats && $IsObject(c.stats) &html<<div class="stats">+#(+c.stats.additions)# / -#(+c.stats.deletions)#</div>>
    If restoreItem '= "" {
        &html<<form method="post" class="restore">>
        Do ..Hidden()
        &html<<input type="hidden" name="restore" value="commit:#(..EscapeHTML(c.id))#"><button class="secondary small" name="do" value="restore">#($$$Text("Put this version back", "HCCSourceControl", "en-us"))#</button></form>>
    }
    &html<</div>>
}

/// See What I've Changed: each unsaved edit next to the last saved version.
ClassMethod ChangesView() [ Private ]
{
    If ..DirtyList(.dirty) = 0 &html<<div class="card muted">#($$$Text("You have no unsaved changes.", "HCCSourceControl", "en-us"))#</div>> Quit
    Set sc = ..CurrentBranch(.branch)
    If $$$ISERR(sc) Do ..Notice(..Friendly(sc), "error") Quit
    Set ref = $Get(^IRIS.HCC.SourceControl("TaskHead", branch), branch)
    Set name = ""
    For {
        Set name = $Order(dirty(name))
        Quit:name=""
        &html<<div class="card"><h2>#(..EscapeHTML(name))#</h2>>
        If $Get(^IRIS.HCC.SourceControl("Item", name, "Deleted")) {
            &html<<p class="muted">#($$$Text("You deleted this item.", "HCCSourceControl", "en-us"))#</p></div>>
            Continue
        }
        Set saved = "", isNew = 1
        If $Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab")) {
            Set sc = ..FileAt(..GitLabPath(name), ref, .saved, , .exists)
            If $$$ISERR(sc) {
                Do ..Notice(..Friendly(sc), "error")
                &html<</div>>
                Continue
            }
            Set isNew = 'exists
        }
        Set sc = ..GetDocText(name, .mine)
        If $$$ISERR(sc) Set mine = ""
        If isNew {
            &html<<p class="muted">#($$$Text("This item is new: it has never been saved.", "HCCSourceControl", "en-us"))#</p>>
            &html<<div class="section">#($$$Text("Your version now:", "HCCSourceControl", "en-us"))#</div><pre class="code">#(..EscapeHTML($Extract(mine, 1, 20000)))#</pre></div>>
            Continue
        }
        Do ..ToLines(saved, .a), ..ToLines(mine, .b)
        Set n = ..DiffLines(.a, .b, .ops)
        Set hunks = 0, k = 1
        While k <= n {
            If $List(ops(k), 1) = " " Set k = k + 1 Continue
            Set old = "", new = ""
            While (k <= n) && ($List(ops(k), 1) '= " ") {
                If $List(ops(k), 1) = "-" { Set old = old_$Select(old '= "": $Char(10), 1: "")_$List(ops(k), 2) }
                Else { Set new = new_$Select(new '= "": $Char(10), 1: "")_$List(ops(k), 2) }
                Set k = k + 1
            }
            Set hunks = hunks + 1
            If hunks > 20 Continue
            &html<<div class="section">#($$$Text("Last saved version:", "HCCSourceControl", "en-us"))#</div><pre class="code">#($Select(old = "": "<span class='muted'>"_$$$Text("(nothing here)", "HCCSourceControl", "en-us")_"</span>", 1: ..EscapeHTML(old)))#</pre>>
            &html<<div class="section">#($$$Text("Your version now:", "HCCSourceControl", "en-us"))#</div><pre class="code">#($Select(new = "": "<span class='muted'>"_$$$Text("(removed)", "HCCSourceControl", "en-us")_"</span>", 1: ..EscapeHTML(new)))#</pre>>
        }
        If hunks = 0 &html<<p class="muted">#($$$Text("Saved again, but nothing in it is different from the last saved version.", "HCCSourceControl", "en-us"))#</p>>
        If hunks > 20 &html<<p class="muted">#($$$FormatText($$$Text("...and %1 more change(s).", "HCCSourceControl", "en-us"), hunks - 20))#</p>>
        &html<</div>>
    }
}

/// See Review Feedback: the review request's comments, oldest first, with a reply box.
ClassMethod FeedbackView() [ Private ]
{
    Set task = ..CurrentTask()
    If task = "" Do ..Notice(..Friendly($$$ERROR($$$HCCSourceControlNotOnTask)), "info") Quit
    Set sc = ..FindMergeRequest(task, .mr)
    If $$$ISERR(sc) Do ..Notice(..Friendly(sc), "error") Quit
    If '$IsObject(mr) Do ..Notice(..Friendly($$$ERROR($$$HCCSourceControlNotReviewed)), "info") Quit
    Set sc = ..GitLabList("/merge_requests/"_mr.iid_"/notes", "sort=asc&order_by=created_at", .notes)
    If $$$ISERR(sc) Do ..Notice(..Friendly(sc), "error") Quit
    Set shown = 0
    Set iter = notes.%GetIterator()
    While iter.%GetNext(, .note) {
        Continue:note.system
        Set shown = 1
        &html<<div class="card">>
        Do ..Byline(note.author.username, note."created_at")
        &html<<p class="message">#($Replace(..EscapeHTML(note.body), $Char(10), "<br>"))#</p></div>>
    }
    If 'shown &html<<div class="card muted">#($$$Text("No one has commented yet.", "HCCSourceControl", "en-us"))#</div>>
    &html<<form method="post">>
    Do ..Hidden()
    &html<<label class="label-strong" for="reply">#($$$Text("Type a reply", "HCCSourceControl", "en-us"))#</label><textarea id="reply" name="reply" rows="4"></textarea>
    <div class="buttons"><button class="primary" name="do" value="reply">#($$$Text("Post Reply", "HCCSourceControl", "en-us"))#</button> <button class="secondary" name="do" value="cancel">#($$$Text("Cancel", "HCCSourceControl", "en-us"))#</button></div></form>>
}

/// The conflicting item the page is about: the one asked for, or the first one waiting.
ClassMethod ConflictItem() As %String [ Private ]
{
    Set name = ..NormalizeName(%request.Get("item"))
    If (name '= "") && $Data(^IRIS.HCC.SourceControl("Conflict", name)) Quit name
    Quit $Order(^IRIS.HCC.SourceControl("Conflict", ""))
}

/// Resolve Conflicts: one item at a time.
ClassMethod ConflictView() [ Private ]
{
    Set name = ..ConflictItem()
    If name = "" {
        &html<<div class="card muted">#($$$Text("There is nothing left to sort out. Choose Save My Work when you are ready.", "HCCSourceControl", "en-us"))#</div>>
        Quit
    }
    Set mine = $Get(^IRIS.HCC.SourceControl("Conflict", name, "Mine"))
    Set left = ..ConflictCount()
    &html<<form method="post"><input type="hidden" name="item" value="#(..EscapeHTML(name))#">>
    &html<<input type="hidden" name="nonce" value="#(..EscapeHTML(..Nonce()))#">>
    If left > 1 &html<<p class="muted">#($$$FormatText($$$Text("%1 items need sorting out. This is one of them.", "HCCSourceControl", "en-us"), left))#</p>>
    If $Get(^IRIS.HCC.SourceControl("Conflict", name, "TheirsDeleted")) {
        &html<<p>#($$$FormatText($$$Text("You changed %1, but someone else deleted it. What do you want to do?", "HCCSourceControl", "en-us"), "<b>"_..EscapeHTML(name)_"</b>"))#</p>>
        &html<<div class="columns one"><div class="column"><div class="section">#($$$Text("Your version:", "HCCSourceControl", "en-us"))#</div>>
        If '..XmlColumn(mine) &html<<pre class="code">#(..EscapeHTML($Extract(mine, 1, 30000)))#</pre>>
        &html<</div></div>>
        &html<<div class="buttons"><button class="secondary" name="do" value="keep">#($$$Text("Keep mine (saved as new next time)", "HCCSourceControl", "en-us"))#</button> <button class="primary" name="do" value="delete">#($$$Text("Go along with the deletion", "HCCSourceControl", "en-us"))#</button> <button class="secondary" name="do" value="cancel">#($$$Text("Cancel", "HCCSourceControl", "en-us"))#</button></div></form>>
        Quit
    }
    Set theirs = $Get(^IRIS.HCC.SourceControl("Conflict", name, "Theirs"))
    &html<<p>#($$$FormatText($$$Text("Both you and someone else changed %1. Which version do you want to keep?", "HCCSourceControl", "en-us"), "<b>"_..EscapeHTML(name)_"</b>"))#</p>>
    Set diagram = ..XmlAlign(mine, theirs, .units, .m, .t, .mergeable)
    If diagram {
        If 'mergeable &html<<p class="muted">#(..Friendly($$$ERROR($$$HCCSourceControlMergeUnavailable)))#</p>>
        &html<<div class="columns"><div class="column"><div class="section">#($$$Text("Your version:", "HCCSourceControl", "en-us"))#</div>>
        For u = 1:1:units Do ..ConflictRow(u, units(u), "mine", .m, mergeable)
        &html<</div><div class="column"><div class="section">#($$$Text("Saved version:", "HCCSourceControl", "en-us"))#</div>>
        For u = 1:1:units Do ..ConflictRow(u, units(u), "theirs", .t, mergeable)
        &html<</div></div>>
    } Else {
        Do ..ToLines(mine, .a), ..ToLines(theirs, .b)
        Set n = ..DiffLines(.a, .b, .ops)
        Set lhs = "", rhs = ""
        For k = 1:1:n {
            Set type = $List(ops(k), 1), line = ..EscapeHTML($List(ops(k), 2))
            If type = " " Set lhs = lhs_line_$Char(10), rhs = rhs_line_$Char(10) Continue
            If type = "-" Set lhs = lhs_"<span class='hl'>"_line_"</span>"_$Char(10) Continue
            Set rhs = rhs_"<span class='hl'>"_line_"</span>"_$Char(10)
        }
        &html<<div class="columns"><div class="column"><div class="section">#($$$Text("Your version:", "HCCSourceControl", "en-us"))#</div><pre class="code">#(lhs)#</pre></div>>
        &html<<div class="column"><div class="section">#($$$Text("Saved version:", "HCCSourceControl", "en-us"))#</div><pre class="code">#(rhs)#</pre></div></div>>
        Set mergeable = 0
    }
    &html<<div class="buttons"><button class="secondary" name="do" value="mine">#($$$Text("Keep my version", "HCCSourceControl", "en-us"))#</button> <button class="secondary" name="do" value="theirs">#($$$Text("Use the saved version", "HCCSourceControl", "en-us"))#</button>>
    If mergeable &html< <button class="primary" name="do" value="merge">#($$$Text("Apply merge", "HCCSourceControl", "en-us"))#</button>>
    &html< <button class="secondary" name="do" value="cancel">#($$$Text("Cancel", "HCCSourceControl", "en-us"))#</button></div></form>>
}

/// One row of one side of the conflict diagram.
ClassMethod ConflictRow(u As %Integer, unit As %List, side As %String, ByRef rows, mergeable As %Boolean) [ Private ]
{
    Set type = $List(unit, 1)
    Set index = $List(unit, $Select(side = "mine": 2, 1: 3))
    Quit:index=""
    If type = "same" {
        &html<<div class="row">>
        Do ..XmlNode(rows(index))
        &html<</div>>
        Quit
    }
    If type = "changed" {
        &html<<div class="row changed">>
        Do ..XmlNode(rows(index), $Select(mergeable: u, 1: ""), side = "mine")
        &html<</div>>
        Quit
    }
    &html<<div class="row added">>
    Do ..XmlNode(rows(index))
    If mergeable &html<<div class="pick"><label><input type="checkbox" name="a#(u)#" value="1" checked> #($$$Text("Include this addition in the merged result", "HCCSourceControl", "en-us"))#</label></div>>
    &html<</div>>
}

/// Renders a document's XML rows as a diagram when it has any; returns whether it did.
ClassMethod XmlColumn(text As %String) As %Boolean [ Private ]
{
    Quit:'..XmlPart(text, , .xml) 0
    Quit:'..XmlRows(xml, .rows) 0
    For i = 1:1:rows {
        &html<<div class="row">>
        Do ..XmlNode(rows(i))
        &html<</div>>
    }
    Quit 1
}

/// Draws one XML element: its name as a pill, its attributes, then its children nested inside.
/// With <var>pick</var> (a unit number) the "Keep mine / Use saved" choice is drawn under the tag line.
ClassMethod XmlNode(xml As %String, pick As %String = "", checkMine As %Boolean = 0) [ Private ]
{
    If ..XmlElements(xml, 1, $Length(xml) + 1, .el) = 0 {
        &html<<pre class="code">#(..EscapeHTML($ZStrip(xml, "<>W")))#</pre>>
        Quit
    }
    Set e = el(1)
    Set tag = $Extract(xml, $List(e, 1) + 1, $List(e, 2) - 2)
    If $Extract(tag, *) = "/" Set tag = $Extract(tag, 1, *-1)
    &html<<div class="tagline"><span class="pill">#(..EscapeHTML($List(e, 5)))#</span>#(..Attributes(tag))#</div>>
    If pick '= "" {
        &html<<div class="pick"><label><input type="radio" name="c#(pick)#" value="mine"#($Select(checkMine: " checked", 1: ""))#> #($$$Text("Keep mine", "HCCSourceControl", "en-us"))#</label> <label><input type="radio" name="c#(pick)#" value="theirs"> #($$$Text("Use saved", "HCCSourceControl", "en-us"))#</label></div>>
    }
    Set from = $List(e, 2), to = $List(e, 3)
    Quit:from>=to
    Set nkids = ..XmlElements(xml, from, to, .kids)
    If nkids > 0 {
        &html<<div class="kids">>
        For k = 1:1:nkids Do ..XmlNode($Extract(xml, $List(kids(k), 1), $List(kids(k), 4) - 1))
        &html<</div>>
        Quit
    }
    Set text = $ZStrip($Extract(xml, from, to - 1), "<>W")
    If $Extract(text, 1, 9) = "<![CDATA[" Set text = $ZStrip($Extract(text, 10, *-3), "<>W")
    If text '= "" &html<<pre class="code inner">#(..EscapeHTML($ZConvert(text, "I", "XML")))#</pre>>
}

/// Attributes of a start tag as HTML: name="value" pairs, values decoded for reading.
ClassMethod Attributes(tag As %String) As %String [ Private ]
{
    Set out = ""
    Set matcher = ##class(%Regex.Matcher).%New("([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(""([^""]*)""|'([^']*)')", tag)
    While matcher.Locate() {
        Set value = matcher.Group(3)
        If $Extract(matcher.Group(2)) = "'" Set value = matcher.Group(4)
        Set out = out_" <span class=""an"">"_..EscapeHTML(matcher.Group(1))_"</span>=<span class=""av"">"""_..EscapeHTML($ZConvert(value, "I", "XML"))_"""</span>"
    }
    Quit out
}

/// View Document History: IRIS's own intermediate versions since the last sync, then every GitLab
/// commit that touched the item on this branch, each with a restore button.
ClassMethod DocumentHistoryView() [ Private ]
{
    Set name = ..NormalizeName(%request.Get("item"))
    If name = "" Do ..Notice($$$Text("Open a document first.", "HCCSourceControl", "en-us"), "info") Quit
    &html<<h2 class="item">#(..EscapeHTML(name))#</h2>>
    Set next = +$Get(^IRIS.HCC.SourceControl("History", name, "Next"), 1)
    Set first = +$Get(^IRIS.HCC.SourceControl("History", name, "First"), 1)
    If next > first {
        &html<<div class="section">#($$$Text("Kept by IRIS since your last save:", "HCCSourceControl", "en-us"))#</div>>
        For idx = next - 1:-1:first {
            Continue:'$Data(^IRIS.HCC.SourceControl("History", name, idx))
            &html<<div class="card">>
            Do ..Byline($$$Text("Local version", "HCCSourceControl", "en-us")_" "_(idx - first + 1), $Get(^IRIS.HCC.SourceControl("History", name, idx, "When")))
            &html<<form method="post" class="restore">>
            Do ..Hidden()
            &html<<input type="hidden" name="restore" value="local:#(idx)#"><button class="secondary small" name="do" value="restore">#($$$Text("Put this version back", "HCCSourceControl", "en-us"))#</button></form></div>>
        }
    }
    If '$Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab")) {
        If next '> first &html<<div class="card muted">#($$$Text("There is no history for this item yet.", "HCCSourceControl", "en-us"))#</div>>
        Quit
    }
    Set sc = ..CurrentBranch(.branch)
    If $$$ISERR(sc) Do ..Notice(..Friendly(sc), "error") Quit
    Set sc = ..GitLab("GET", "/repository/commits", "ref_name="_..EncodePart(branch)_"&path="_..EncodePart(..GitLabPath(name))_"&per_page="_..#MAXROWS, , .commits)
    If $$$ISERR(sc) Do ..Notice(..Friendly(sc), "error") Quit
    &html<<div class="section">#($$$Text("Saved versions:", "HCCSourceControl", "en-us"))#</div>>
    Do ..CommitList(commits, $Get(^IRIS.HCC.SourceControl("TaskBase", branch)), 0, name)
}

// ---------------------------------------------------------------------------------------------
// Pieces
// ---------------------------------------------------------------------------------------------

/// A status pill.
ClassMethod Badge(text As %String, kind As %String = "") As %String [ Private ]
{
    Quit "<span class=""badge"_$Select(kind '= "": " "_kind, 1: "")_""">"_..EscapeHTML(text)_"</span>"
}

/// Avatar with initials, who, and when.
ClassMethod Byline(who As %String, when As %String) [ Private ]
{
    Set when = $Translate($Extract(when, 1, 16), "T", " ")
    &html<<div class="byline"><span class="avatar">#(..EscapeHTML(..Initials(who)))#</span><b>#(..EscapeHTML(who))#</b> <span class="when">#(..EscapeHTML(when))#</span></div>>
}

/// Two letters for an avatar: the first letters of the first two words, else the first two letters.
ClassMethod Initials(who As %String) As %String [ Private ]
{
    Set words = $ListFromString($ZStrip($Translate(who, "._-", "   "), "<=>W"), " ")
    If $ListLength(words) > 1 Quit $ZConvert($Extract($List(words, 1))_$Extract($List(words, 2)), "U")
    Quit $ZConvert($Extract(who, 1, 2), "U")
}

ClassMethod Notice(text As %String, kind As %String = "ok") [ Private ]
{
    &html<<div class="notice #(kind)#">#($Replace(..EscapeHTML(text), $Char(10), "<br>"))#</div>>
}

ClassMethod Head(title As %String) [ Private ]
{
    &html<<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Cache-Control" content="no-cache, no-store"><meta http-equiv="Pragma" content="no-cache">
<title>#(..EscapeHTML(title))#</title>>
    Do ..Style()
    &html<</head><body><header><h1>#(..EscapeHTML(title))#</h1></header><main>>
}

ClassMethod Foot() [ Private ]
{
    &html<</main></body></html>>
}

ClassMethod Style() [ Private ]
{
    &html<<style>
:root { --bg:#f3f4f9; --bar:#4446a6; --card:#fff; --line:#e1e4ee; --text:#1f2937; --muted:#5b6478; --code:#eef2f8;
  --pill:#4446a6; --an:#4446a6; --av:#1f2937; --badge-bg:#eef1f7; --badge-line:#c9cfe0;
  --chg:#f1dc9e; --chg-line:#e2b93b; --chg-text:#6b4a00; --add:#b9e8c9; --add-line:#5cbf86; --add-text:#14532d; --hl:#f6e3a8; }
@media (prefers-color-scheme: dark) {
  :root { --bg:#121826; --bar:#6366d7; --card:#1f2937; --line:#374151; --text:#e5e7eb; --muted:#9ca3af; --code:#374151;
    --pill:#6366f1; --an:#818cf8; --av:#e5e7eb; --badge-bg:#273246; --badge-line:#4b5563;
    --chg:#f6d77a; --chg-line:#e8b923; --chg-text:#4a3300; --add:#8eeeb0; --add-line:#4ade80; --add-text:#14532d; --hl:#5b4a1d; }
}
* { box-sizing:border-box; }
body { margin:0; background:var(--bg); color:var(--text); font:14px/1.45 -apple-system, "Segoe UI", Helvetica, Arial, sans-serif; }
header { background:var(--bar); color:#fff; padding:16px 24px; }
header h1 { margin:0; font-size:20px; font-weight:700; }
main { max-width:912px; margin:32px auto; padding:0 16px; }
.card { display:block; background:var(--card); border:1px solid var(--line); border-radius:6px; padding:14px 16px; margin:0 0 13px; box-shadow:0 1px 2px rgba(0,0,0,.05); }
.card h2, h2.item { font-size:19px; margin:2px 0 14px; }
.choice { cursor:pointer; padding:16px; }
.choice input { margin:0 8px 0 0; vertical-align:middle; width:16px; height:16px; }
.name { font-weight:700; }
.muted { color:var(--muted); }
.label-strong { display:block; font-weight:700; margin:0 0 12px; }
.badge { display:inline-block; font-size:11px; font-weight:700; color:var(--muted); background:var(--badge-bg); border:1px solid var(--badge-line); border-radius:10px; padding:1px 7px; margin-left:4px; vertical-align:1px; }
.badge.current { color:var(--bar); border-color:var(--bar); }
.section { font-size:12px; font-weight:700; text-transform:uppercase; letter-spacing:.03em; color:var(--muted); margin:16px 0 10px; }
pre.code { background:var(--code); border:1px solid var(--line); border-radius:4px; padding:14px 16px; margin:0 0 6px; font:12px/1.6 Menlo, Consolas, monospace; white-space:pre-wrap; word-break:break-word; }
pre.code.inner { margin-top:8px; }
pre.code .hl { background:var(--hl); display:inline-block; width:100%; }
.byline { display:flex; align-items:center; gap:8px; }
.avatar { display:inline-flex; align-items:center; justify-content:center; width:28px; height:28px; border-radius:50%; background:var(--bar); color:#fff; font-size:11px; font-weight:700; }
.when { color:var(--muted); font-weight:700; font-size:12px; }
.message { margin:12px 0 0; }
.stats { border-top:1px solid var(--line); margin-top:14px; padding-top:12px; font-weight:700; font-size:12px; color:var(--muted); }
details.older { background:var(--code); border:1px solid var(--line); border-radius:6px; padding:12px 16px; margin-bottom:13px; }
details.older summary { cursor:pointer; font-weight:700; }
details.older[open] summary { margin-bottom:12px; }
.buttons { margin:22px 0; display:flex; gap:12px; flex-wrap:wrap; }
button { font-family:inherit; font-weight:700; font-size:14px; line-height:1; border-radius:4px; padding:12px 16px; cursor:pointer; }
button.primary { background:var(--bar); color:#fff; border:1px solid var(--bar); }
button.secondary { background:transparent; color:var(--bar); border:1px solid var(--bar); }
button.small { padding:7px 10px; font-size:12px; }
form.restore { margin-top:12px; }
textarea { width:100%; border:1px solid var(--line); border-radius:4px; padding:10px; font:inherit; background:var(--card); color:var(--text); }
.notice { border-radius:6px; padding:12px 16px; margin:0 0 18px; border:1px solid var(--line); background:var(--card); }
.notice.ok { border-left:4px solid #2f9e62; } .notice.info { border-left:4px solid var(--bar); }
.notice.warn { border-left:4px solid var(--chg-line); } .notice.error { border-left:4px solid #c0392b; }
.columns { display:grid; grid-template-columns:1fr 1fr; gap:24px; align-items:start; }
.columns.one { grid-template-columns:1fr; }
.column { background:var(--card); border:1px solid var(--line); border-radius:6px; padding:4px 16px 16px; }
.row { background:var(--code); border:1px solid var(--line); border-radius:4px; padding:10px 12px; margin:0 0 10px; font:12px/1.7 Menlo, Consolas, monospace; }
.row.changed { background:var(--chg); border-color:var(--chg-line); color:var(--chg-text); }
.row.added { background:var(--add); border-color:var(--add-line); color:var(--add-text); }
.row.changed .kids .tagline, .row.added .kids .tagline { color:var(--text); }
.pill { display:inline-block; background:var(--pill); color:#fff; font-weight:700; font-size:11px; border-radius:10px; padding:0 8px; margin-right:6px; }
.an { color:var(--an); } .av { color:var(--av); }
.row.changed .av, .row.added .av { color:inherit; }
.kids { margin:8px 0 0 26px; padding-left:12px; border-left:2px dotted var(--line); }
.kids .tagline { background:var(--card); border:1px solid var(--line); border-radius:4px; padding:8px 12px; margin-bottom:6px; }
.pick { border-top:1px dashed currentColor; margin-top:8px; padding-top:8px; font:700 12px/1.4 -apple-system, "Segoe UI", Helvetica, Arial, sans-serif; }
.pick label { margin-right:16px; cursor:pointer; }
.pick input { vertical-align:-2px; }
@media (max-width:700px) { .columns { grid-template-columns:1fr; } }
</style>>
}

}
