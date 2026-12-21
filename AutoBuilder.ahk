#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent

SetWorkingDir(A_ScriptDir)

; ==============================================================================
; OLED Engine Auto-Builder
;   - picks the version number (patch / minor / major / custom)
;   - lets you type the "What's New" lines for this version; they are written into
;     the changelogEntries list of OLED Engine.ahk (shown on the Help / About tab)
;   - compiles the exe, then fills the "release" folder for GitHub:
;         release\OLED-Engine.exe     <- upload this (name must match UPDATE_ASSET_NAME in Updater.ahk)
;         release\release-notes.md    <- paste into the GitHub release description (includes SHA256)
; ==============================================================================

OutDir         := "C:\Users\fajoo\OneDrive\Documents\OLED Engine\GITHUB\OLED Engine"   ; everything is compiled into this folder
SrcScript      := A_ScriptDir "\OLED Engine.ahk"
OutExe         := OutDir "\OLED Engine.exe"
ReleaseDir     := OutDir "\release"
ReleaseExeName := "OLED-Engine.exe"   ; keep identical to UPDATE_ASSET_NAME in Updater.ahk
FeedbackDir    := "C:\Users\fajoo\OneDrive\Documents\OLED Engine\feedback"   ; one subfolder per released version
IsBuilding     := false
KeyName        := "oled_private.pem"                  ; private key, kept on the flash drive (never in the project)
PubKeyFile     := "C:\Users\fajoo\OneDrive\Documents\AutoHotkey\OLED Engine\Private Key\oled_public.pem"
 ; public key, safe to keep next to this script
HelpGui        := ""
HelpIni        := A_ScriptDir "\AutoBuilder.ini"

; Settings that must be OFF by default in every compiled build (names exactly as in OLED Engine.ahk).
DefaultsOff := [
    "Start_With_Windows",             ; Start with Windows
    "Start_Minimized",                ; Start minimized
    "Desktop_Hide_Enabled",           ; Fade desktop icons on idle
    "Cursor_Hide_Enabled",            ; Hide cursor on idle
    "OLED_Refresh_Reminder_Enabled",  ; Manual pixel refresh reminders
    "Primary_Auto_Enabled",           ; Auto dim - Monitor 1
    "Extra_Auto_Enabled",             ; Auto dim - Monitor 2
    "Mon3_Auto_Enabled",              ; Auto dim - Monitor 3
    "Mon4_Auto_Enabled",              ; Auto dim - Monitor 4
    "Mon5_Auto_Enabled"               ; Auto dim - Monitor 5
]

ReadSourceVersion() {
    global SrcScript
    if !FileExist(SrcScript) {
        return "1.0.0"
    }
    code := FileRead(SrcScript, "UTF-8")
    if RegExMatch(code, 'm)^\s*APP_VERSION\s*:=\s*"([^"]+)"', &m) {
        return m[1]
    }
    return "1.0.0"
}

FindChangelogFile() {
    global SrcScript
    if FileExist(SrcScript) && RegExMatch(FileRead(SrcScript, "UTF-8"), 's)changelogEntries\s*:=\s*\[') {
        return SrcScript
    }
    Loop Files, A_ScriptDir "\scripts\*.ahk" {
        if RegExMatch(FileRead(A_LoopFileFullPath, "UTF-8"), 's)changelogEntries\s*:=\s*\[') {
            return A_LoopFileFullPath
        }
    }
    return ""
}

; Reads every ["Version", "x.y.z"] entry currently saved inside OLED Engine.ahk or scripts\
ReadChangelogVersions() {
    versions := []
    seen := Map()
    cur := ReadSourceVersion()
    versions.Push(cur)
    seen[cur] := true

    clFile := FindChangelogFile()
    if (clFile = "" || !FileExist(clFile)) {
        return versions
    }
    code := FileRead(clFile, "UTF-8")
    pos := 1
    while RegExMatch(code, '\[\s*"Version"\s*,\s*"([^"]+)"\s*\]', &m, pos) {
        v := Trim(m[1])
        if (v != "" && !seen.Has(v)) {
            versions.Push(v)
            seen[v] := true
        }
        pos := m.Pos + m.Len
    }
    return versions
}

ComputeVersionChoices(baseVer) {
    major := 1, minor := 0, patch := 0
    parts := StrSplit(RegExReplace(baseVer, "[^0-9.]", ""), ".")
    if (parts.Length >= 1 && IsInteger(parts[1])) {
        major := Integer(parts[1])
    }
    if (parts.Length >= 2 && IsInteger(parts[2])) {
        minor := Integer(parts[2])
    }
    if (parts.Length >= 3 && IsInteger(parts[3])) {
        patch := Integer(parts[3])
    }
    return {
        keep:  major "." minor "." patch,
        patch: major "." minor "." (patch + 1),
        minor: major "." (minor + 1) ".0",
        major: (major + 1) ".0.0"
    }
}

FindAhkPaths() {
    SplitPath(A_AhkPath, , &ahkDir)
    SplitPath(ahkDir, , &parentDir)
    regDir := RegRead("HKLM\SOFTWARE\AutoHotkey", "InstallDir", "")
    if (regDir = "") {
        regDir := RegRead("HKCU\SOFTWARE\AutoHotkey", "InstallDir", "")
    }

    candidates := [
        ahkDir "\Compiler\Ahk2Exe.exe",
        parentDir "\Compiler\Ahk2Exe.exe",
        regDir "\Compiler\Ahk2Exe.exe",
        A_ProgramFiles "\AutoHotkey\Compiler\Ahk2Exe.exe",
        EnvGet("LocalAppData") "\Programs\AutoHotkey\Compiler\Ahk2Exe.exe",
        "C:\Program Files (x86)\AutoHotkey\Compiler\Ahk2Exe.exe"
    ]

    compiler := ""
    for path in candidates {
        if (path != "" && FileExist(path)) {
            compiler := path
            break
        }
    }
    return { compiler: compiler, ahkExe: A_AhkPath }
}

