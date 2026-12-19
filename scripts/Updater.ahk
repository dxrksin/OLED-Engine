; ==============================================================================
; Updater.ahk - "Check for Updates" for OLED Engine (GitHub Releases)
; ------------------------------------------------------------------------------
; How it works
;   1. Asks GitHub for the latest release of UPDATE_REPO (no account or API key needed).
;   2. Compares its tag (v1.0.2 -> 1.0.2) with APP_VERSION from the main script.
;   3. If newer and running as a compiled .exe: downloads the new exe into updates\,
;      checks it, swaps it in, and restarts. config\ (your settings) is never touched.
;      If running as a plain .ahk: just opens the release page.
;
; How to publish an update
;   - Bump APP_VERSION in OLED_Engine.ahk, compile, then create a GitHub Release
;     tagged v<APP_VERSION> and attach the exe named exactly as UPDATE_ASSET_NAME.
;   - Sign the exe with AutoBuilder and attach OLED-Engine.exe.sig too. The updater refuses
;     any update whose signature does not verify against the public key in this file.
;   - A SHA-256 is required. GitHub publishes one for each asset; a line like
;     SHA256: <64 hex characters>  in the release notes also works.
;
; Optional silent check at startup: the "Check at startup" tick on the Help / About tab
; (off by default, nothing is sent unless it is ticked; it is stored in config\settings.ini).
; ==============================================================================

UPDATE_REPO       := "dxrksin/OLED-Engine"   ; <-- CHANGE THIS, e.g. "dxrksin/OLED-Engine"
UPDATE_ASSET_NAME := "OLED-Engine.exe"              ; file name of the exe attached to each release

; Release signing key (public half of oled_private.pem). RSA-2048, SHA-256, PKCS#1 v1.5, as made by
; `openssl dgst -sha256 -sign`. Big-endian hex, same bytes as `openssl rsa -pubin -modulus`.
UPDATE_PUBKEY_MODULUS  := "d42419a59aa48b85c1a068f47244de777942f2a0dc59db53e263c7a0bc2dd10925b9acf42b7a8db589be17b22d8636a9fff026a8ea5819aa748da98650aec0ae9c234ac07ad1bfc444a934de2431642f79522a1b6b91e3571c774a1e8a572cb0e761475938045e8f132975dba6c69f7208ab3de9ccad828f838b09da33cb0a69fce637849d73cb43c44f77653edf6c41d367a9cb7d8c7f3ba4f938e27e5e7427c6e5ddecf9167bd9aa3626d3fa5ac15ef98d12b182532c99beefb36288fdd0f7b9ca01cf88bad5122f41d202d49afbde1100853713be2656f15f7f6507190c9daf9e03716cab0685166d91fc7de26d052f351e1ab02397c336df57d9f3db845b"
UPDATE_PUBKEY_EXPONENT := "010001"

UpdateStatusCtrl := ""
UpdateInstallActive := false    ; true while an update is downloading / installing, so the startup cleanup stays away

; The Settings window hands us its little status label so results can be shown under the button.
SetUpdateStatusCtrl(ctrl) {
    global UpdateStatusCtrl
    UpdateStatusCtrl := ctrl
}

SetUpdateStatus(text) {
    global UpdateStatusCtrl
    try UpdateStatusCtrl.Text := text
}

; Called once at startup from the main script.
InitUpdater() {
    global IniPath
    SetTimer(UpdaterCleanup, -20000)   ; leftovers from a previous update (the old exe is still closing)
    if (IniRead(IniPath, "Updates", "AutoCheck", "0") = "1") {
        SetTimer(() => CheckForUpdates(true), -30000)
    }
}

