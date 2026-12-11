Include HCC.SourceControl.Errors

/// GitLab-backed source control for the InterSystems IRIS GUI editors, in non-technical language.
/// <p>Point a namespace's <b>SourceControlClass</b> at this class (see the README for the full setup).
/// It implements the <class>%Studio.Extension.Base</class> hook contract and the menu; the work itself is
/// done by <class>HCC.SourceControl.Utils</class>, and the screens that need more than a dialog are pages of
/// <class>HCC.SourceControl.UI</class>.</p>
Class HCC.SourceControl.Hooks Extends (%Studio.Extension.Base, HCC.SourceControl.Utils) [ Final, Hidden ]
{

/// The menu, grouped by how often you'd reach for it. Every item that could overwrite or discard the
/// open document has Save="100", so an unsaved buffer becomes a real, tracked save first.
XData Menu
{
<MenuBase>
<Menu Name="%SourceMenu" Type="0">
<MenuItem Name="SaveMyWork" Save="100"/>
<MenuItem Name="SeeWhatIveChanged" Save="100"/>
<MenuItem Name="UndoMyChanges" Save="100"/>
<MenuItem Name="GetChanges" Save="100"/>
<MenuItem Name="ShowCurrentState"/>
<MenuItem Separator="1"/>
<MenuItem Name="StartNewTask" Save="100"/>
<MenuItem Name="SwitchTask" Save="100"/>
<MenuItem Name="PutWorkAside" Save="100"/>
<MenuItem Name="ShareMyWorkForReview" Save="100"/>
<MenuItem Name="FinishTask" Save="100"/>
<MenuItem Name="RenameThisTask" Save="100"/>
<MenuItem Name="AbandonThisTask" Save="100"/>
<MenuItem Separator="1"/>
<MenuItem Name="WhosWorkingOnWhat"/>
<MenuItem Name="ViewTaskHistory"/>
<MenuItem Name="SeeReviewFeedback"/>
<MenuItem Separator="1"/>
<MenuItem Name="ViewDocumentHistory" Save="100"/>
</Menu>
</MenuBase>
}

/// Imports everything already on the default branch that is not tracked locally yet. Run once by an
/// administrator after the rest of the setup when the GitLab repository already has code in it. Safe to
/// re-run. Writes a short report to the current device.
ClassMethod SetUpFromGitLab() As %Status
{
    Set sc = ..DiscoverNewItems(.summary)
    If $$$ISERR(sc) {
        Write ..Friendly(sc), !
        Return sc
    }
    Write $$$FormatText($$$Text("Brought in %1 item(s) from the shared copy.", "HCCSourceControl", "en-us"), +$Get(summary("Changed"))), !
    If $Get(summary("Conflicts")) Write $$$FormatText($$$Text("%1 item(s) clash with local changes: choose Get Changes in an editor to sort them out.", "HCCSourceControl", "en-us"), summary("Conflicts")), !
    If $Get(summary("CompileErrors")) '= "" Write $$$Text("Some items did not compile:", "HCCSourceControl", "en-us"), " ", summary("CompileErrors"), !
    Return $$$OK
}

/// The user-visible label of a menu item.
ClassMethod Label(item As %String) As %String [ Private ]
{
    Return $Case(item,
        "SaveMyWork": $$$Text("Save My Work", "HCCSourceControl", "en-us"),
        "SeeWhatIveChanged": $$$Text("See What I've Changed", "HCCSourceControl", "en-us"),
        "UndoMyChanges": $$$Text("Undo My Changes", "HCCSourceControl", "en-us"),
        "GetChanges": $$$Text("Get Changes", "HCCSourceControl", "en-us"),
        "ShowCurrentState": $$$Text("Show Current State", "HCCSourceControl", "en-us"),
        "StartNewTask": $$$Text("Start New Task", "HCCSourceControl", "en-us"),
        "SwitchTask": $$$Text("Switch Task", "HCCSourceControl", "en-us"),
        "PutWorkAside": $$$Text("Put Work Aside", "HCCSourceControl", "en-us"),
        "ShareMyWorkForReview": $$$Text("Share My Work For Review", "HCCSourceControl", "en-us"),
        "FinishTask": $$$Text("Finish Task", "HCCSourceControl", "en-us"),
        "RenameThisTask": $$$Text("Rename This Task", "HCCSourceControl", "en-us"),
        "AbandonThisTask": $$$Text("Abandon This Task", "HCCSourceControl", "en-us"),
        "WhosWorkingOnWhat": $$$Text("Who's Working on What", "HCCSourceControl", "en-us"),
        "ViewTaskHistory": $$$Text("View Task History", "HCCSourceControl", "en-us"),
        "SeeReviewFeedback": $$$Text("See Review Feedback", "HCCSourceControl", "en-us"),
        "ViewDocumentHistory": $$$Text("View Document History", "HCCSourceControl", "en-us"),
        : item)
}

/// URL of one page of <class>HCC.SourceControl.UI</class>. The editors add Namespace, User and Document
/// themselves; Namespace is given here too for clients that do not.
ClassMethod PageURL(view As %String, extra As %String = "") As %String [ Private ]
{
    Return "/isc/studio/usertemplates/HCC.SourceControl.UI.cls?view="_view_"&Namespace="_..EncodePart($Namespace)_extra
}

/// Enables, disables and labels each menu item. Never calls GitLab: only local state is read.
Method OnMenuItem(MenuName As %String, InternalName As %String, SelectedText As %String, ByRef Enabled As %Boolean, ByRef DisplayName As %String) As %Status
{
    Set item = $Piece(MenuName, ",", 2)
    Quit:item="" $$$OK
    Set DisplayName = ..Label(item)
    Try {
        Do ..ScanOutside()
        Set name = ..NormalizeName(InternalName)
        Set onTask = (..CurrentTask() '= "")
        Set Enabled = $Case(item,
            "SaveMyWork": ..AnyDirty(),
            "SeeWhatIveChanged": ..AnyDirty(),
            "PutWorkAside": ..AnyDirty(),
            "UndoMyChanges": (name '= "") && ..IsDirty(name),
            "ShareMyWorkForReview": onTask,
            "FinishTask": onTask,
            "RenameThisTask": onTask,
            "AbandonThisTask": onTask,
            "SeeReviewFeedback": onTask,
            "ViewDocumentHistory": (name '= "") && (..HasHistory(name) || $Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab"))),
            : 1)
    } Catch {
        Set Enabled = 1
    }
    Quit $$$OK
}

/// Source control status of one item. Items are editable only by the namespace's owner.
Method GetStatus(InternalName As %String, ByRef IsInSourceControl As %Boolean, ByRef Editable As %Boolean, ByRef IsCheckedOut As %Boolean, ByRef UserCheckedOut As %String) As %Status
{
    Set name = ..NormalizeName(InternalName)
    Set IsInSourceControl = 0, Editable = 1, IsCheckedOut = 0, UserCheckedOut = ""
    Quit:'..IsTrackable(name) $$$OK
    Set IsInSourceControl = +$Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab"))
    Set Editable = $$$ISOK(..CheckOwner())
    If ..IsDirty(name) Set IsCheckedOut = 1, UserCheckedOut = ..Owner()
    Quit $$$OK
}

/// A save is a change: only the owner may make it.
Method OnBeforeSave(InternalName As %String, Location As %String = "", Object As %RegisteredObject = {$$$NULLOREF}) As %Status
{
    Set name = ..NormalizeName(InternalName)
    Quit:..Suppressed()||'..IsTrackable(name) $$$OK
    Quit ..CheckOwner()
}

/// Records a real edit: the item has unsaved changes, and a snapshot goes into its local history.
Method OnAfterSave(InternalName As %String, Object As %RegisteredObject = {$$$NULLOREF}) As %Status
{
    Set name = ..NormalizeName(InternalName)
    Quit:..Suppressed()||'..IsTrackable(name) $$$OK
    Quit ..MarkEdited(name)
}

/// Compiling a class can rewrite its storage definition: that is a change too.
Method OnAfterStorage(InternalName As %String, Location As %String = "") As %Status
{
    Set name = ..NormalizeName(InternalName)
    Quit:..Suppressed()||'..IsTrackable(name) $$$OK
    Set ^IRIS.HCC.SourceControl("Item", name, "Dirty") = 1
    Quit $$$OK
}

/// A deletion is a change: only the owner may make it.
Method OnBeforeDelete(InternalName As %String) As %Status
{
    Set name = ..NormalizeName(InternalName)
    Quit:..Suppressed()||'..IsTrackable(name) $$$OK
    Quit ..CheckOwner()
}

/// Records a local deletion, to be pushed with the next save.
Method OnAfterDelete(InternalName As %String) As %Status
{
    Set name = ..NormalizeName(InternalName)
    Quit:..Suppressed()||'..IsTrackable(name) $$$OK
    Do ..MarkDeleted(name)
    Quit $$$OK
}

/// Menu selections, and the owner check on connecting to the namespace or creating a document.
Method UserAction(Type As %Integer, Name As %String, InternalName As %String, SelectedText As %String, ByRef Action As %String, ByRef Target As %String, ByRef Msg As %String, ByRef Reload As %Boolean) As %Status
{
    Set Action = 0, Target = "", Msg = "", Reload = 0
    Set name = ..NormalizeName(InternalName)
    Try {
        If Type = 1 {
            ; 1 = new document, 5 = connected to the namespace: say at once when this user may not change anything
            If (Name = 1) || (Name = 5) {
                Set sc = ..CheckOwner()
                If $$$ISERR(sc) Set Action = 6, Target = ..Friendly(sc)
            }
            Quit
        }
        Set item = $Piece(Name, ",", 2)
        Do ..ScanOutside(1)
        If $ListFind($ListBuild("SeeWhatIveChanged", "SwitchTask", "WhosWorkingOnWhat", "ViewTaskHistory", "SeeReviewFeedback", "ViewDocumentHistory"), item) {
            Set Action = 2
            Set Target = ..PageURL($Case(item, "SeeWhatIveChanged": "changes", "SwitchTask": "switchtask", "WhosWorkingOnWhat": "who", "ViewTaskHistory": "history", "SeeReviewFeedback": "feedback", : "documenthistory"), $Select(item = "ViewDocumentHistory": "&item="_..EncodePart(name), 1: ""))
            Quit
        }
        If item = "ShowCurrentState" {
            Set Action = 6, Target = ..CurrentStateText()
            Quit
        }
        ; everything below changes something
        Set sc = ..CheckOwner()
        If $$$ISERR(sc) {
            Set Action = 6, Target = ..Friendly(sc)
            Quit
        }
        Set task = ..CurrentTask()
        If item = "SaveMyWork" {
            If '..AnyDirty() Set Action = 6, Target = ..Friendly($$$ERROR($$$HCCSourceControlNothingToSave)) Quit
            Set sc = ..Overlaps(.warning)
            Set Action = 7, Msg = ""
            Set Target = $$$Text("Describe what you changed:", "HCCSourceControl", "en-us")
            If warning '= "" Set Target = warning_$Char(10,10)_Target
        } ElseIf item = "UndoMyChanges" {
            Set Action = 1
            If $Get(^IRIS.HCC.SourceControl("Item", name, "OnGitLab")) {
                Set Target = $$$FormatText($$$Text("Throw away your unsaved changes to %1 and go back to the last saved version?", "HCCSourceControl", "en-us"), name)
            } Else {
                Set Target = $$$FormatText($$$Text("%1 has never been saved, so undoing your changes removes it. Remove it?", "HCCSourceControl", "en-us"), name)
            }
        } ElseIf item = "GetChanges" {
            Set sc = ..DoGetChanges(.summary)
            If $$$ISERR(sc) Set Action = 6, Target = ..Friendly(sc) Quit
            If summary("Conflicts") > 0 {
                Set Action = 2, Target = ..PageURL("conflict")
            } Else {
                Set Action = 6, Target = ..ChangesText(.summary)
            }
            Set Reload = (name '= "") && $Data(summary("Names", name))
        } ElseIf item = "StartNewTask" {
            Set Action = 7, Msg = ""
            Set Target = $$$Text("Name your new task:", "HCCSourceControl", "en-us")
            If (task = "") && ..AnyDirty() Set Target = Target_$Char(10)_$$$Text("Your unsaved changes come with you into the new task.", "HCCSourceControl", "en-us")
        } ElseIf item = "PutWorkAside" {
            If '..AnyDirty() Set Action = 6, Target = ..Friendly($$$ERROR($$$HCCSourceControlNothingToSave)) Quit
            Set sc = ..Overlaps(.warning)
            If warning '= "" {
                Set Action = 1, Target = warning_$Char(10,10)_$$$Text("Put your work aside anyway?", "HCCSourceControl", "en-us")
                Quit
            }
            Set Action = 6, Target = ..DoPutAside()
        } ElseIf item = "ShareMyWorkForReview" {
            If task = "" Set Action = 6, Target = ..Friendly($$$ERROR($$$HCCSourceControlNotOnTask)) Quit
            Set sc = ..Overlaps(.warning)
            If warning '= "" {
                Set Action = 1, Target = warning_$Char(10,10)_$$$Text("Share your work for review anyway?", "HCCSourceControl", "en-us")
                Quit
            }
            Set Action = 6, Target = ..DoShare()
        } ElseIf item = "FinishTask" {
            If task = "" Set Action = 6, Target = ..Friendly($$$ERROR($$$HCCSourceControlNotOnTask)) Quit
            Set Action = 1
            Set Target = $$$FormatText($$$Text("Finish the task ""%1""? Your work is shared for review if it is not already, then added to the general work, and you go back to general work.", "HCCSourceControl", "en-us"), ..TaskTitle(task))
        } ElseIf item = "RenameThisTask" {
            If task = "" Set Action = 6, Target = ..Friendly($$$ERROR($$$HCCSourceControlNotOnTask)) Quit
            Set Action = 7, Msg = ..TaskTitle(task)
            Set Target = $$$Text("New name for this task:", "HCCSourceControl", "en-us")
            Set sc = ..FindMergeRequest(task, .mr)
            If $$$ISOK(sc) && $IsObject(mr) Set Target = Target_$Char(10)_$$$Text("Its review request will be closed; share it for review again afterwards.", "HCCSourceControl", "en-us")
        } ElseIf item = "AbandonThisTask" {
            If task = "" Set Action = 6, Target = ..Friendly($$$ERROR($$$HCCSourceControlNotOnTask)) Quit
            Set Action = 1
            Set Target = $$$FormatText($$$Text("Permanently delete the task ""%1"" and everything saved to it that has not been finished? Anything that only exists in this task is deleted too. This cannot be undone.", "HCCSourceControl", "en-us"), ..TaskTitle(task))
        }
    } Catch ex {
        Set Action = 6, Target = ..Friendly(ex.AsStatus())
    }
    Quit $$$OK
}

/// The answer to a dialog opened by <method>UserAction</method>. Answer 1 = Yes/OK.
Method AfterUserAction(Type As %Integer, Name As %String, InternalName As %String, Answer As %Integer, Msg As %String = "", ByRef Reload As %Boolean) As %Status
{
    Set Reload = 0
    Quit:(Type'=0)||(Answer'=1) $$$OK
    Set item = $Piece(Name, ",", 2)
    Set name = ..NormalizeName(InternalName)
    Set sc = $$$OK
    Try {
        Do ..ScanOutside(1)
        If item = "SaveMyWork" {
            Set sc = ..SaveWork(Msg, .count)
            If $$$ISOK(sc) Write $$$FormatText($$$Text("Your work is saved (%1 item(s)).", "HCCSourceControl", "en-us"), count), !
        } ElseIf item = "UndoMyChanges" {
            Set sc = ..UndoItem(name)
            If $$$ISOK(sc) Set Reload = 1 Write $$$Text("Your unsaved changes were thrown away.", "HCCSourceControl", "en-us"), !
        } ElseIf item = "StartNewTask" {
            Set sc = ..StartTask(Msg, .summary)
            If $$$ISOK(sc) {
                Set Reload = 1
                Write $$$FormatText($$$Text("You are now working on the task ""%1"".", "HCCSourceControl", "en-us"), ..TaskTitle(..CurrentTask())), !
                If $Get(summary("Conflicts")) Write $$$Text("Some of your unsaved changes clash: choose Get Changes to sort them out.", "HCCSourceControl", "en-us"), !
            }
        } ElseIf item = "PutWorkAside" {
            Write ..DoPutAside(), !
        } ElseIf item = "ShareMyWorkForReview" {
            Write ..DoShare(), !
        } ElseIf item = "FinishTask" {
            Set title = ..TaskTitle(..CurrentTask())
            Set sc = ..FinishTask(.summary)
            If $$$ISOK(sc) Set Reload = 1 Write $$$FormatText($$$Text("The task ""%1"" is finished. You are back to general work.", "HCCSourceControl", "en-us"), title), !
        } ElseIf item = "RenameThisTask" {
            Set sc = ..RenameTask(Msg)
            If $$$ISOK(sc) Write $$$FormatText($$$Text("The task is now called ""%1"".", "HCCSourceControl", "en-us"), ..TaskTitle(..CurrentTask())), !
        } ElseIf item = "AbandonThisTask" {
            Set title = ..TaskTitle(..CurrentTask())
            Set sc = ..AbandonTask(.summary)
            If $$$ISOK(sc) Set Reload = 1 Write $$$FormatText($$$Text("The task ""%1"" was deleted. You are back to general work.", "HCCSourceControl", "en-us"), title), !
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

/// Put Work Aside, returning the sentence to show.
Method DoPutAside() As %String [ Private ]
{
    Set sc = ..PutAside($$$Text("put aside", "HCCSourceControl", "en-us"))
    Quit:$$$ISERR(sc) ..Friendly(sc)
    Quit $$$Text("Your work-in-progress is put aside. It is safe, and the task stays open.", "HCCSourceControl", "en-us")
}

/// Share My Work For Review, returning the sentence to show.
Method DoShare() As %String [ Private ]
{
    Set sc = ..ShareForReview(.mr)
    Quit:$$$ISERR(sc) ..Friendly(sc)
    Quit $$$FormatText($$$Text("Your task is shared for review. Reviewers can find it here: %1", "HCCSourceControl", "en-us"), mr."web_url")
}

/// Show Current State.
Method CurrentStateText() As %String [ Private ]
{
    Set task = ..CurrentTask()
    If task = "" {
        Set text = $$$Text("You are on general work (no task in progress).", "HCCSourceControl", "en-us")
    } Else {
        Set text = $$$FormatText($$$Text("You are working on the task ""%1"".", "HCCSourceControl", "en-us"), ..TaskTitle(task))
    }
    Set count = ..DirtyList(.dirty)
    If count = 0 {
        Set text = text_$Char(10)_$$$Text("Everything is saved.", "HCCSourceControl", "en-us")
    } Else {
        Set text = text_$Char(10)_$$$FormatText($$$Text("You have unsaved changes in %1 item(s):", "HCCSourceControl", "en-us"), count)
        Set name = ""
        For {
            Set name = $Order(dirty(name))
            Quit:name=""
            Set text = text_$Char(10)_"  - "_name_$Select($Get(^IRIS.HCC.SourceControl("Item", name, "Deleted")): " "_$$$Text("(deleted)", "HCCSourceControl", "en-us"), 1: "")
        }
    }
    If ..ConflictCount() Set text = text_$Char(10)_$$$Text("Some changes clash with work done elsewhere: choose Get Changes to sort them out.", "HCCSourceControl", "en-us")
    Set owner = ..Owner()
    If $ZConvert(owner, "L") '= $ZConvert($Username, "L") Set text = text_$Char(10)_$$$FormatText($$$Text("This namespace is assigned to %1, so you can look but not change anything.", "HCCSourceControl", "en-us"), $Select(owner = "": $$$Text("no one", "HCCSourceControl", "en-us"), 1: owner))
    Quit text
}

/// The result of Get Changes.
Method ChangesText(ByRef summary) As %String [ Private ]
{
    If '$Get(summary("Changed")) Quit $$$Text("You already have the latest version.", "HCCSourceControl", "en-us")
    Set text = $$$FormatText($$$Text("Got the latest version: %1 item(s) updated.", "HCCSourceControl", "en-us"), summary("Changed"))
    If $Get(summary("CompileErrors")) '= "" Set text = text_$Char(10)_$$$Text("Some of them did not compile:", "HCCSourceControl", "en-us")_" "_summary("CompileErrors")
    Quit text
}

}
