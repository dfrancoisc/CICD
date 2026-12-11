# HCC.SourceControl

A GitLab-backed source control integration for InterSystems IRIS GUI editors, for
non-technical users. Git/GitLab terms are never shown -- the UI speaks non-technical language
("save my work", "start new task", ...). GitLab is the single source of truth: no local
working copy; every save is a direct GitLab REST call, tracked via a small set of IRIS
globals.

Requires InterSystems IRIS, IRIS for Health or Health Connect 2026.3 or later (the editors'
source control menu goes through `%Atelier_v1_Utils.Extension_*` and
`%Api.InteropEditors.Utils.CallSourceControlCallback`), and GitLab CE/EE with REST API v4.

| Conflict resolution | Switch Task |
|---|---|
| ![Resolve Conflicts](docs/img/conflict.png) | ![Switch Task](docs/img/switchtask.png) |

## Repository layout

| Path | What it is |
|---|---|
| `src/HCC/SourceControl/` | The three classes (UDL). |
| `HCCSourceControl-en.xml` | Error messages, domain `HCCSourceControl` (import before compiling -- see Admin setup, step 1). |
| `scripts/install.sh`, `scripts/hccscinstall.mac` | Runs Admin setup steps 1-6 against a namespace in a running IRIS container. |
| `scripts/ci-compile.sh` | Compiles everything in a running IRIS container (used by CI; works locally too). |
| `tests/` | Test driver and demo classes (see Testing). Never install them outside a test namespace. |
| `.github/workflows/ci.yml` | Compiles the classes in an IRIS for Health community container on every push and pull request (checked on 2026.1 and 2026.3). |
| `docs/img/` | Screens the UI is built to match. |

## Quick install (container)

`scripts/install.sh` performs Admin setup steps 1-6 below in one go, for one namespace of a
running IRIS container. It is safe to re-run.

```bash
export HCCSC_GITLAB=gitlab.example.com        # host[:port], no scheme
export HCCSC_PROJECT=1234                      # numeric id, or group%2Fproject
export HCCSC_SSL=HCCSourceControl              # IRIS SSL configuration name
export HCCSC_TOKEN_FILE=/secure/gitlab.token   # GitLab access token; deleted from the container after use
export HCCSC_CA_FILE=/secure/gitlab-ca.pem     # optional: CA of a private GitLab certificate
scripts/install.sh <container> <namespace> <owner-username>
```

The token is copied into the container only long enough to be written to the `%Wallet`; it is
never stored in a global, a file in the repository or the install log. Step 7 (importing code
already on GitLab) is left to the administrator.

## Testing

`tests/hccscdrive.mac` drives the hooks through the same server entry points the editors use:
the `%Atelier_v1_Utils.Extension_GetMenus/UserAction/AfterUserAction` queries for menus and
dialogs, `%Api.InteropEditors.Utils.CallSourceControlCallback` for saves, and
`HCC.SourceControl.UI` with a stand-in `%request` to render pages to `/tmp/hccsc-pages`.
`tests/demo/` holds a small DTL (`HCCSCDemo.PatientIntakeToAdmission`) and its message classes;
`tests/Probe.cls` exposes a few private engine methods.

```objectscript
Do $System.OBJ.Load("/path/to/tests/hccscdrive.mac", "ck")
Do menu^hccscdrive("HCCSCDemo.PatientIntakeToAdmission.CLS")
Set ok = $$savefile^hccscdrive("HCCSCDemo.Intake", "/path/to/tests/demo/Intake.cls")
Do after^hccscdrive("SaveMyWork", "", 1, "Add the intake form")
Do after^hccscdrive("StartNewTask", "", 1, "Patient Intake DTL Fix")
Do page^hccscdrive("conflict")
Do state^hccscdrive()
```

Scenarios verified against GitLab CE 19.6 on IRIS for Health 2026.3: first save of new items;
Start New Task; saves on a task; overlap warning on Save My Work and Put Work Aside; Share My
Work For Review; reviewer comment and reply; a teammate's commit on the same task clashing with
an unsaved edit (Save My Work refused, conflict page, per-row merge, save of the merge); Finish
Task merged and blocked by a clash; Rename; Undo; delete plus a new item, then Abandon (deleted
item restored, new item removed); Switch Task to a teammate's task and back; Get Changes of a
new file; SetUpFromGitLab and its re-run; refusals for a user who is not the namespace owner.

## Architecture