; silent = true: never shows a dialog, only a tray notice when something newer exists.
CheckForUpdates(silent := false) {
    global UPDATE_REPO, APP_VERSION
    static busy := false
    if busy {
        return
    }
    busy := true
    try {
        if InStr(UPDATE_REPO, "YOUR_GITHUB") {
            SetUpdateStatus("Updates are not set up yet")
            if !silent {
                MsgBox("Updates are not set up yet.`n`nOpen scripts\Updater.ahk and set UPDATE_REPO to your GitHub repository.", "Check for Updates", "Iconi")
            }
            return
        }

        SetUpdateStatus("Checking...")
        try {
            info := FetchLatestRelease()
        } catch as err {
            SetUpdateStatus("Could not check for updates")
            if !silent {
                MsgBox("Could not check for updates:`n" err.Message, "Check for Updates", "Icon!")
            }
            return
        }

        if !IsNewerVersion(info["version"], APP_VERSION) {
            SetUpdateStatus("You're on the latest version (v" APP_VERSION ") - checked " FormatTime(, "HH:mm"))
            if !silent {
                MsgBox("You're up to date (v" APP_VERSION ").", "Check for Updates", "Iconi")
            }
            return
        }

        SetUpdateStatus("Version " info["version"] " is available")
        if silent {
            try TrayTip("Version " info["version"] " is available. Open Settings > Help / About and click Check for Updates.", "OLED Engine", 1)
            return
        }

        page := "https://github.com/" UPDATE_REPO "/releases/latest"
        head := "Version " info["version"] " is available (you have v" APP_VERSION ")."
        if (!A_IsCompiled || info["url"] = "") {
            if (MsgBox(head "`n`nOpen the download page?", "Check for Updates", "YesNo Iconi") = "Yes") {
                RunAsDesktopUser(page)
            }
            return
        }

        if (MsgBox(head "`n`nInstall it now? OLED Engine will restart. Your settings are kept.", "Check for Updates", "YesNo Iconi") != "Yes") {
            return
        }
        InstallUpdate(info)
    } finally {
        busy := false
    }
}
; Sends an asynchronous request and waits in short steps, so dimming, hotkeys and timers keep running meanwhile.
UpdaterSend(req, maxSec) {
    req.Send()
    start := A_TickCount
    while !req.WaitForResponse(0) {    ; throws if the connection fails
        if (A_TickCount - start > maxSec * 1000) {
            req.Abort()
            throw Error("The server took too long to answer.")
        }
        Sleep(50)
    }
}

; Returns Map("version", "url", "hash"). Throws on any network / parsing problem.
FetchLatestRelease() {
    global UPDATE_REPO, UPDATE_ASSET_NAME
    req := ComObject("WinHttp.WinHttpRequest.5.1")
    req.SetTimeouts(5000, 5000, 10000, 15000)
    req.Open("GET", "https://api.github.com/repos/" UPDATE_REPO "/releases/latest", true)    ; true = asynchronous
    req.SetRequestHeader("User-Agent", "OLED-Engine-Updater")
    req.SetRequestHeader("Accept", "application/vnd.github+json")
    UpdaterSend(req, 35)
    if (req.Status != 200) {
        throw Error("GitHub answered with status " req.Status " (check UPDATE_REPO and that a release exists).")
    }
    json := req.ResponseText

    if !RegExMatch(json, '"tag_name"\s*:\s*"[vV]?([^"]+)"', &tag) {
        throw Error("The latest release has no version tag.")
    }
    info := Map("version", tag[1], "url", "", "sigUrl", "", "hash", "")

    assetName := StrReplace(UPDATE_ASSET_NAME, ".", "\.")
    assetRe := '"browser_download_url"\s*:\s*"(https://github\.com/' UPDATE_REPO '/releases/download/[^"]*/' assetName ')"'
    if RegExMatch(json, assetRe, &asset) {
        info["url"] := asset[1]
    }
    sigRe := '"browser_download_url"\s*:\s*"(https://github\.com/' UPDATE_REPO '/releases/download/[^"]*/' assetName '\.sig)"'
    if RegExMatch(json, sigRe, &sigM) {
        info["sigUrl"] := sigM[1]
    }
    ; GitHub's own digest for this asset first, otherwise the line in the release notes
    digestRe := 's)"name"\s*:\s*"' assetName '"(?:(?!"browser_download_url").)*?"digest"\s*:\s*"sha256:([0-9a-f]{64})"'
    bodyText := InStr(json, '"body"') ? SubStr(json, InStr(json, '"body"')) : ""
    if (RegExMatch(json, digestRe, &hash) || RegExMatch(bodyText, 'i)sha-?256.{0,12}?([0-9a-f]{64})', &hash)) {
        info["hash"] := StrLower(hash[1])
    }
    return info
}

