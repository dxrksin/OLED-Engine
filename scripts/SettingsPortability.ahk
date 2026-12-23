#Requires AutoHotkey v2.0
; ==============================================================================
; SettingsPortability.ahk  -  settings export / import (one portable file) and "Reset This Tab"
; Part of OLED Engine; do not run on its own.
; Also holds the General tab's settings backup / restore (GetSettingsBackupDirs, OpenSettingsFolder, BackupSettingsNow, RestoreSettingsBackup).
; ==============================================================================

; Only these files are exported / imported (stats history is deliberately not included)
PortableFileNames() {
    return ["settings.ini", "OLED Engine.presets.ini", "AutomationConfig.ini", "panel_zones.ini", "zone_dimming.ini"]
}

; Values that belong to THIS PC: an import keeps the local value
PortableLocalKeys() {
    return [["settings.ini", "General", "DebugLogPath"]
          , ["settings.ini", "General", "HideTrayIcon"]
          , ["settings.ini", "General", "StartWin"]
          , ["settings.ini", "App", "UtilOpenSettingsHotkey"]
          , ["settings.ini", "Updates", "AutoCheck"]
          , ["AutomationConfig.ini", "General", "ForceClose"]
          , ["AutomationConfig.ini", "Paths", "NpiExe"]
          , ["AutomationConfig.ini", "Paths", "NipOff"]
          , ["AutomationConfig.ini", "Paths", "NipOn"]
          , ["AutomationConfig.ini", "State", "LastGsyncState"]]
}

; Removes this-PC values and the cached exe paths ([IconPaths] / [Icons]) from one file's text
StripLocalEntries(name, text) {
    out := ""
    section := ""
    for line in StrSplit(StrReplace(text, "`r", ""), "`n") {
        if RegExMatch(line, "^\s*\[(.*?)\]", &m) {
            section := Trim(m[1])
        }
        if ((name = "AutomationConfig.ini" && section = "IconPaths") || (name = "panel_zones.ini" && section = "Icons")) {
            continue
        }
        key := InStr(line, "=") ? Trim(SubStr(line, 1, InStr(line, "=") - 1)) : ""
        isLocal := false
        for k in PortableLocalKeys() {
            if (k[1] = name && k[2] = section && k[3] = key) {
                isLocal := true
            }
        }
        if !isLocal {
            out .= line "`r`n"
        }
    }
    return out
}

ExportSettings() {
    global ConfigDir, SettingsApplyBtn, SettingsGui, APP_VERSION
    if IsObject(SettingsGui) {
        SettingsGui.Opt("+OwnDialogs")
    }
    if (IsObject(SettingsApplyBtn) && SettingsApplyBtn.Enabled) {
        if (MsgBox("You have changes that are not applied yet. They will NOT be in the export.`n`nExport the last applied settings?", "Export settings", "YesNo Icon?") != "Yes") {
            return
        }
    }
    dest := FileSelect("S16", A_Desktop "\OLED Engine settings.oesettings", "Export settings", "OLED Engine settings (*.oesettings)")
    if (dest = "") {
        return
    }
    if !RegExMatch(dest, "i)\.oesettings$") {
        dest .= ".oesettings"
    }
    try {
        SaveSettingsToIni()
        SavePresetsToIni()
        out := "; OLED Engine settings export v1 (app " APP_VERSION ")`n"
        count := 0
        for name in PortableFileNames() {
            src := ConfigDir "\" name
            if !FileExist(src) {
                continue
            }
            text := (name = "OLED Engine.presets.ini") ? FileRead(src, "UTF-8") : FileRead(src)
            out .= "@@FILE " name "`n" RTrim(StripLocalEntries(name, text), "`r`n") "`n"
            count += 1
        }
        f := FileOpen(dest, "w", "UTF-8")
        f.Write(out)
        f.Close()
        MsgBox("Settings exported to:`n" dest, "Export settings", "Iconi")
    } catch as err {
        MsgBox("Export failed:`n" err.Message, "Export settings", "Icon!")
    }
}

; Returns Map(file name -> text). Unknown file names are ignored.
ParseSettingsPackage(text) {
    files := Map()
    allowed := Map()
    allowed.CaseSense := "Off"
    for name in PortableFileNames() {
        allowed[name] := name
    }
    lines := StrSplit(StrReplace(text, "`r", ""), "`n")
    if (lines.Length = 0 || !InStr(lines[1], "OLED Engine settings export v1")) {
        return files
    }
    cur := ""
    for line in lines {
        if (SubStr(line, 1, 7) = "@@FILE ") {
            name := Trim(SubStr(line, 8))
            cur := allowed.Has(name) ? allowed[name] : ""
            if (cur != "") {
                files[cur] := ""
            }
        } else if (cur != "") {
            ; Settings values are later written into the script, so quotes are removed
            if (cur = "settings.ini") {
                line := StrReplace(line, '"', "")
            }
            files[cur] .= line "`r`n"
        }
    }
    return files
}