FindIconPath() {
    if FileExist(A_ScriptDir "\assets\app.ico") {
        return A_ScriptDir "\assets\app.ico"
    }
    Loop Files, A_ScriptDir "\assets\*.ico" {
        return A_LoopFileFullPath
    }
    return ""
}

; ------------------------------------------------------------------------------
; What's New helpers
; ------------------------------------------------------------------------------

NormalizeSection(name) {
    static known := Map("new", "New", "added", "New", "fix", "Fixes", "fixes", "Fixes", "fixed", "Fixes"
        , "performance", "Performance", "change", "Improvements", "changes", "Improvements", "changed", "Improvements"
        , "improved", "Improvements", "improvements", "Improvements", "removed", "Removed", "first release", "First Release")
    key := StrLower(Trim(name))
    return known.Has(key) ? known[key] : ""
}

; Same section order as the in-app What's New list (AboutTab.ahk SortChangelogEntries): New, Fixes, Performance, Improvements, Removed
SortEntriesBySection(entries) {
    static rank := Map("New", 1, "Fixes", 2, "Performance", 3, "Improvements", 4, "Removed", 5, "First Release", 6)
    loop entries.Length {    ; stable insertion sort
        i := A_Index
        while (i > 1 && rank.Get(entries[i][1], 9) < rank.Get(entries[i - 1][1], 9)) {
            tmp := entries[i]
            entries[i] := entries[i - 1]
            entries[i - 1] := tmp
            i--
        }
    }
    return entries
}

ParseNewEntries(raw) {
    entries := []
    heading := ""
    bullet := Chr(0x2022)
    for rawLine in StrSplit(StrReplace(raw, "`r`n", "`n"), "`n") {
        ln := Trim(rawLine)
        ln := Trim(RegExReplace(ln, "^(?:[-*]|" bullet ")\s*"))   ; ignore a leading "- " or bullet
        if (ln = "" || RegExMatch(ln, "i)^Version\s+v?[\d.]+$")) {   ; the template's version line
            continue
        }
        sec := NormalizeSection(RTrim(ln, ":"))
        if (sec != "") {
            heading := sec
            continue
        }
        pos := InStr(ln, ":")
        sec := (pos > 1) ? NormalizeSection(SubStr(ln, 1, pos - 1)) : ""
        body := (sec != "") ? Trim(SubStr(ln, pos + 1)) : ln
        if (sec = "") {
            sec := heading
        }
        if (sec = "" || body = "") {
            MsgBox("This line needs a section, for example  Fixes: description`n"
                . "Sections: New, Fixes, Performance, Improvements, Removed`n`n" ln, "What's New", "Icon!")
            return false
        }
        entries.Push([sec, body])
    }
    return SortEntriesBySection(entries)
}

AhkStr(s) {
    s := StrReplace(s, "``", "````")
    s := StrReplace(s, '"', '``"')
    return '"' s '"'
}

BuildEntryLines(entries, indent) {
    out := ""
    for e in entries {
        if (A_Index > 1) {
            out .= ",`r`n"
        }
        out .= indent "[" AhkStr(e[1]) ", " AhkStr(e[2]) "]"
    }
    return out
}

; Puts a new version block at the top of the changelogEntries list.
; Also removes any existing block with the same version number so duplicate builds never stack entries.
PatchChangelog(code, entries, keepOld, ver) {
    if !RegExMatch(code, 's)(changelogEntries\s*:=\s*\[\r?\n)(.*?)(\r?\n[ \t]*\]\r?\n)', &m) {
        return ""
    }
    inner := m[2]
    indent := "            "
    if RegExMatch(inner, '^([ \t]*)\[', &ind) {
        indent := ind[1]
    }
    block := [["Version", ver]]
    for e in entries {
        block.Push(e)
    }
    newInner := BuildEntryLines(block, indent)
    if (keepOld) {
        older := RegExReplace(inner, 's)^\s*\[\s*"Version"\s*,\s*"\Q' ver '\E"\s*\].*?(?=\r?\n\s*\[\s*"Version"\s*,|\z)', "")
        older := RegExReplace(older, '^\s*,\s*\r?\n', "")
        if (Trim(older, " `t`r`n") != "") {
            newInner .= ",`r`n" older
        }
    }
    return SubStr(code, 1, m.Pos[2] - 1) newInner SubStr(code, m.Pos[2] + m.Len[2])
}

; Sets APP_VERSION in OLED Engine.ahk to the selected version and trims any changelog blocks above it.
RollbackSourceToVersion(targetVer) {
    global SrcScript, statusTxt
    targetVer := LTrim(Trim(targetVer), "vV")
    if (targetVer = "") {
        return
    }
    if !FileExist(SrcScript) {
        MsgBox("Could not find:`n" SrcScript, "Rollback Error", "Iconx")
        return
    }
    code := FileRead(SrcScript, "UTF-8")
    code := RegExReplace(code, 'm)^(\s*APP_VERSION\s*:=\s*)"[^"]+"', '${1}"' targetVer '"', , 1)
    f := FileOpen(SrcScript, "w", "UTF-8")
    f.Write(code)
    f.Close()

    clFile := FindChangelogFile()
    if (clFile != "" && FileExist(clFile)) {
        clCode := FileRead(clFile, "UTF-8")
        if RegExMatch(clCode, 's)(changelogEntries\s*:=\s*\[\r?\n)(.*?)(\r?\n[ \t]*\]\r?\n)', &m) {
            inner := m[2]
            if RegExMatch(inner, 's)([ \t]*\[\s*"Version"\s*,\s*"\Q' targetVer '\E"\s*\].*)$', &keepMatch) {
                clCode := SubStr(clCode, 1, m.Pos[2] - 1) keepMatch[1] SubStr(clCode, m.Pos[2] + m.Len[2])
                fc := FileOpen(clFile, "w", "UTF-8")
                fc.Write(clCode)
                fc.Close()
            }
        }
    }

    RefreshVersionUi(false)
    SetStatus("Source version set to v" targetVer ".")
}