InstallUpdate(info) {
    global UpdatesDir, UpdateInstallActive
    SetTimer(UpdaterCleanup, 0)    ; the start-up clean-up must not delete staging files while an install is running
    UpdateInstallActive := true
    ; Elevated: stage where only administrators can write, so the file cannot be swapped before it is installed
    stageDir := A_IsAdmin ? A_ProgramFiles "\OLEDEngineUpdate" : UpdatesDir
    newExe := stageDir "\new.exe"
    newSig := stageDir "\new.exe.sig"
    oldExe := UpdatesDir "\old.exe"
    swapped := false
    try {
        if (info["hash"] = "") {
            throw Error("The release has no SHA-256 to check the download against.")
        }
        if (info["sigUrl"] = "") {
            throw Error("The release has no signature file (OLED-Engine.exe.sig), so it was not installed.")
        }
        DirCreate(UpdatesDir)
        DirCreate(stageDir)
        try FileDelete(newExe)
        try FileDelete(newSig)
        try FileDelete(oldExe)

        SetUpdateStatus("Downloading...")
        UpdaterDownload(info["url"], newExe)
        UpdaterDownload(info["sigUrl"], newSig)

        ; Checks before touching the running exe
        if (FileGetSize(newExe) < 100000) {
            throw Error("The download looks incomplete.")
        }
        f := FileOpen(newExe, "r")
        sig := f.Read(2)
        f.Close()
        if (sig != "MZ") {
            throw Error("The download is not a Windows program.")
        }
        if (UpdaterSha256(newExe) != info["hash"]) {
            throw Error("The download failed its SHA-256 check, so it was not installed.")
        }
        ; The exe must carry a valid signature from the release key. Checked on the hash computed here, in this process.
        if !UpdaterVerifySignature(info["hash"], newSig) {
            throw Error("The download's signature is not valid for the OLED Engine release key, so it was not installed.")
        }

        ; Safety net: settings backup + flush presets before restarting
        try BackupSettingsNow(true, " (before update)")
        try {
            SetTimer(SavePresetsToIni, 0)
            SavePresetsToIni()
        }

        ; Windows will not let you overwrite a running exe, but it does let you rename it.
        FileMove(A_ScriptFullPath, oldExe, 1)
        swapped := true
        FileMove(newExe, A_ScriptFullPath, 1)
        if (UpdaterSha256(A_ScriptFullPath) != info["hash"]) {
            throw Error("The installed file did not match the download.")
        }
        ; Hand off the single-instance mutex so the updated copy waits for this exit instead of colliding on ERROR_ALREADY_EXISTS.
        ReleaseSingleInstanceMutex()
        Run('"' A_ScriptFullPath '" --wait-pid ' ProcessExist())
    } catch as err {
        AcquireSingleInstanceMutex()
        note := "Nothing was changed."
        if swapped {
            try {
                FileMove(oldExe, A_ScriptFullPath, 1)   ; roll back
            } catch {
                note := "The previous version is at:`n" oldExe
            }
        }
        try FileDelete(newExe)
        try FileDelete(newSig)
        UpdateInstallActive := false
        MsgBox("The update could not be installed:`n" err.Message "`n`n" note, "Check for Updates", "Icon!")
        return
    }
    ExitApp()
}

; HTTPS downloads from GitHub only. Redirects are followed by hand so that every hop is checked.
UpdaterDownload(url, dest) {
    allowed := "i)^https://(github\.com|objects\.githubusercontent\.com|release-assets\.githubusercontent\.com)/"
    Loop 6 {
        if !(url ~= allowed) {
            throw Error("The download address is not an approved GitHub address.")
        }
        req := ComObject("WinHttp.WinHttpRequest.5.1")
        req.SetTimeouts(5000, 5000, 15000, 60000)
        req.Open("GET", url, true)
        req.Option[6] := false     ; no automatic redirects
        req.SetRequestHeader("User-Agent", "OLED-Engine-Updater")
        UpdaterSend(req, 300)
        status := req.Status
        if (status = 200) {
            stream := ComObject("ADODB.Stream")
            stream.Type := 1
            stream.Open()
            stream.Write(req.ResponseBody)
            stream.SaveToFile(dest, 2)
            stream.Close()
            return
        }
        if (status != 301 && status != 302 && status != 303 && status != 307 && status != 308) {
            throw Error("The download failed with status " status ".")
        }
        url := req.GetResponseHeader("Location")
    }
    throw Error("The download was redirected too many times.")
}

; Runs shortly after startup: files the old exe away as a one-step rollback copy and clears staging.
UpdaterCleanup() {
    global UpdatesDir, BackupsDir, UpdateInstallActive
    if UpdateInstallActive {
        return    ; an update started in the first seconds after launch: do not delete its files
    }
    oldExe := UpdatesDir "\old.exe"
    if FileExist(oldExe) {
        try {
            DirCreate(BackupsDir "\auto")
            FileMove(oldExe, BackupsDir "\auto\previous-version.exe", 1)
        }
    }
    try FileDelete(UpdatesDir "\new.exe")
    try FileDelete(UpdatesDir "\new.exe.sig")
    try DirDelete(UpdatesDir)   ; only succeeds when empty
    if A_IsAdmin {
        try FileDelete(A_ProgramFiles "\OLEDEngineUpdate\new.exe")
        try FileDelete(A_ProgramFiles "\OLEDEngineUpdate\new.exe.sig")
        try DirDelete(A_ProgramFiles "\OLEDEngineUpdate")
    }
}