| Class | Role |
|---|---|
| `HCC.SourceControl.Hooks` | Implements the `%Studio.Extension.Base` hook contract (`GetStatus`, `OnBeforeSave`, `UserAction`, ...) and the non-technical-language menu. The class an admin points `SourceControlClass` at. |
| `HCC.SourceControl.Utils` | The shared GitLab/local-state engine. Every member is a `Private ClassMethod` -- no instance state. `Hooks` and `UI` list it as a secondary superclass to call via `..name`; nothing outside that hierarchy can. |
| `HCC.SourceControl.UI` | A `%CSP.Page` for screens needing more than a simple dialog (Switch Task, View Task History, See What I've Changed, Who's Working on What, See Review Feedback, View Document History, conflict resolution). Served from `/isc/studio/usertemplates`. Plain HTML forms, no JavaScript. |

All three classes are `[ Hidden ]`; `Hooks` and `UI` are also `[ Final ]`.

### Changes made outside an editor

Source control hooks run only when an editor saves or deletes a document. Classes written any
other way -- `%Dictionary` objects, `$System.OBJ.Load`, an AI agent such as the Agentic
Integration Builder -- never reach `OnAfterSave`. `Utils::ScanOutside()` catches them: before a
menu is built (at most once every 5 seconds), before and after each menu action, and when a web
page opens, it lists the namespace's `cls`, `mac`, `inc`, `lut`, `hl7` and `x12` documents with
`%Library.RoutineMgr:StudioOpenDialog` and compares them with what source control knows:

- an item saved to GitLab whose text no longer matches the SHA-1 fingerprint stored when it was
  last synced is marked changed;
- an item source control has never seen, and that did not exist when the first scan took its
  baseline, is marked new;
- an item saved to GitLab that no longer exists is marked deleted.

The first scan in a namespace only records a baseline, so installing into a namespace that is
already full of code does not mark everything as new.

## Admin setup

Required, in order:

1. **Import the error message file, then generate its include file.** `HCCSourceControl-en.xml`
   (domain `HCCSourceControl`) must be imported into the Message Dictionary of every namespace
   *before* compiling these classes. The `$$$xxx` macros `Hooks.cls`/`Utils.cls` use in
   `$$$ERROR(...)` calls aren't resolved from the dictionary directly -- they're compile-time
   `#define` constants that `GenerateInclude()` writes out from it, which both classes pull in
   via `Include HCC.SourceControl.Errors`. No literal fallback (unlike `$$$Text` -- see
   Localization, which really does resolve at runtime), so compilation fails outright until the
   include file exists.

   ```objectscript
   Set $Namespace = "<namespace name>"
   Do ##class(%MessageDictionary).Import("/path/to/HCCSourceControl-en.xml")
   Do ##class(%MessageDictionary).GenerateInclude("HCC.SourceControl.Errors", "-d", "HCCSourceControl", 1)
   ```

2. **Map the HCC.SourceControl package to the %ALL pseudonamespace**

3. **Enable the source control class.** Set the namespace's `SourceControlClass` to
   `HCC.SourceControl.Hooks` (System Administration > Configuration > Additional Settings >
   Source Control) for every namespace syncing with GitLab.

4. **Assign the namespace's owner.** One developer per namespace, enforced: every mutating
   operation fails for anyone but the assigned owner (or if none is assigned). Read-only views
   stay open to any user.

   ```objectscript
   Set ^%SYS("HCCSourceControl", "<namespace name>") = "<username>"
   ```

5. **Set the six GitLab/behavior settings.** Each can be set two ways -- see
   `Utils::RequiredSetting()`:
   - Once, shared by every namespace: `Set ^%SYS("HCCSourceControl", "<Name>") = "<value>"`
   - Or per-namespace, overriding just that one: `Set ^SYS("HCCSourceControl", "<Name>") = "<value>"`

   No built-in defaults -- if neither form is set, the first operation that needs it fails
   with "Contact your administrator" rather than guessing. It is recommended to set all but
   `LocalHistoryLimit` once for all namespaces.

   | Name | Meaning | Example |
   |---|---|---|
   | `GitLabBaseURL` | Hostname of the GitLab instance, optionally with `:port`. Always HTTPS; no scheme or path. | `gitlab.example.com` |
   | `GitLabProjectID` | The GitLab project ID -- numeric, or URL-encoded `group%2Fproject`. | `1234` |
   | `SSLConfiguration` | An existing IRIS SSL configuration name. | `""` |
   | `WalletCollection` | The `%Wallet` collection holding the GitLab access token secrets, one secret per namespace. | `%HCC_SourceControl` |
   | `DefaultBranch` | The GitLab branch that means "no task in progress". | `main` |
   | `LocalHistoryLimit` | Snapshots kept per document between syncs before the oldest are dropped. | `25` |

