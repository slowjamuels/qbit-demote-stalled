# qbit-demote-stalled

PowerShell script for Windows that monitors qBittorrent downloads via the Web UI API and moves stalled torrents (`stalledDL`) **down 1 spot** in the queue after a configurable wait period so another queued torrent can be picked up.

## How it works

1. Queries qBittorrent's Web UI API (`/api/v2/torrents/info?filter=stalled_downloading`) for queued downloads (`priority > 0`) in the `stalledDL` state.
2. Tracks when each torrent was first observed stalled in `qbit-stalled-state.json`.
3. Once a torrent has remained stalled for at least `-WaitMinutes` (default: `5`), calls `/api/v2/torrents/decreasePrio` to move it down 1 spot, logs the action to `qbit-demote-stalled.log`, and resets its timer so it waits again before moving down another spot.
4. Automatically clears timers for torrents that resume downloading or finish.

## Prerequisites

In qBittorrent:
- **Tools → Options → BitTorrent:** Enable **Torrent Queueing**.
- **Tools → Options → Web UI:** Enable **Web User Interface**.
  - Recommended: Enable **Bypass authentication for clients on localhost** (or pass `-Username` and `-Password`).

## Usage

Run manually:

```powershell
powershell -ExecutionPolicy Bypass -File ".\qbit-demote-stalled.ps1" -BaseUrl "http://localhost:8090" -WaitMinutes 5
```

With credentials:

```powershell
powershell -ExecutionPolicy Bypass -File ".\qbit-demote-stalled.ps1" -BaseUrl "http://localhost:8090" -Username "admin" -Password "yourpassword" -WaitMinutes 5
```

### Schedule with Windows Task Scheduler (every 1 minute)

```powershell
$action = New-ScheduledTaskAction -Execute "powershell.exe" `
    -Argument '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Users\Joe\Scripts\qbit-demote-stalled\qbit-demote-stalled.ps1" -WaitMinutes 5'
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName "qBittorrent Demote Stalled" -Action $action -Trigger $trigger
```

## Parameters

| Parameter | Default | Description |
| --- | --- | --- |
| `-BaseUrl` | `http://localhost:8090` | qBittorrent Web UI base URL |
| `-Username` | `""` | Web UI username (leave empty if localhost auth bypass is enabled) |
| `-Password` | `""` | Web UI password |
| `-WaitMinutes` | `5` | Minutes a torrent must remain stalled before moving down 1 spot |
| `-StateFile` | `.\qbit-stalled-state.json` | Local JSON file tracking stalled timestamps |
| `-LogFile` | `.\qbit-demote-stalled.log` | Log file recording queue moves and errors |