ImportSettings() {
    global ConfigDir, IniPath, SettingsGui, Run_As_Admin, Never_Dim_On_Share, SkipCareSave
    if IsObject(SettingsGui) {
        SettingsGui.Opt("+OwnDialogs")
    }
    picked := FileSelect(1, A_Desktop, "Import settings", "OLED Engine settings (*.oesettings)")
    if (picked = "") {
        return
    }
    try {
        files := ParseSettingsPackage(FileRead(picked, "UTF-8"))
    } catch as err {
        MsgBox("That file could not be read:`n" err.Message, "Import settings", "Icon!")
        return
    }
    if !files.Has("settings.ini") {
        MsgBox("That is not a valid OLED Engine settings file.", "Import settings", "Icon!")
        return
    }
    ask := "Import settings from:`n" picked "`n`nThis replaces your settings, presets, zones and automation lists, then reloads OLED Engine."
        . "`nPaths specific to this PC are kept. A safety backup is made first."
    if (MsgBox(ask, "Import settings", "YesNo Icon? Default2") != "Yes") {
        return
    }
    ; Nothing pending may overwrite the imported files
    CloseSettingsGui()
    CancelPendingSaves()
    if (BackupSettingsNow(true, " (before import)") = "") {
        return
    }
    keep := []
    for k in PortableLocalKeys() {
        path := ConfigDir "\" k[1]
        keep.Push({ name: k[1], path: path, sec: k[2], key: k[3], val: IniRead(path, k[2], k[3], "") })
    }
    localAdmin := Run_As_Admin
    try {
        for name, text in files {
            f := FileOpen(ConfigDir "\" name, "w", (name = "OLED Engine.presets.ini") ? "UTF-8" : "UTF-16")
            f.Write(StripLocalEntries(name, text))
            f.Close()
        }
        for item in keep {
            if (files.Has(item.name) && item.val != "") {
                IniWrite(item.val, item.path, item.sec, item.key)
            }
        }
        ; An imported automation list can close programs, so it stays off until you turn it on yourself
        if files.Has("AutomationConfig.ini") {
            IniWrite(0, ConfigDir "\AutomationConfig.ini", "General", "Enabled")
        }
        ; Load everything into memory, so the script lines and the exit handlers match the imported files
        LoadPresetsFromIni()
        Run_As_Admin := localAdmin
        SavePresetsToIni()
        LoadAutomationConfig()
        SyncDraftFromConfig()
        PanelZones.Load()
        PanelZones.DiscardDraft()
        ZoneDimming.LoadConfig()
        ZoneDimming.DiscardDraft()
        TaskbarDimming.LoadSettings()
        Never_Dim_On_Share := (IniRead(IniPath, "NeverDim", "OnShare", "1") != "0")
        LoadSettingsFromIni()
        LoadAppSettingsFromIni(true)
        SaveSettingsToScript()
    } catch as err {
        MsgBox("Import failed part-way:`n" err.Message "`n`nUse Restore Backup and pick the folder marked 'before import'.", "Import settings", "Icon!")
        return
    }
    SkipCareSave := true    ; the exit handlers must not overwrite the OLED-care stats that were just imported
    CancelPendingSaves()
    SafeReload()
}

; ------------------------------------------------------------------------------
; Reset This Tab: changes the controls only; Apply saves, Cancel discards
; ------------------------------------------------------------------------------
TabResetStore() {
    static m := Map()    ; tab index -> {name, fn}
    return m
}

UpdateResetTabButton(btn, tabIdx) {
    btn.Visible := TabResetStore().Has(tabIdx)
}

ResetCurrentTab(tabIdx) {
    global SettingsGui
    m := TabResetStore()
    if !m.Has(tabIdx) {
        return
    }
    item := m[tabIdx]
    SettingsGui.Opt("+OwnDialogs")
    if (MsgBox("Reset the " item.name " tab to its defaults?`n`n" item.note "`n`nNothing is saved until you click Apply.", "Reset This Tab", "YesNo Icon? Default2") != "Yes") {
        return
    }
    item.fn.Call()
    MarkSettingsDirty()
}

SetCtl(ctrl, val) {
    ctrl.Value := val
    ctrl.Redraw()
}

ResetAppsTab(ui) {
    global Default_Media_Player_Processes, Default_Browser_Processes
    SetCtl(ui.share, 1)
    ui.comp.Value := ""
    for , chk in ui.compSdr {
        chk.Value := 0
    }
    ui.excluded.Value := ""
    ui.players.Value := JoinArray(Default_Media_Player_Processes, ", ")
    ui.browsers.Value := JoinArray(Default_Browser_Processes, ", ")
}

ResetGeneralTab(ui) {
    global trayDraftRef, trayRefreshFn
    SetCtl(ui.startWin, 0)
    SetCtl(ui.startMin, 0)
    SetCtl(ui.hideTray, 0)
    SetCtl(ui.dimChk, 0)
    SetCtl(ui.wakeChk, 0)
    ui.dimSound.Text := "Gentle Bell"
    ui.wakeSound.Text := "Calm Rise"
    SetCtl(ui.volume, 1)
    ui.volumeTxt.Text := "2 / 4"
    trayDraftRef.Length := 0
    for item in GetDefaultTrayItems() {
        trayDraftRef.Push(item)
    }
    trayRefreshFn.Call(0)
}

ResetCareTab(ui) {
    SetCtl(ui.deskHide, 0)
    SetCtl(ui.cursorHide, 0)
    ui.deskIdle.Value := 5
    SetCtl(ui.remind, 0)
    ui.days.Value := 7
    ui.hours.Value := 0
    ui.mins.Value := 0
    ui.style.Text := "Popup"
    ui.popupSound.Text := "Calm Rise"
    ui.popupMon.Value := MonitorGetPrimary()
    ui.syncDesk.Call()
    ui.syncRemind.Call()
    tb := TaskbarDimming.Ui
    if IsObject(tb) {
        SetCtl(tb.chk, 0)
        SetCtl(tb.auto, 0)
        tb.sty.Value := 1
        SetCtl(tb.hover, 1)
        SetCtl(tb.sld, 60)
        tb.pct.Text := "60%"
        tb.ddl.Value := 1
        SetCtl(tb.sldDly, TaskbarDimming.HOVER_RELEASE_MS)
        tb.txtDly.Text := TaskbarDimming.HOVER_RELEASE_MS " ms"
        SetCtl(tb.sldFade, TaskbarDimming.FADE_IN_MS)
        tb.txtFade.Text := TaskbarDimming.FADE_IN_MS " ms"
        SetControlsEnabled([tb.sty, tb.lbl, tb.sld, tb.pct, tb.lblM, tb.ddl, tb.hover, tb.lblDly, tb.sldDly, tb.txtDly, tb.lblFade, tb.sldFade, tb.txtFade], false)
        TaskbarDimming.Preview()
    }
}

ResetZonesTab() {
    PanelZones.ResetTab()    ; per-app and per-zone values
    ctl := PanelZones._Ctl
    PanelZones._DEnabled := false
    PanelZones._DDim := 100
    PanelZones._DFade := 300
    SetCtl(ctl["chkOn"], 0)
    SetCtl(ctl["sldDim"], 100)
    ctl["txtDim"].Text := "100%"
    SetCtl(ctl["sldFade"], 300)
    ctl["txtFade"].Text := "300 ms"
    PanelZones._StopPreview()
    PanelZones._ApplyEnabled()
}

ResetAutomationTab() {
    global AutoUI, DraftCfg
    DraftCfg["Enabled"] := 0
    DraftCfg["GsyncEnabled"] := 0
    DraftCfg["ForceClose"] := 0
    SetCtl(AutoUI["ChkForceClose"], 0)
    DraftCfg["ExitDelaySec"] := 6
    SetCtl(AutoUI["ChkEnabled"], 0)
    SetCtl(AutoUI["ChkGsync"], 0)
    AutoUI["UdDelay"].Value := 6
    UpdateAutomationControlsState()
    MarkAutomationDirty()
}

; ==============================================================================
; SETTINGS BACKUP (General tab): open the config folder, back up, restore
; ==============================================================================
GetSettingsBackupDirs() {
    global ConfigDir
    return [["config", ConfigDir]]
}

OpenSettingsFolder() {
    global IniPath
    SplitPath(IniPath, , &iniDir)
    if !DirExist(iniDir) {
        try DirCreate(iniDir)
    }
    RunAsDesktopUser(A_WinDir "\explorer.exe", '"' iniDir '"')
}

; Copies the script (it stores most settings inside itself) and every .ini into backups\Backup <date time>.
; Returns the new backup folder, or "" if it failed.
BackupSettingsNow(quiet := false, tag := "") {
    root := A_ScriptDir "\backups"
    dest := root "\Backup " FormatTime(, "yyyy-MM-dd HHmmss") tag
    count := 0
    try {
        DirCreate(dest)
        if (!A_IsCompiled && FileExist(A_ScriptFullPath)) {
            FileCopy(A_ScriptFullPath, dest "\" A_ScriptName, 1)
            count += 1
        }
        for spec in GetSettingsBackupDirs() {
            if !DirExist(spec[2]) {
                continue
            }
            DirCreate(dest "\" spec[1])
            Loop Files, spec[2] "\*.ini" {
                FileCopy(A_LoopFilePath, dest "\" spec[1] "\" A_LoopFileName, 1)
                count += 1
            }
        }
    } catch as err {
        MsgBox("Backup failed:`n" err.Message, "Settings Backup", "Icon!")
        return ""
    }
    if !quiet {
        MsgBox("Backed up " count " file(s) to:`n" dest, "Settings Backup", "Iconi")
    }
    return dest
}

RestoreSettingsBackup() {
    global SkipCareSave
    global ConfigDir
    root := A_ScriptDir "\backups"
    try DirCreate(root)
    picked := DirSelect("*" root, 0, "Pick a backup folder to restore")
    if (picked = "") {
        return
    }
    picked := RTrim(picked, "\")
    scriptSrc := picked "\" A_ScriptName
    ; Only backups from our own backups folder may replace the script (it is code that gets run)
    ownBackup := InStr(picked "\", root "\") = 1 && !InStr(picked, "\..")
    hasScript := (ownBackup && !A_IsCompiled && FileExist(scriptSrc))
    hasIni := false
    specs := GetSettingsBackupDirs()
    specs.Push(["data-config", ConfigDir])   ; backups made by older versions used this folder name
    for spec in specs {
        if DirExist(picked "\" spec[1]) {
            hasIni := true
        }
    }
    if (!hasScript && !hasIni) {
        MsgBox("That folder doesn't look like an OLED Engine backup.", "Restore Backup", "Icon!")
        return
    }
    ask := "Restore settings from:`n" picked "`n`nThis replaces your current settings files"
        . (hasScript ? " and the script file" : "") ", then reloads OLED Engine."
        . "`nA safety copy of your current settings is made first."
    if (MsgBox(ask, "Restore Backup", "YesNo Icon?") != "Yes") {
        return
    }
    if (BackupSettingsNow(true, " (before restore)") = "") {
        return
    }
    CancelPendingSaves()
    SkipCareSave := true
    try {
        for spec in specs {
            srcDir := picked "\" spec[1]
            if !DirExist(srcDir) {
                continue
            }
            DirCreate(spec[2])
            Loop Files, srcDir "\*.ini" {
                FileCopy(A_LoopFilePath, spec[2] "\" A_LoopFileName, 1)
            }
        }
        ScrubRestoredSettings(ownBackup)
        if hasScript {
            FileCopy(scriptSrc, A_ScriptFullPath, 1)
        }
    } catch as err {
        SkipCareSave := false
        MsgBox("Restore failed part-way:`n" err.Message "`n`nYour previous settings were saved in the 'backups' folder (marked 'before restore').", "Restore Backup", "Icon!")
        return
    }
    SafeReload()
}

; A restored file gets the same checks as an imported one
ScrubRestoredSettings(ownBackup) {
    global ConfigDir
    try IniDelete(ConfigDir "\AutomationConfig.ini", "IconPaths")
    try IniDelete(ConfigDir "\panel_zones.ini", "Icons")
    for k in [["settings.ini", "General", "DebugLogPath"], ["AutomationConfig.ini", "Paths", "NpiExe"]
            , ["AutomationConfig.ini", "Paths", "NipOff"], ["AutomationConfig.ini", "Paths", "NipOn"]] {
        path := ConfigDir "\" k[1]
        val := IniRead(path, k[2], k[3], "")
        if (val != "" && !IsLocalPath(val)) {
            IniDelete(path, k[2], k[3])
        }
    }
    if (!ownBackup && FileExist(ConfigDir "\AutomationConfig.ini")) {
        IniWrite(0, ConfigDir "\AutomationConfig.ini", "General", "Enabled")
        IniWrite(0, ConfigDir "\AutomationConfig.ini", "General", "ForceClose")
    }
}