6. **Create the GitLab access token secret** in the `%Wallet`, in the collection named by
   `WalletCollection` above, under a secret named for the namespace:

   ```objectscript
   Do ##class(%Wallet.KeyValue).Create(^%SYS("HCCSourceControl", "WalletCollection")_".<namespace name>", {
      "Secret": {"token": "<the GitLab access token>"},
      "AllowedHosts": ($ListBuild($Piece(^%SYS("HCCSourceControl", "GitLabBaseURL"), ":", 1))),
      "Usage": ["HTTP"],
      "RequireTLS": true
   })
   ```

   The `token` field must hold the raw value GitLab's `PRIVATE-TOKEN` header expects -- a
   personal, project, or group token works directly, no `Bearer ` prefix. `PRIVATE-TOKEN` is
   used instead of `Authorization: Bearer` because `%Net.HttpRequest.UseSecret`'s `header`
   scheme copies the value verbatim, with no way to add a prefix.

7. **If the GitLab repository already has code in it** (e.g. this namespace, or even this
   IRIS instance, is being set up after the repository already existed), run this once, after
   the rest of the checklist above, to import everything already on the default branch. Safe
   to re-run -- it only imports whatever isn't tracked locally yet.

   ```objectscript
   Do ##class(HCC.SourceControl.Hooks).SetUpFromGitLab()
   ```

8. **Configure GitLab to always use LF line endings, never CRLF.** Add a `.gitattributes`
   file at the repository root:

   ```gitattributes
   * text eol=lf
   ```

## User-visible surface

### GUI editor menu (`%SourceMenu`)

Grouped by how often you'd reach for them, with a separator between each group:

| Menu item | Enabled when | What it does |
|---|---|---|
| **Save My Work** | there are unsaved changes | Records your changes under a description you type in. No limit on saves. Warns first if what you're saving overlaps with another open task. |
| **See What I've Changed** | there are unsaved changes | Shows each unsaved edit next to the last saved version, before you commit to saving. |
| **Undo My Changes** | the open item has unsaved changes | Throws away your unsaved changes to the item you have open and restores the last saved version. |
| **Get Changes** | always | Pulls in the latest version of your current task, including any files that showed up on the branch some other way (a teammate's push, GitLab's own UI). Sends you to the conflict page if anything you changed also changed on GitLab -- or if something you changed (or kept history for) was deleted on GitLab entirely. |
| **Show Current State** | always | Tells you what task you're on and whether you have unsaved changes. |
| *(separator)* | | |
| **Start New Task** | always | Names and begins a new task (a new GitLab branch off the default branch) and switches to it. |
| **Switch Task** | always | Opens a page listing every other open task in the project (not just yours), plus an option to step back to general work if you're currently on one, and switches to whichever you pick. |
| **Put Work Aside** | there are unsaved changes | Saves your work-in-progress without marking the task finished. Warns on overlap, same as Save My Work. |
| **Share My Work For Review** | you're on a task | Saves anything unsaved, then opens (or reuses) a merge request for a teammate to review. Warns on overlap, same as Save My Work. |
| **Finish Task** | you're on a task | Shares the task for review if needed, then once merged, closes it out and returns you to general work. If GitLab can't merge it automatically (e.g. it conflicts with something already merged elsewhere), you get a clear reason instead of a technical error -- the task stays open so you can retry or get help. |
| **Rename This Task** | you're on a task | Renames the task you're on. GitLab has no "rename a branch" op, so this creates a new branch at the same commit and deletes the old one; an existing review request is closed, not carried over. |
| **Abandon This Task** | you're on a task | Permanently deletes the task and everything saved to it that hasn't been merged -- including deleting outright any item that only ever existed within this task. Cannot be undone. |
| *(separator)* | | |
| **Who's Working on What** | always | Lists every open task across the project and whether it's waiting on review. |
| **View Task History** | always | Shows commits on your current task's branch, newest first -- commits from before the task started are collapsed by default. |
| **See Review Feedback** | you're on a task | Shows a reviewer's comments on your task, oldest to newest, with a reply box. Only has anything to show (or reply to) once the task's been shared for review. |
| *(separator)* | | |
| **View Document History** | the open item has local history or has ever been pushed to GitLab | Lists every intermediate version IRIS has kept for this item since its last GitLab sync, plus every GitLab commit that's touched the item on the current task's branch (commits from before the task started are collapsed by default) -- each with its own restore option. |