; SHA-256 computed in this process with Windows' bcrypt.dll. Returns "" if anything fails.
UpdaterSha256(path) {
    hAlg := 0, hHash := 0, hex := ""
    try {
        if DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &hAlg, "WStr", "SHA256", "Ptr", 0, "UInt", 0)
            return ""
        if DllCall("bcrypt\BCryptCreateHash", "Ptr", hAlg, "Ptr*", &hHash, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt", 0, "UInt", 0)
            return ""
        f := FileOpen(path, "r")
        f.Pos := 0
        chunk := Buffer(1048576)
        while (n := f.RawRead(chunk)) {
            if DllCall("bcrypt\BCryptHashData", "Ptr", hHash, "Ptr", chunk, "UInt", n, "UInt", 0)
                return ""
        }
        f.Close()
        digest := Buffer(32, 0)
        if DllCall("bcrypt\BCryptFinishHash", "Ptr", hHash, "Ptr", digest, "UInt", 32, "UInt", 0)
            return ""
        Loop 32
            hex .= Format("{:02x}", NumGet(digest, A_Index - 1, "UChar"))
    } finally {
        if hHash
            DllCall("bcrypt\BCryptDestroyHash", "Ptr", hHash)
        if hAlg
            DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
    }
    return hex
}

;; hex text -> raw bytes
UpdaterHexToBuf(hex) {
    n := StrLen(hex) // 2
    buf := Buffer(n, 0)
    Loop n
        NumPut("UChar", Integer("0x" SubStr(hex, A_Index * 2 - 1, 2)), buf, A_Index - 1)
    return buf
}

; True only if sigPath holds a valid RSA PKCS#1 v1.5 / SHA-256 signature over the given SHA-256 (hex) made by the
; key embedded above. Any problem at all returns false.
UpdaterVerifySignature(hashHex, sigPath) {
    global UPDATE_PUBKEY_MODULUS, UPDATE_PUBKEY_EXPONENT
    hAlg := 0, hKey := 0, ok := false
    try {
        if (!RegExMatch(hashHex, "^[0-9a-f]{64}$") || !FileExist(sigPath) || FileGetSize(sigPath) != 256)
            return false
        sig := FileRead(sigPath, "RAW")
        digest := UpdaterHexToBuf(hashHex)
        modulus := UpdaterHexToBuf(UPDATE_PUBKEY_MODULUS)
        expo := UpdaterHexToBuf(UPDATE_PUBKEY_EXPONENT)
        ; BCRYPT_RSAKEY_BLOB: "RSA1", bit length, exponent size, modulus size, prime sizes (0), then exponent and modulus
        blob := Buffer(24 + expo.Size + modulus.Size, 0)
        NumPut("UInt", 0x31415352, "UInt", modulus.Size * 8, "UInt", expo.Size, "UInt", modulus.Size, "UInt", 0, "UInt", 0, blob)
        DllCall("kernel32\RtlMoveMemory", "Ptr", blob.Ptr + 24, "Ptr", expo, "UPtr", expo.Size)
        DllCall("kernel32\RtlMoveMemory", "Ptr", blob.Ptr + 24 + expo.Size, "Ptr", modulus, "UPtr", modulus.Size)
        if DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &hAlg, "WStr", "RSA", "Ptr", 0, "UInt", 0)
            return false
        if DllCall("bcrypt\BCryptImportKeyPair", "Ptr", hAlg, "Ptr", 0, "WStr", "RSAPUBLICBLOB", "Ptr*", &hKey
            , "Ptr", blob, "UInt", blob.Size, "UInt", 0)
            return false
        algName := Buffer(16, 0)
        StrPut("SHA256", algName, 7, "UTF-16")
        padInfo := Buffer(A_PtrSize, 0)    ; BCRYPT_PKCS1_PADDING_INFO { LPCWSTR pszAlgId }
        NumPut("Ptr", algName.Ptr, padInfo)
        ; BCRYPT_PAD_PKCS1 = 2. Returns 0 (STATUS_SUCCESS) only for a valid signature.
        ok := (DllCall("bcrypt\BCryptVerifySignature", "Ptr", hKey, "Ptr", padInfo, "Ptr", digest, "UInt", 32
            , "Ptr", sig, "UInt", 256, "UInt", 2) = 0)
    } catch {
        ok := false
    } finally {
        if hKey
            DllCall("bcrypt\BCryptDestroyKey", "Ptr", hKey)
        if hAlg
            DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
    }
    return ok
}

IsNewerVersion(remote, current) {
    r := UpdaterVersionParts(remote)
    l := UpdaterVersionParts(current)
    Loop Max(r.Length, l.Length) {
        rv := (A_Index <= r.Length) ? r[A_Index] : 0
        lv := (A_Index <= l.Length) ? l[A_Index] : 0
        if (rv != lv) {
            return rv > lv
        }
    }
    return false
}

UpdaterVersionParts(v) {
    parts := []
    for p in StrSplit(v, ".") {
        n := RegExReplace(p, "\D.*$")
        parts.Push(n = "" ? 0 : Integer(n))
    }
    return parts
}