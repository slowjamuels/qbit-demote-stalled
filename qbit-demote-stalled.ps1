<#
.SYNOPSIS
    Moves stalled qBittorrent downloads down 1 spot in the queue after a wait period.

.DESCRIPTION
    Connects to the qBittorrent Web UI API, tracks how long each torrent has been in the
    'stalledDL' state, and calls decreasePrio (down 1 spot) once it has been stalled for
    at least WaitMinutes. After moving a torrent down, its timer resets so it waits again
    before being moved down another spot.

    Run this periodically (e.g. every 1-2 minutes) via Windows Task Scheduler.
#>

param(
    [string]$BaseUrl     = "http://localhost:8090",
    [string]$Username    = "",
    [string]$Password    = "",
    [int]$WaitMinutes    = 5,
    [string]$StateFile   = (Join-Path $PSScriptRoot "qbit-stalled-state.json"),
    [string]$LogFile     = (Join-Path $PSScriptRoot "qbit-demote-stalled.log")
)

$ErrorActionPreference = "Stop"

function Write-Log {
    param([string]$Message)
    $timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    "$timestamp  $Message" | Add-Content -Path $LogFile -Encoding UTF8
}

function Get-UnixTime {
    return [int64]((Get-Date).ToUniversalTime() - [datetime]"1970-01-01").TotalSeconds
}

# 1. Authenticate with qBittorrent Web UI (when credentials are provided)
$session = New-Object Microsoft.PowerShell.Commands.WebRequestSession
$headers = @{
    Referer = $BaseUrl
    Origin  = $BaseUrl
}

if ($Username -ne "" -or $Password -ne "") {
    try {
        $loginResponse = Invoke-RestMethod `
            -Uri "$BaseUrl/api/v2/auth/login" `
            -Method Post `
            -Headers $headers `
            -Body @{ username = $Username; password = $Password } `
            -WebSession $session

        if ($loginResponse -and $loginResponse -ne "Ok.") {
            Write-Log "ERROR: Login failed ($loginResponse)."
            Write-Error "qBittorrent login failed ($loginResponse)."
            exit 1
        }
    } catch {
        $status = if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 0 }
        if ($status -eq 401 -or $status -eq 403) {
            Write-Log "ERROR: Login rejected (HTTP $status). Check Web UI username/password."
            Write-Error "qBittorrent login rejected (HTTP $status). Check Web UI username/password."
            exit 1
        }
        # qBittorrent may not be running; exit quietly without touching state
        exit 0
    }
}

# 2. Fetch currently stalled downloading torrents
try {
    $rawTorrents = Invoke-RestMethod `
        -Uri "$BaseUrl/api/v2/torrents/info?filter=stalled_downloading" `
        -Method Get `
        -Headers $headers `
        -WebSession $session
    # Unroll explicitly for Windows PowerShell 5.1 Invoke-RestMethod array behavior
    $torrents = @($rawTorrents | ForEach-Object { $_ })
} catch {
    $status = if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 0 }
    if ($status -eq 401 -or $status -eq 403) {
        Write-Log "ERROR: HTTP $status. Check Web UI credentials or enable localhost auth bypass."
        Write-Error "HTTP $status from qBittorrent Web UI. Check credentials or enable 'Bypass authentication for clients on localhost'."
        exit 1
    }
    # qBittorrent not reachable; exit quietly without touching state
    exit 0
}

# Only consider queued downloads (priority > 0) that are in stalledDL state
$stalled = @($torrents | Where-Object { $_.state -eq "stalledDL" -and $_.priority -gt 0 })

# 3. Load previous state (hash -> unix timestamp when first seen stalled)
$oldState = @{}
if (Test-Path $StateFile) {
    try {
        $raw = Get-Content -Path $StateFile -Raw -Encoding UTF8
        if ($raw -and $raw.Trim() -ne "") {
            $parsed = $raw | ConvertFrom-Json
            foreach ($prop in $parsed.PSObject.Properties) {
                $oldState[$prop.Name] = [int64]$prop.Value
            }
        }
    } catch {
        $oldState = @{}
    }
}

$now = Get-UnixTime
$waitSeconds = $WaitMinutes * 60
$newState = [ordered]@{}

# Sort descending by priority so moving multiple stalled torrents down doesn't leapfrog
$stalled = @($stalled | Sort-Object -Property priority -Descending)

foreach ($t in $stalled) {
    if (-not $t -or -not $t.hash) { continue }
    $hash = [string]$t.hash

    if ($oldState.ContainsKey($hash)) {
        $elapsed = $now - $oldState[$hash]

        if ($elapsed -ge $waitSeconds) {
            try {
                Invoke-RestMethod `
                    -Uri "$BaseUrl/api/v2/torrents/decreasePrio" `
                    -Method Post `
                    -Headers $headers `
                    -Body @{ hashes = $hash } `
                    -WebSession $session | Out-Null

                Write-Log "Moved down 1 spot (was #$($t.priority), stalled ${elapsed}s): $($t.name)"
                # Reset timer so it waits another WaitMinutes before moving down again
                $newState[$hash] = $now
            } catch {
                Write-Log "ERROR moving '$($t.name)': $_"
                $newState[$hash] = $oldState[$hash]
            }
        } else {
            # Still within grace period
            $newState[$hash] = $oldState[$hash]
        }
    } else {
        # First time seeing this torrent stalled
        $newState[$hash] = $now
    }
}

# 4. Save updated state (torrents no longer stalled are automatically pruned)
if ($newState.Count -eq 0) {
    "{}" | Set-Content -Path $StateFile -Encoding UTF8
} else {
    [PSCustomObject]$newState | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
}