FileSha256(path) {
    tmp := A_Temp "\oled_build_sha_" A_TickCount ".txt"
    try RunWait(A_ComSpec ' /c certutil -hashfile "' path '" SHA256 > "' tmp '"', , "Hide")
    out := FileExist(tmp) ? FileRead(tmp) : ""
    try FileDelete(tmp)
    return RegExMatch(StrReplace(out, " "), "i)\b([0-9a-f]{64})\b", &h) ? StrLower(h[1]) : ""
}

; ------------------------------------------------------------------------------
; Signing
; ------------------------------------------------------------------------------
FindOpenSsl() {
    for p in [A_ProgramFiles "\Git\usr\bin\openssl.exe"
            , A_ProgramFiles "\Git\mingw64\bin\openssl.exe"
            , A_ProgramFiles "\OpenSSL-Win64\bin\openssl.exe"
            , EnvGet("LocalAppData") "\Programs\Git\usr\bin\openssl.exe"] {
        if FileExist(p) {
            return p
        }
    }
    return ""
}

; Looks on removable drives first, so the drive letter does not matter. Otherwise asks for the file.
FindPrivateKey() {
    global KeyName
    for letter in StrSplit(DriveGetList("REMOVABLE")) {
        if FileExist(letter ":\" KeyName) {
            return letter ":\" KeyName
        }
    }
    g.Opt("+OwnDialogs")
    return FileSelect(1, , "Plug in the flash drive, or pick your private key", "Private key (*.pem)")
}

; Writes <exe>.sig, then verifies it against the public key and the key embedded in Updater.ahk. True only if all succeed.
SignRelease(exePath) {
    sigPath := exePath ".sig"
    if FileExist(sigPath)
        FileDelete(sigPath)

    openssl := FindOpenSsl()
    if !openssl {
        MsgBox("OpenSSL was not found. Make sure Git for Windows is installed.", "Signing Error", "Iconx")
        return false
    }

    keyPath := FindPrivateKey()
    if !keyPath {
        keyPath := FileSelect(1, , "Select oled_private.pem", "PEM Key (*.pem)")
        if !keyPath
            return false
    }

    ib := InputBox("Paste your private key passphrase from Proton Pass:", "Sign Release", "Password")
    if (ib.Result != "OK" || ib.Value = "")
        return false

    ; Strip any trailing CR/LF from clipboard and write as raw UTF-8 (no BOM)
    pass := Trim(ib.Value, " `t`r`n")
    passFile := A_Temp "\oe_sign_pass.tmp"
    if FileExist(passFile)
        FileDelete(passFile)
    FileAppend(pass, passFile, "UTF-8-RAW")

    errFile := A_Temp "\oe_sign_err.txt"
    if FileExist(errFile)
        FileDelete(errFile)

    cmd := Format('cmd.exe /c ""{1}" dgst -sha256 -sign "{2}" -passin "file:{3}" -out "{4}" "{5}" 2>"{6}""'
        , openssl, keyPath, passFile, sigPath, exePath, errFile)
    exitCode := RunWait(cmd, , "Hide")

    if FileExist(passFile)
        FileDelete(passFile)

    if (exitCode != 0 || !FileExist(sigPath)) {
        errText := FileExist(errFile) ? Trim(FileRead(errFile)) : "No error details captured."
        MsgBox("OpenSSL failed:`n`n" errText "`n`nOpenSSL: " openssl "`nKey: " keyPath "`nExe: " exePath, "Signing Error", "Iconx")
        return false
    }
    return VerifyReleaseSignature(openssl, exePath, sigPath)
}

; Proves the new .sig verifies against the public key, and that the key built into scripts\Updater.ahk is that same key
; (otherwise the app would reject every update signed with this private key).
VerifyReleaseSignature(openssl, exePath, sigPath) {
    global PubKeyFile
    if !FileExist(PubKeyFile) {
        MsgBox("Public key not found:`n" PubKeyFile, "Signing Error", "Iconx")
        return false
    }
    outFile := A_Temp "\oe_verify_out.txt"
    try FileDelete(outFile)
    cmd := Format('cmd.exe /c ""{1}" dgst -sha256 -verify "{2}" -signature "{3}" "{4}" >"{5}" 2>&1"', openssl, PubKeyFile, sigPath, exePath, outFile)
    exitCode := RunWait(cmd, , "Hide")
    out := FileExist(outFile) ? FileRead(outFile) : ""
    try FileDelete(outFile)
    if (exitCode != 0 || !InStr(out, "Verified OK")) {
        MsgBox("The new signature does NOT verify against the public key:`n`n" Trim(out) "`n`nDo not publish this build.", "Signing Error", "Iconx")
        return false
    }
    cmd := Format('cmd.exe /c ""{1}" rsa -pubin -in "{2}" -modulus -noout >"{3}" 2>&1"', openssl, PubKeyFile, outFile)
    RunWait(cmd, , "Hide")
    out := FileExist(outFile) ? FileRead(outFile) : ""
    try FileDelete(outFile)
    if !RegExMatch(out, "Modulus=([0-9A-Fa-f]+)", &pm) {
        MsgBox("Could not read the public key modulus:`n`n" Trim(out), "Signing Error", "Iconx")
        return false
    }
    updaterSrc := A_ScriptDir "\scripts\Updater.ahk"
    code := FileExist(updaterSrc) ? FileRead(updaterSrc) : ""
    if !RegExMatch(code, 'UPDATE_PUBKEY_MODULUS\s*:=\s*"([0-9A-Fa-f]+)"', &um) || (StrLower(um[1]) != StrLower(pm[1])) {
        MsgBox("The public key built into scripts\Updater.ahk does not match oled_public.pem.`nThe app would reject this release. Do not publish it.", "Signing Error", "Iconx")
        return false
    }
    return true
}