Every item that could overwrite/discard the open document (everything except Show Current
State, View Task History, Who's Working on What, See Review Feedback) has `Save="100"`, flushing
any unsaved buffer to IRIS first -- so the edit is captured as a real, tracked save before
anything can discard it.

Beyond the menu, connecting to a namespace and creating a new document also trigger the same
owner check automatically -- both show the "Contact your administrator" alert immediately,
rather than waiting for the first save.

### Web pages (`HCC.SourceControl.UI`)

| `view=` | Page |
|---|---|
| `switchtask` | Switch Task -- list of open tasks, with a form to switch |
| `history` | View Task History -- past commits on the current task's branch, newest first (commits from before the task started are collapsed by default) |
| `changes` | See What I've Changed -- before/after for every dirty item |
| `who` | Who's Working on What -- every open task and its review status |
| `feedback` | See Review Feedback -- merge request comments, plus a reply form |
| `conflict` | Conflict resolution -- one conflicting item at a time, pick "mine" or "theirs" for the whole item. For DTL/BPL/Rule/Production (and any other document that's pure XML, or a class with an XData block) both sides render as a graphical diagram instead of raw XML, with per-row highlighting for what changed or was only added on one side; an "Apply merge" option lets you pick a side per differing row instead of taking one side wholesale, as long as everything outside the diffed XML is identical between the two copies (otherwise merge is unavailable and it's whole-item "mine"/"theirs" only). If the item was deleted on GitLab entirely rather than changed, the choice is "keep mine" (saved as new next time) or "go along with the deletion" instead. |
| `documenthistory` | View Document History -- local snapshots plus GitLab commits, each with a restore form, for one item |

## File layout in GitLab

`Utils::PathForInternalName()` computes an IRIS document name's GitLab path from the name
alone: the last `.`-segment is the extension, the one before it the base name, and everything
earlier (the package) becomes nested directories under `src/`:

- `HCC.SourceControl.Hooks.cls` -> `src/HCC/SourceControl/Hooks.cls`
- `MyRoutine.mac` -> `src/MyRoutine.mac`

`Utils::InternalNameForPath()` is the inverse, used by `DiscoverNewItems()` to pick up files
that reached GitLab some other way than through this tool -- a path not under `src/` (a
README, a CI config, ...) maps to `""` and is skipped. It always normalizes the extension to
uppercase, since that's the internal name's own convention -- which means it's lossy: it can't
tell you whether the file's real extension on GitLab was upper-, lower-, or mixed-case.

GitLab paths are case-sensitive, so that lost case information matters. Nothing at runtime
calls `PathForInternalName()` directly to find an *existing* item's path -- that's
`Utils::GitLabPath()`, which returns the item's real, already-established path
(`^IRIS.HCC.SourceControl("Item", internalName, "Path")`, see below) if one's known, and only
falls back to recomputing one via `PathForInternalName()` for an item never yet linked to
GitLab at all.

## Global data structures

### `^IRIS.HCC.SourceControl(...)` -- namespace-local working state

| Global | Meaning |
|---|---|
| `^IRIS.HCC.SourceControl("Task")` | Current branch name. Absent means the default branch (no task in progress). |
| `^IRIS.HCC.SourceControl("SuppressDirty")` | Boolean. Set during a GitLab-driven write (Get Changes, Undo, Switch Task, accepting "theirs") so save hooks don't mistake it for a real edit. A regular global, not an instance property: neither `Hooks` instances nor OS processes persist reliably between the write and the hook firing. |
| `^IRIS.HCC.SourceControl("TaskHead", branch)` | The branch's head commit SHA as of the last Get Changes-style scan. Lets `DoGetChanges()` skip entirely when nothing's moved, or diff from this commit instead of re-checking every item. Cleared when a branch is retired (finished, renamed away from, or abandoned) so a reused branch name can't be compared against a stale commit. |
| `^IRIS.HCC.SourceControl("TaskBase", branch)` | The default branch's commit SHA at the moment this task's branch was created (its fork point), captured for free from the branch-creation response. For a task started somewhere else (a teammate's, or one made in GitLab's own UI) it is GitLab's merge base of the two branches, recorded the first time you switch to it. Lets View Task History and View Document History split "this task's own commits" from history inherited from the default branch. Carried forward to a new branch name on rename (the fork point doesn't change, just the name); cleared when a branch is retired (finished or abandoned), same as `TaskHead`. |
| `^IRIS.HCC.SourceControl("Item", internalName, "OnGitLab")` | Boolean. Whether this item has ever been pushed to GitLab. |
| `^IRIS.HCC.SourceControl("Item", internalName, "Dirty")` | Boolean. Local changes not yet pushed. |
| `^IRIS.HCC.SourceControl("Item", internalName, "Deleted")` | Boolean. Deleted locally; deletion still needs pushing. |
| `^IRIS.HCC.SourceControl("Item", internalName, "LastCommit")` | The commit SHA this item was last synced to, used to detect remote changes. |
| `^IRIS.HCC.SourceControl("Item", internalName, "Path")` | This item's real path on GitLab, set once (`DiscoverNewItems()` or `Sync()` for an item found already there, `PushItems()` the first time one's pushed) and reused by `Utils::GitLabPath()` from then on. GitLab paths are case-sensitive and the internal name's extension is always normalized to uppercase, so recomputing a path from the internal name every time risks a case mismatch against a file whose extension is actually lowercase or mixed-case -- either a failed update (wrong-case path doesn't exist) or a silently duplicated file (wrong-case path looks free to create). |
| `^IRIS.HCC.SourceControl("History", internalName, "First")` | Integer. Oldest in-use local-history snapshot index. |
| `^IRIS.HCC.SourceControl("History", internalName, "Next")` | Integer. Next snapshot index to assign. |
| `^IRIS.HCC.SourceControl("History", internalName, idx, "Content")` | Snapshot text at index `idx`, zlib-compressed via `$System.Util.Compress`. |
| `^IRIS.HCC.SourceControl("History", internalName, idx, "When")` | Timestamp (`$ZDateTime` format 3) snapshot `idx` was taken. |
| `^IRIS.HCC.SourceControl("Conflict", name, "Mine")` | Local content of `name` when the conflict was detected. |
| `^IRIS.HCC.SourceControl("Conflict", name, "Theirs")` | GitLab's newer content at that same moment. Absent when `"TheirsDeleted"` is set. |
| `^IRIS.HCC.SourceControl("Conflict", name, "TheirsDeleted")` | Boolean. The remote copy was deleted entirely rather than changed -- there's no `"Theirs"` content, just the fact that it's gone. |
| `^IRIS.HCC.SourceControl("Conflict", name, "TheirsCommit")` | Commit SHA `"Theirs"` came from; applied to `LastCommit` once resolved. Absent when `"TheirsDeleted"` is set. |

