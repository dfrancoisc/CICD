/// Test-only: exposes HCC.SourceControl.Utils' private engine methods to the test driver.
/// Not part of the product; never install it outside a test namespace.
Class HCCSCTests.Probe Extends HCC.SourceControl.Utils
{

/// The overlap warning Save My Work would show now.
ClassMethod OverlapText() As %String
{
    Set sc = ..Overlaps(.warning)
    If $$$ISERR(sc) Quit "ERROR: "_$System.Status.GetErrorText(sc)
    Quit warning
}

/// Runs the scan for changes made outside the editors now.
ClassMethod Scan()
{
    Do ..ScanOutside(1)
}

/// GitLab path for an internal name, and back.
ClassMethod RoundTrip(name As %String) As %String
{
    Set path = ..PathForInternalName(name)
    Quit path_" -> "_..InternalNameForPath(path)
}

/// Branch name for a task title, and the title shown for it.
ClassMethod Title(title As %String) As %String
{
    Set branch = ..BranchForTitle(title)
    Quit branch_" -> "_..TaskTitle(branch)
}

/// Merge of two versions with choices "u=mine|theirs|0|1,..."; returns the merged text or the error.
ClassMethod Merge(mine As %String, theirs As %String, picks As %String = "") As %String
{
    For i = 1:1:$Length(picks, ",") {
        Set p = $Piece(picks, ",", i)
        Continue:p=""
        Set choices(+$Piece(p, "=")) = $Piece(p, "=", 2)
    }
    Set sc = ..XmlMerge(mine, theirs, .choices, .merged)
    If $$$ISERR(sc) Quit "ERROR: "_$System.Status.GetErrorText(sc)
    Quit merged
}

}