WriteReleaseNotes(ver, entries, hash) {
    global ReleaseDir
    text := '<h2 align="center">OLED Engine v' ver '</h2>' "`r`n`r`n"
    if (entries.Length) {
        names := [], groups := Map()
        for e in entries {
            if !groups.Has(e[1]) {
                names.Push(e[1])
                groups[e[1]] := ""
            }
            groups[e[1]] .= "- " e[2] "`r`n"
        }
        for secName in names {
            text .= "## " secName "`r`n`r`n" groups[secName] "`r`n"
        }
    }
    if (hash != "") {
        text .= "SHA256: " hash "`r`n`r`n"
    }
    f := FileOpen(ReleaseDir "\release-notes.md", "w", "UTF-8-RAW")
    f.Write(text)
    f.Close()
}

; ------------------------------------------------------------------------------
; GUI
; ------------------------------------------------------------------------------

; Dark title bar + accent border (Windows 10 20H1+ / 11; silently ignored where unsupported)
ThemeTitleBar(guiObj) {
    global UiBg, UiAccent, UiText
    toBgr(hex) => (Integer("0x" SubStr(hex, 5, 2)) << 16) | (Integer("0x" SubStr(hex, 3, 2)) << 8) | Integer("0x" SubStr(hex, 1, 2))
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 20, "UInt*", 1, "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 35, "UInt*", toBgr(UiBg), "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 36, "UInt*", toBgr(UiText), "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", guiObj.Hwnd, "UInt", 34, "UInt*", toBgr("2A3042"), "UInt", 4)
}