| `^IRIS.HCC.SourceControl("Item", internalName, "Hash")` | Base64 SHA-1 of the item's text when it last synced; how `ScanOutside()` notices changes made outside an editor. |
| `^IRIS.HCC.SourceControl("Scan", "Known", internalName)` / `("Scan", "Since")` | The baseline: items that existed when the first scan ran, and when that was. |
| `^IRIS.HCC.SourceControl("Scan", "Last")` / `("Scan", "Tick")` | When the last full scan finished, and the throttle for the next one. |

Snapshots are destroyed once an item syncs (push or pull) -- they only matter *between*
syncs, capped at `LocalHistoryLimit` per item (oldest dropped first).

### `^%SYS("HCCSourceControl", ...)` / `^SYS("HCCSourceControl", ...)` -- admin configuration

One subscript level, two meanings -- a namespace name, or one of the six setting names:

| Global | Meaning |
|---|---|
| `^%SYS("HCCSourceControl", <namespace name>)` | The username this namespace is locked to. Admin-assigned only; no end-user code path sets it. |
| `^%SYS("HCCSourceControl", <setting name>)` | Shared default for one of the six settings (`GitLabBaseURL`, `GitLabProjectID`, `SSLConfiguration`, `WalletCollection`, `DefaultBranch`, `LocalHistoryLimit`). |
| `^SYS("HCCSourceControl", <setting name>)` | Per-namespace override, checked *before* the `^%SYS` default (`Utils::RequiredSetting()`). The installer writes one when a namespace is installed with a value that differs from the shared default another namespace already uses (for example a second GitLab project), instead of changing the default for every namespace. |

No real collision risk -- a namespace would need to be named exactly one of the six setting
names to collide.

## Localization

All user-visible text lives in one Message Dictionary domain, `HCCSourceControl`, split
across two kinds of entries that populate it differently:

- **UI text** (menu labels, prompts, page copy) via `$$$Text`/`$$$FormatText`, always with
  domain `"HCCSourceControl"` and `"en-us"` as the literal's source language. Entries are
  generated at **compile time** from the literal itself -- no import needed for English;
  importing a translated file only adds languages later.

- **Error codes** -- the `$$$xxx` codes in `$$$ERROR(...)` calls (see
  `HCCSourceControl-en.xml`). No literal fallback like `$$$Text`, so their entries must
  already exist (via importing that file) *before* `Hooks.cls`/`Utils.cls` can compile.

To add a language: export the dictionary for domain `HCCSourceControl`, have a translator set
the `<MsgFile>` `Language` attribute, and re-import into the same namespace -- original and
translated text then coexist, selected per request/session language.