DarkTheme(ctrl) {
    try DllCall("uxtheme\SetWindowTheme", "Ptr", ctrl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
}

curVer := ReadSourceVersion()
vers   := ComputeVersionChoices(curVer)

; Palette (same tokens as the OLED Engine settings window / UI demo)
UiBg := "0D0F16", UiInput := "0C0F16", UiText := "F2F5FA", UiMuted := "98A2B8", UiDim := "6B758C"
UiAccent := "00C4C4", UiLine := "2A3042", UiOk := "22C55E", UiWarn := "F59E0B", UiErr := "FF4D4F"

g := Gui("+AlwaysOnTop -MaximizeBox -MinimizeBox", "OLED Engine Auto-Builder")
g.BackColor := UiBg
g.SetFont("s9.5 c" UiText, "Segoe UI")
g.MarginX := 16
g.MarginY := 14

; Section header = small accent caption + hairline (replaces the old boxed group)
AddSection(y, title, hint := "") {
    global g, UiAccent, UiDim, UiLine
    t := g.AddText("x16 y" y " w528 h18", title)
    t.SetFont("s8.5 Bold c" UiAccent, "Segoe UI")
    if (hint != "") {
        h := g.AddText("x16 y" y " w528 h18 Right", hint)
        h.SetFont("s8.5 c" UiDim, "Segoe UI")
    }
    g.AddText("x16 y" (y + 21) " w528 h1 Background" UiLine, "")
}

; ---- Source row ----
txtSrc     := g.AddText("x16 y14 w280 h28 +0x200", "")
txtSrc.SetFont("s9.5 c" UiMuted, "Segoe UI")
cmbRollback := g.AddComboBox("x304 y15 w136 c" UiText " Background" UiInput)
btnRollback := g.AddButton("x448 y14 w96 h28", "Set Source")

; ---- Target version: three tidy columns (option | version | what it means) ----
AddSection(58, "TARGET VERSION", "hover for help")
VerRow(y, desc) {
    global g, UiText, UiAccent, UiDim
    r := g.AddRadio("x24 y" y " w200 h24 c" UiText " -Theme", "")
    v := g.AddText("x232 y" y " w96 h24 +0x200 +0x100 c" UiAccent, "")
    v.SetFont("s9.5 Bold", "Segoe UI")
    d := g.AddText("x332 y" y " w212 h24 +0x200 +0x100 c" UiDim, desc)
    d.SetFont("s9", "Segoe UI")
    return [r, v, d]
}
rowKeep  := VerRow(90,  "test build")
rowPatch := VerRow(118, "bug fixes only")
rowMinor := VerRow(146, "new features")
rowMajor := VerRow(174, "big overhaul")
radKeep := rowKeep[1], radPatch := rowPatch[1], radMinor := rowMinor[1], radMajor := rowMajor[1]
valKeep := rowKeep[2], valPatch := rowPatch[2], valMinor := rowMinor[2], valMajor := rowMajor[2]
radMinor.Value := 1
radCustom := g.AddRadio("x24 y204 w200 h24 c" UiText " -Theme", "Custom version")
edtCustom := g.AddEdit("x232 y203 w96 h26 c" UiText " Background" UiInput " Disabled", "")

; ---- What's new ----
AddSection(246, "WHAT'S NEW IN THIS VERSION", "Enter adds a bullet")
btnHdrNew  := g.AddButton("x16 y278 w84 h28", "+ New")
btnHdrFix  := g.AddButton("x106 y278 w88 h28", "+ Fixes")
btnHdrPerf := g.AddButton("x200 y278 w116 h28", "+ Performance")
btnHdrImp  := g.AddButton("x322 y278 w128 h28", "+ Improvements")
btnReset   := g.AddButton("x456 y278 w88 h28", "Reset")
edtNew := g.AddEdit("x16 y314 w528 h190 +Multi +WantReturn +VScroll c" UiText " Background" UiInput)
edtNew.SetFont("s10 c" UiText, "Consolas")

; ---- Options ----
AddSection(518, "RELEASE OPTIONS")
chkKeepOld  := g.AddCheckbox("x16 y550 w528 h24 c" UiText " -Theme Checked", "Keep older entries in the in-app What's New list")
chkWriteSrc := g.AddCheckbox("x16 y578 w528 h24 c" UiText " -Theme", "Save version + What's New into OLED Engine.ahk (for real releases)")

; ---- Footer: status, progress, actions ----
g.AddText("x16 y614 w528 h1 Background" UiLine, "")
statusTxt := g.AddText("x16 y624 w528 h22 +0x200 c" UiOk, "Ready to compile.")
statusTxt.SetFont("s9.5 Bold", "Segoe UI")
prog      := g.AddProgress("x16 y650 w528 h6 c" UiAccent " Background" UiLine " -Smooth -Theme Range0-100", 0)
btnBuild  := g.AddButton("x16 y670 w168 h34 Default", "Compile && Launch")
btnOnly   := g.AddButton("x196 y670 w168 h34", "Compile Only")
btnHide   := g.AddButton("x376 y670 w168 h34", "Hide Window")
btnHelp   := g.AddButton("x16 y712 w528 h28", "Release Help  (repo + GitHub release checklist)")

; Clicking the version / description text picks that row, like clicking the radio
SelectVerRow(r, *) {
    global edtCustom, radCustom
    r.Value := 1
    edtCustom.Enabled := !!radCustom.Value
    UpdateNotesVersion()
}
for row in [rowKeep, rowPatch, rowMinor, rowMajor] {
    row[2].OnEvent("Click", SelectVerRow.Bind(row[1]))
    row[3].OnEvent("Click", SelectVerRow.Bind(row[1]))
}

for c in [cmbRollback, btnRollback, edtCustom, edtNew, btnBuild, btnOnly, btnHide, btnHelp, btnHdrNew, btnHdrFix, btnHdrPerf, btnHdrImp, btnReset] {
    DarkTheme(c)
}

; Status line: colour + progress follow the wording, so every existing message keeps working
SetStatus(text, kind := "") {
    global statusTxt, prog, UiOk, UiWarn, UiErr
    if (kind = "") {
        kind := RegExMatch(text, "i)^(Error|Build failed)") ? "err" : (RegExMatch(text, "i)^(Compiling|Signing)") ? "warn" : "ok")
    }
    statusTxt.SetFont("c" (kind = "err" ? UiErr : (kind = "warn" ? UiWarn : UiOk)))
    statusTxt.Text := text
    pct := (kind = "err") ? 0 : (RegExMatch(text, "i)^Compiling") ? 55 : (RegExMatch(text, "i)^Signing") ? 85 : (RegExMatch(text, "i)^(Built|Compiled)") ? 100 : -1)))
    if (pct >= 0) {
        prog.Value := pct
    }
}

InsertHeading(name) {
    global edtNew
    sel := SendMessage(0xB0, 0, 0, edtNew)    ; EM_GETSEL: remember the caret before focusing (focusing an Edit selects ALL its text, and pasting then replaced everything)
    caret := (sel >> 16) & 0xFFFF
    edtNew.Focus()
    SendMessage(0xB1, caret, caret, edtNew)    ; EM_SETSEL: collapse back to the caret
    EditPaste("`r`n" name "`r`n" Chr(0x2022) " ", edtNew)
    SendMessage(0xB7, 0, 0, edtNew)    ; EM_SCROLLCARET
}
btnHdrNew.OnEvent("Click",  (*) => InsertHeading("New"))
btnHdrFix.OnEvent("Click",  (*) => InsertHeading("Fixes"))
btnHdrPerf.OnEvent("Click", (*) => InsertHeading("Performance"))
btnHdrImp.OnEvent("Click",  (*) => InsertHeading("Improvements"))
btnReset.OnEvent("Click",   (*) => (edtNew.Value := NotesTemplate()))

btnRollback.OnEvent("Click", (*) => RollbackSourceToVersion(cmbRollback.Text))

for r in [radKeep, radPatch, radMinor, radMajor, radCustom] {
    r.OnEvent("Click", (*) => (edtCustom.Enabled := !!radCustom.Value, UpdateNotesVersion()))
}
edtCustom.OnEvent("Change", (*) => UpdateNotesVersion())

NotesFocused(*) {
    try {
        return WinActive("ahk_id " g.Hwnd) && ControlGetFocus("ahk_id " g.Hwnd) = edtNew.Hwnd
    }
    return false
}
NewBullet(*) {
    EditPaste("`r`n" Chr(0x2022) " ", edtNew)
}
HotIf(NotesFocused)
Hotkey("$Enter", NewBullet)
Hotkey("$NumpadEnter", NewBullet)
HotIf()

GetChosenVersion() {
    if radKeep.Value {
        return vers.keep
    }
    if radPatch.Value {
        return vers.patch
    }
    if radMinor.Value {
        return vers.minor
    }
    if radMajor.Value {
        return vers.major
    }
    custom := LTrim(Trim(edtCustom.Value), "vV")
    return (custom != "") ? custom : vers.patch
}

NotesTemplate() {
    text := "Version " GetChosenVersion()
    for heading in ["New", "Fixes", "Performance", "Improvements"] {
        text .= "`n`n" heading "`n" Chr(0x2022) " "
    }
    return text
}

UpdateNotesVersion() {
    edtNew.Value := RegExReplace(edtNew.Value, "i)^Version[^\r\n]*", "Version " GetChosenVersion(), , 1)
}

RefreshVersionUi(resetNotes := true) {
    global curVer, vers, txtSrc, cmbRollback, radKeep, radPatch, radMinor, radMajor, edtCustom, edtNew, valKeep, valPatch, valMinor, valMajor
    curVer := ReadSourceVersion()
    vers   := ComputeVersionChoices(curVer)
    txtSrc.Text   := "Source  v" curVer "   ·   follows OLED Engine.ahk"
    radKeep.Text  := "Keep current"
    radPatch.Text := "Patch bump"
    radMinor.Text := "Minor bump"
    radMajor.Text := "Major bump"
    valKeep.Text  := "v" vers.keep
    valPatch.Text := "v" vers.patch
    valMinor.Text := "v" vers.minor
    valMajor.Text := "v" vers.major
    edtCustom.Value := vers.patch

    ; Refresh the version dropdown from OLED Engine.ahk
    verList := ReadChangelogVersions()
    cmbRollback.Delete()
    cmbRollback.Add(verList)
    cmbRollback.Text := curVer

    if resetNotes {
        edtNew.Value := NotesTemplate()
    } else {
        UpdateNotesVersion()
    }
}
RefreshVersionUi(true)

; ---- Hover tips ----
TipMap := Map()
LastTipHwnd := 0
AddTip(ctrl, text) {
    global TipMap
    TipMap[ctrl.Hwnd] := text
}
OnMouseMoveTip(wParam, lParam, msg, hwnd) {
    global TipMap, LastTipHwnd
    if (hwnd = LastTipHwnd) {
        return
    }
    LastTipHwnd := hwnd
    if TipMap.Has(hwnd) {
        ToolTip(TipMap[hwnd])
        SetTimer(HideTip, -15000)
    } else {
        ToolTip()
    }
}
HideTip() {
    global LastTipHwnd
    ToolTip()
    LastTipHwnd := 0
}
OnMessage(0x0200, OnMouseMoveTip)

AddTip(cmbRollback, "Pick any version from OLED Engine.ahk's history`nor type a custom base version (e.g. 1.2.0), then click Set Source.")
AddTip(btnRollback, "Updates APP_VERSION in OLED Engine.ahk to the selected version`nand trims any newer changelog blocks above it.")
AddTip(radKeep, "KEEP CURRENT VERSION`nRebuilds with the same number.`nUse it for test builds, or when nothing changed that users would notice.`nDon't publish this as a new GitHub release.")
AddTip(radPatch, "PATCH BUMP  (1.0.1 -> 1.0.2)`nChoose this when you ONLY fixed bugs or made tiny tweaks`n(a crash, wording, spacing). Nothing new for users to use.")
AddTip(radMinor, "MINOR BUMP  (1.0.1 -> 1.1.0)`nChoose this when you ADDED something new that people can see or use`n(a new setting, section or feature) and nothing old broke.`nThis is the most common choice for a real update.")
AddTip(radMajor, "MAJOR BUMP  (1.4.2 -> 2.0.0)`nChoose this only for a big overhaul, or when old settings`nmight stop working after the update. Rare.")
AddTip(radCustom, "CUSTOM VERSION`nType your own number, e.g. 2.0.0.`nIt must be HIGHER than the current published release,`nor the in-app updater will not offer it.")
AddTip(edtCustom, "Your own version number, e.g. 2.0.0.")
AddTip(edtNew, "Type each change on its own line under a heading.`nHeadings you leave empty are ignored.`nThe version line follows the version you pick above.")
AddTip(chkKeepOld, "Ticked: your new lines go on top of the older entries.`nUnticked: the in-app list shows ONLY your new lines.`nOnly matters when you typed new lines.")
AddTip(chkWriteSrc, "Ticked: the version number and What's New lines are saved into`nOLED Engine.ahk. Use this for real releases.`nUnticked: only this build gets them, then the script is put back.`nUse that for test builds.")
AddTip(btnBuild, "Compile, then start the new exe right away (good for testing).")
AddTip(btnOnly, "Compile without starting it (good for making a release).")
AddTip(btnHide, "Hide this window. Open it again from the tray icon.")

for row in [rowKeep, rowPatch, rowMinor, rowMajor] {
    AddTip(row[2], TipMap[row[1].Hwnd])
    AddTip(row[3], TipMap[row[1].Hwnd])
}

btnBuild.OnEvent("Click", (*) => CompileAndRun(GetChosenVersion(), true))
btnOnly.OnEvent("Click", (*) => CompileAndRun(GetChosenVersion(), false))
btnHide.OnEvent("Click", (*) => (ToolTip(), g.Hide()))
g.OnEvent("Close", (*) => (ToolTip(), g.Hide()))
btnHelp.OnEvent("Click", ShowReleaseHelp)

A_TrayMenu.Delete()
A_TrayMenu.Add("Show Version Builder Window", (*) => g.Show())
if (IniRead(HelpIni, "Help", "ShowAtStart", "1") = "1") {
    ShowReleaseHelp()
}
A_TrayMenu.Add("Compile && Launch Selected", (*) => CompileAndRun(GetChosenVersion(), true))
A_TrayMenu.Add()
A_TrayMenu.Add("Exit Auto-Builder", (*) => ExitApp())
A_TrayMenu.Default := "Show Version Builder Window"
A_IconTip := "OLED Engine Auto-Builder"

g.Show("AutoSize Center")
ThemeTitleBar(g)

; ------------------------------------------------------------------------------
; Build
; ------------------------------------------------------------------------------

CompileAndRun(targetVer, launchAfter := true) {
    global SrcScript, OutDir, OutExe, ReleaseDir, ReleaseExeName, IsBuilding, DefaultsOff, FeedbackDir, radKeep
    global statusTxt, g, chkWriteSrc, chkKeepOld, edtNew, prog
    if IsBuilding {
        return
    }
    IsBuilding := true
    prog.Value := 10

    if !FileExist(SrcScript) {
        SetStatus("Error: OLED Engine.ahk not found!")
        MsgBox("Could not find:`n" SrcScript, "Build Error", "Iconx")
        IsBuilding := false
        return
    }

    paths := FindAhkPaths()
    if (paths.compiler = "") {
        SetStatus("Error: Ahk2Exe.exe not found!")
        MsgBox("Could not find Ahk2Exe.exe.`nMake sure AutoHotkey v2 Compiler (Ahk2Exe) is installed.", "Build Error", "Iconx")
        IsBuilding := false
        return
    }

    entries := ParseNewEntries(edtNew.Value)
    if !IsObject(entries) {
        IsBuilding := false
        return
    }

    origCode := FileRead(SrcScript, "UTF-8")
    patchedCode := RegExReplace(origCode, 'm)^(\s*APP_VERSION\s*:=\s*)"[^"]+"', '${1}"' targetVer '"', , 1)

 for varName in DefaultsOff {
        patchedCode := RegExReplace(patchedCode, 'm)^(' varName '\s*:=\s*)(?:true|false)', '${1}false', , 1)
    }
    patchedCode := RegExReplace(patchedCode, 'm)^(\s*UI_Backdrop\s*:=\s*)"[^"]*"', '${1}"none"', , 1)
    ; Force backdrop off in compiled builds
    patchedCode := RegExReplace(patchedCode, 'm)^(\s*YOUR_BACKDROP_VAR\s*:=\s*)(?:true|false)', '${1}false', , 1)
    patchedCode := RegExReplace(patchedCode, 'm)^(\s*YOUR_BACKDROP_VAR\s*:=\s*)"[^"]*"', '${1}"None"', , 1)
    patchedCode := RegExReplace(patchedCode, 'm)^(\s*YOUR_BACKDROP_VAR\s*:=\s*)\d+', '${1}0', , 1)
    ; Force backdrop off in compiled builds (adjust variable name/value to match OLED Engine.ahk)
    patchedCode := RegExReplace(patchedCode, 'm)^(\s*Backdrop_Enabled\s*:=\s*)(?:true|false)', '${1}false', , 1)
    patchedCode := RegExReplace(patchedCode, 'm)^(\s*Backdrop_Mode\s*:=\s*)"[^"]*"', '${1}"None"', , 1)

clFile := FindChangelogFile()
    origClCode := (clFile != "" && clFile != SrcScript) ? FileRead(clFile, "UTF-8") : ""
    patchedClCode := origClCode

    if (entries.Length) {
        if (clFile = "") {
            SetStatus("Error: What's New list not found in OLED Engine.ahk or scripts\!")
            MsgBox("Could not find 'changelogEntries := [' in OLED Engine.ahk or scripts\*.ahk, so nothing was changed.", "Build Error", "Iconx")
            IsBuilding := false
            return
        }
        if (clFile = SrcScript) {
            withNotes := PatchChangelog(patchedCode, entries, chkKeepOld.Value, targetVer)
            if (withNotes = "") {
                SetStatus("Error: Could not parse changelogEntries!")
                IsBuilding := false
                return
            }
            patchedCode := withNotes
        } else {
            patchedClCode := PatchChangelog(origClCode, entries, chkKeepOld.Value, targetVer)
            if (patchedClCode = "") {
                SetStatus("Error: Could not parse changelogEntries in " clFile "!")
                IsBuilding := false
                return
            }
        }
    }

    f := FileOpen(SrcScript, "w", "UTF-8")
    f.Write(patchedCode)
    f.Close()

    if (clFile != "" && clFile != SrcScript && patchedClCode != origClCode) {
        fc := FileOpen(clFile, "w", "UTF-8")
        fc.Write(patchedClCode)
        fc.Close()
    }

    SetStatus("Compiling v" targetVer "...")
    try RunWait('taskkill /F /IM "OLED Engine.exe"', , "Hide")
    Sleep(150)

    try DirCreate(OutDir)
    ico := FindIconPath()
    cmd := '"' paths.compiler '" /in "' SrcScript '" /out "' OutExe '" /base "' paths.ahkExe '" /compress 0'
    if (ico != "") {
        cmd .= ' /icon "' ico '"'
    }

    code := RunWait(cmd, A_ScriptDir, "Hide")
    built := (code = 0 && FileExist(OutExe))

    keepSource := (chkWriteSrc.Value && built)
    if !keepSource {
        fRestore := FileOpen(SrcScript, "w", "UTF-8")
        fRestore.Write(origCode)
        fRestore.Close()
        if (clFile != "" && clFile != SrcScript && patchedClCode != origClCode) {
            fcRestore := FileOpen(clFile, "w", "UTF-8")
            fcRestore.Write(origClCode)
            fcRestore.Close()
        }
    }

    if built {
        relNote := ""
        try {
            DirCreate(ReleaseDir)
            try FileDelete(ReleaseDir "\" ReleaseExeName ".sig")    ; never leave an old signature next to a new exe
            FileCopy(OutExe, ReleaseDir "\" ReleaseExeName, 1)
            WriteReleaseNotes(targetVer, entries, FileSha256(ReleaseDir "\" ReleaseExeName))
                        relNote := " - release folder updated"
        }

        ; Sign real releases (test builds = "Keep current version" are skipped)
        if !radKeep.Value {
            signed := false
            SetStatus("Signing v" targetVer "... type your passphrase in the console window")
            try signed := SignRelease(ReleaseDir "\" ReleaseExeName)
            if signed {
                relNote .= " - signed"
            } else {
                relNote .= " - NOT SIGNED"
                MsgBox("The exe was built but NOT signed. Do not publish it.`nCompile again with the key plugged in.", "Signing failed", "Icon! 0x40000")
            }
        }

        ; Feedback folder for this version (skipped for test builds = "Keep current version")
        if !radKeep.Value {
            try {
                verDir := FeedbackDir "\v" targetVer
                DirCreate(verDir)
                fbFile := verDir "\feedback.txt"
                                if !FileExist(fbFile) {
                                       template := "BUGS AND FEATURES`r`n=================`r`n"
                    Loop 20 {
                        template .= A_Index ". `r`n"
                    }
                    template .= "`r`nDONE / FIXED`r`n============`r`n"
                    Loop 20 {
                        template .= A_Index ". `r`n"
                    }
                    FileAppend(template, fbFile, "UTF-8")
                }
                relNote .= " - feedback folder created"
            }
        }

        if keepSource {
            RefreshVersionUi(false)
        }

        if launchAfter {
            Run('"' OutExe '"', OutDir)
            SetStatus("Built & launched v" targetVer " at " FormatTime(, "HH:mm:ss") relNote)
        } else {
            SetStatus("Compiled v" targetVer " at " FormatTime(, "HH:mm:ss") relNote)
        }
    } else {
        SetStatus("Build failed (code " code ")!")
        g.Show()
        MsgBox("Ahk2Exe failed with exit code " code ".`nCheck your script for syntax errors.", "Build Failed", "Iconx")
    }
    IsBuilding := false
}

ShowReleaseHelp(*) {
    global g, HelpGui, HelpIni
    if IsObject(HelpGui) {
        HelpGui.Show()
        return
    }
    HelpGui := Gui("+AlwaysOnTop -MaximizeBox -MinimizeBox", "OLED Engine - Release Help")
    HelpGui.BackColor := "0D0F16"
    HelpGui.SetFont("s9.5 cF2F5FA", "Consolas")
    helpEdit := HelpGui.AddEdit("x16 y14 w660 h560 +Multi +ReadOnly +VScroll cF2F5FA Background0C0F16", ReleaseHelpText())
    DarkTheme(helpEdit)
    HelpGui.SetFont("s9.5 cF2F5FA", "Segoe UI")
    chk := HelpGui.AddCheckbox("x16 y584 w400 h24 -Theme", "Show this help when the builder opens")
    chk.Value := (IniRead(HelpIni, "Help", "ShowAtStart", "1") = "1") ? 1 : 0
    chk.OnEvent("Click", (*) => IniWrite(chk.Value ? 1 : 0, HelpIni, "Help", "ShowAtStart"))
    btn := HelpGui.AddButton("x576 y580 w100 h30", "Close")
    DarkTheme(btn)
    btn.OnEvent("Click", (*) => HelpGui.Hide())
    HelpGui.OnEvent("Close", (*) => HelpGui.Hide())
    pos := ""
    try {
        g.GetPos(&gx, &gy, &gw)
        pos := " x" (gx + gw + 8) " y" gy
    }
    HelpGui.Show("AutoSize" pos)
    ThemeTitleBar(HelpGui)
}

ReleaseHelpText() {
    return "
    (
HOW TO RELEASE A NEW VERSION          ([github.com/dxrksin/OLED-Engine](https://github.com/dxrksin/OLED-Engine))

There are 4 parts. Do them in this order:
   PART 1  Build the exe          (in this window)
   PART 2  Upload the code        (GitHub, main branch)
   PART 3  Publish the release    (GitHub Releases page)
   PART 4  Test the update


=========================================================
PART 1 - BUILD THE EXE
=========================================================
 Step 1. Choose the version number:
           Only fixed bugs?        ->  Patch bump
           Added something new?    ->  Minor bump   (most common)
           "Keep current version" is for TESTING only. Never publish it.

 Step 2. In the What's New box, type each change on its own line
         under New, Fixes or Performance. Leave unused headings empty.

 Step 3. Tick "Save version + What's New into OLED Engine.ahk".
         (Do this for every real release.)

 Step 4. Click "Compile Only" and wait until the status says
         "Compiled ... release folder updated".

 Step 5. Open the "release" folder. It now holds 3 files:
           OLED-Engine.exe       the app
           OLED-Engine.exe.sig   its signature
           release-notes.md      the text for the release description
         These two belong together. If you compile again, use the NEW
         pair (the SHA256 changes with every build).


=========================================================
PART 2 - UPLOAD THE CODE   (repo, main branch)
=========================================================
 Upload these:
   OLED Engine.ahk      (it now has the new version number)
   scripts\             App Automation.ahk and Updater.ahk
   assets\              icons and images
   README.md
   .gitignore           (the dot matters - yours is named "gitignore")

 Do NOT upload these (build output or your personal files):
   OLED Engine.exe, release\, config\, logs\, backups\, updates\
   AutoBuilder.ahk      (it contains your own folder path)

 Put this inside .gitignore so they are skipped automatically:
   OLED Engine.exe
   release/
   config/
   logs/
   backups/
   updates/
   oled_private.pem


=========================================================
PART 3 - PUBLISH THE RELEASE
=========================================================
 On GitHub go to: Releases > Draft a new release

 Step 1. Target: main
 Step 2. Tag: the letter v + the version, for example  v1.1.1
         It must be HIGHER than the last release, or the in-app
         updater will not offer it.
 Step 3. Title: OLED Engine v1.1.1
 Step 4. Description: open release\release-notes.md, copy ALL of it
         and paste it here. (It contains the SHA256 line the updater
         uses to check the download.)
 Step 5. Attach this file:  release\OLED-Engine.exe
         - Take it from the release folder, with the DASH in the name.
         - Do NOT use "OLED Engine.exe" from the main folder. GitHub
           turns spaces into dots and the updater would not find it.
         Also attach:        release\OLED-Engine.exe.sig
 Step 6. Keep "Set as the latest release" ticked.
         Leave "pre-release" and "draft" unticked.
 Step 7. Click Publish release.

 Optional: OLED.Engine.zip is not made by this builder and the updater
 ignores it. Attach it only if you want a script download.


=========================================================
PART 4 - TEST THE UPDATE
=========================================================
 Step 1. Run an OLDER OLED-Engine.exe.
 Step 2. Open Settings > Help / About > Check for Updates.
 Step 3. It should offer the new version and install it.
         If it does not, re-check the tag (higher?) and the file name
         (OLED-Engine.exe, with the dash).
    )"
}