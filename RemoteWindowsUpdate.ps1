#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$ComputerListPath,
    [ValidateRange(1, 100)]
    [int]$MaximumTargets = 20,
    [string]$UpdateTaskName = 'WindowsUpdateInstall',
    [string]$UpdateLogPath = 'C:\ProgramData\WindowsUpdate\Update.log'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ManagedSessions = @()
$script:TargetList = @()
$script:ExitRequested = $false

if (-not [string]::IsNullOrWhiteSpace($env:WINDOWS_UPDATE_TASK_NAME)) {
    $UpdateTaskName = $env:WINDOWS_UPDATE_TASK_NAME.Trim()
}
if (-not [string]::IsNullOrWhiteSpace($env:WINDOWS_UPDATE_LOG_PATH)) {
    $UpdateLogPath = $env:WINDOWS_UPDATE_LOG_PATH.Trim()
}
$script:UpdateTaskName = $UpdateTaskName
$script:UpdateLogPath = $UpdateLogPath
$script:MaximumTargets = $MaximumTargets

if ($script:UpdateTaskName -notmatch '^[A-Za-z0-9_. -]{1,128}$') {
    throw 'UpdateTaskName must be a simple task name without path separators or wildcards.'
}
if ($script:UpdateLogPath -notmatch '^[A-Za-z]:\\(?:[A-Za-z0-9 _.-]+\\)*[A-Za-z0-9 _.-]+$') {
    throw 'UpdateLogPath must be an absolute Windows file path without wildcards.'
}

function Read-ComputerList {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        Add-Type -AssemblyName System.Windows.Forms
        $dialog = New-Object System.Windows.Forms.OpenFileDialog
        $dialog.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
        $dialog.Filter = 'CSV files (*.csv)|*.csv'
        $dialog.Title = 'Select a CSV with a ComputerName column'
        if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
            Write-Warning 'No CSV file was selected.'
            return @()
        }
        $Path = $dialog.FileName
    }

    $resolvedPath = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).Path
    $rows = @(Import-Csv -LiteralPath $resolvedPath -ErrorAction Stop)
    if ($rows.Count -eq 0) {
        throw 'The CSV has no endpoint rows.'
    }
    if (@($rows[0].PSObject.Properties.Name) -notcontains 'ComputerName') {
        throw 'The CSV must contain a ComputerName column.'
    }

    $validated = @()
    $fqdnPattern = '^(?=.{1,253}$)(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$'
    foreach ($row in $rows) {
        $name = ([string]$row.ComputerName).Trim()
        if ([string]::IsNullOrWhiteSpace($name)) {
            continue
        }
        if ($name -notmatch $fqdnPattern) {
            throw 'The CSV contains a value that is not a valid fully qualified host name.'
        }
        if ($validated -notcontains $name) {
            $validated += $name
        }
    }
    if ($validated.Count -eq 0) {
        throw 'The CSV contains no usable host names.'
    }
    if ($validated.Count -gt $script:MaximumTargets) {
        throw ("The target list contains {0} entries; the limit for this run is {1}." -f $validated.Count, $script:MaximumTargets)
    }
    return $validated
}

function Select-TargetList {
    try {
        $script:TargetList = @(Read-ComputerList -Path $ComputerListPath)
        if ($script:TargetList.Count -gt 0) {
            Write-Host ("Loaded {0} unique target(s):" -f $script:TargetList.Count) -ForegroundColor Green
            $script:TargetList | ForEach-Object { Write-Host ("  {0}" -f $_) }
        }
    }
    catch {
        $script:TargetList = @()
        Write-Warning $_.Exception.Message
    }
}

function Get-SelectedTargets {
    if ($script:TargetList.Count -eq 0) {
        Select-TargetList
    }
    return $script:TargetList
}

function Get-OpenManagedSessions {
    return @($script:ManagedSessions | Where-Object { $null -ne $_ -and $_.State -eq 'Opened' })
}

function Connect-ManagedSessions {
    $targets = @(Get-SelectedTargets)
    if ($targets.Count -eq 0) {
        Write-Warning 'Load a valid target list first.'
        return
    }
    $openSessions = @(Get-OpenManagedSessions)
    if ($openSessions.Count -gt 0) {
        Write-Warning "Disconnect this script's current sessions before loading a different target set."
        return
    }

    $credential = Get-Credential -Message 'Enter the account authorized for WinRM on the selected test hosts.'
    if ($null -eq $credential) {
        Write-Warning 'Connection cancelled.'
        return
    }

    foreach ($target in $targets) {
        try {
            $session = New-PSSession -ComputerName $target -Credential $credential -ErrorAction Stop
            $script:ManagedSessions += $session
            Write-Host ("Connected: {0}" -f $target) -ForegroundColor Green
        }
        catch {
            Write-Warning ("Connection failed for {0}: {1}" -f $target, $_.Exception.Message)
        }
    }
}

function Disconnect-ManagedSessions {
    foreach ($session in @($script:ManagedSessions)) {
        if ($null -ne $session) {
            try {
                Remove-PSSession -Session $session -ErrorAction Stop
            }
            catch {
                Write-Warning ("Could not close a session opened by this script: {0}" -f $_.Exception.Message)
            }
        }
    }
    $script:ManagedSessions = @()
}

function Show-ManagedSessions {
    $sessions = @(Get-OpenManagedSessions)
    if ($sessions.Count -eq 0) {
        Write-Warning 'This script has no open remoting sessions.'
        return
    }
    $sessions | Select-Object Id, State, ComputerName | Format-Table -AutoSize
}

function Select-ManagedSession {
    $sessions = @(Get-OpenManagedSessions)
    if ($sessions.Count -eq 0) {
        Write-Warning 'Connect to one or more hosts first.'
        return $null
    }

    for ($index = 0; $index -lt $sessions.Count; $index++) {
        Write-Host ("{0}. {1}" -f ($index + 1), $sessions[$index].ComputerName)
    }
    $selection = Read-Host 'Choose one host number'
    $number = 0
    if (-not [int]::TryParse($selection, [ref]$number) -or $number -lt 1 -or $number -gt $sessions.Count) {
        Write-Warning 'The selection is not valid.'
        return $null
    }
    return $sessions[$number - 1]
}

function Confirm-Action {
    param(
        [Parameter(Mandatory = $true)][string]$Action,
        [Parameter(Mandatory = $true)][string]$ExpectedText
    )
    Write-Warning $Action
    $answer = Read-Host ("Type {0} to continue" -f $ExpectedText)
    return ($answer -ceq $ExpectedText)
}

function Invoke-UpdateDetection {
    $sessions = @(Get-OpenManagedSessions)
    if ($sessions.Count -eq 0) {
        Write-Warning 'Connect to hosts first.'
        return
    }
    foreach ($session in $sessions) {
        try {
            Invoke-Command -Session $session -ScriptBlock {
                $usoClient = Join-Path $env:SystemRoot 'System32\UsoClient.exe'
                $legacyClient = Join-Path $env:SystemRoot 'System32\wuauclt.exe'
                if (Test-Path -LiteralPath $usoClient -PathType Leaf) {
                    & $usoClient StartScan
                    return
                }
                if (Test-Path -LiteralPath $legacyClient -PathType Leaf) {
                    & $legacyClient /detectnow
                    return
                }
                throw 'No supported Windows Update scan utility was found.'
            } -ErrorAction Stop | Out-Null
            Write-Host ("Detection requested: {0}" -f $session.ComputerName) -ForegroundColor Green
        }
        catch {
            Write-Warning ("Detection failed for {0}: {1}" -f $session.ComputerName, $_.Exception.Message)
        }
    }
}

function Show-LatestUpdateEvent {
    $session = Select-ManagedSession
    if ($null -eq $session) {
        return
    }
    try {
        Invoke-Command -Session $session -ScriptBlock {
            Get-WinEvent -FilterHashtable @{
                LogName = 'System'
                ProviderName = 'Microsoft-Windows-WindowsUpdateClient'
            } -MaxEvents 1 -ErrorAction Stop |
                Select-Object TimeCreated, Id, LevelDisplayName, Message
        } -ErrorAction Stop | Format-List
    }
    catch {
        Write-Warning ("Could not read the latest update event: {0}" -f $_.Exception.Message)
    }
}

function Start-UpdateTaskOnOneHost {
    $session = Select-ManagedSession
    if ($null -eq $session) {
        return
    }
    if (-not (Confirm-Action -Action ("Start the configured update task on {0}?" -f $session.ComputerName) -ExpectedText 'START')) {
        Write-Host 'No change made.'
        return
    }

    try {
        Invoke-Command -Session $session -ScriptBlock {
            param($TaskName)
            $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction Stop
            if ($task.State -eq 'Running') {
                throw 'The configured update task is already running.'
            }
            Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
            [pscustomobject]@{
                ComputerName = $env:COMPUTERNAME
                TaskName = $TaskName
                Result = 'Started'
            }
        } -ArgumentList $script:UpdateTaskName -ErrorAction Stop | Format-Table -AutoSize
    }
    catch {
        Write-Warning ("The update task was not started: {0}" -f $_.Exception.Message)
    }
}

function Show-UpdateLogSummary {
    $sessions = @(Get-OpenManagedSessions)
    if ($sessions.Count -eq 0) {
        Write-Warning 'Connect to hosts first.'
        return
    }
    $results = @()
    foreach ($session in $sessions) {
        try {
            $results += Invoke-Command -Session $session -ScriptBlock {
                param($Path)
                if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
                    return [pscustomobject]@{
                        ComputerName = $env:COMPUTERNAME
                        LogFound = $false
                        AcceptedLines = 0
                        DownloadedLines = 0
                        InstalledLines = 0
                        FailedLines = 0
                    }
                }
                $lines = @(Get-Content -LiteralPath $Path -ErrorAction Stop)
                [pscustomobject]@{
                    ComputerName = $env:COMPUTERNAME
                    LogFound = $true
                    AcceptedLines = @($lines | Select-String -SimpleMatch 'Accepted').Count
                    DownloadedLines = @($lines | Select-String -SimpleMatch 'Downloaded').Count
                    InstalledLines = @($lines | Select-String -SimpleMatch 'Installed').Count
                    FailedLines = @($lines | Select-String -SimpleMatch 'Failed').Count
                }
            } -ArgumentList $script:UpdateLogPath -ErrorAction Stop
        }
        catch {
            Write-Warning ("Could not read the update log on {0}: {1}" -f $session.ComputerName, $_.Exception.Message)
        }
    }
    $results | Format-Table -AutoSize
}

function Show-FreeSpace {
    $sessions = @(Get-OpenManagedSessions)
    if ($sessions.Count -eq 0) {
        Write-Warning 'Connect to hosts first.'
        return
    }
    $results = @()
    foreach ($session in $sessions) {
        try {
            $results += Invoke-Command -Session $session -ScriptBlock {
                $volume = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction Stop
                if ($null -eq $volume) {
                    throw 'The C: volume was not found.'
                }
                [pscustomobject]@{
                    ComputerName = $env:COMPUTERNAME
                    FreeSpaceGB = [math]::Round($volume.FreeSpace / 1GB, 2)
                    LowSpaceWarning = ($volume.FreeSpace -lt 10GB)
                }
            } -ErrorAction Stop
        }
        catch {
            Write-Warning ("Could not check free space on {0}: {1}" -f $session.ComputerName, $_.Exception.Message)
        }
    }
    $results | Format-Table -AutoSize
}

function Test-RdpPort {
    $targets = @(Get-SelectedTargets)
    if ($targets.Count -eq 0) {
        Write-Warning 'Load a valid target list first.'
        return
    }
    $results = @()
    foreach ($target in $targets) {
        $client = New-Object System.Net.Sockets.TcpClient
        $async = $null
        try {
            $async = $client.BeginConnect($target, 3389, $null, $null)
            if (-not $async.AsyncWaitHandle.WaitOne(3000, $false)) {
                throw 'Connection timed out.'
            }
            $client.EndConnect($async)
            $results += [pscustomobject]@{ ComputerName = $target; Port = 3389; Reachable = $true }
        }
        catch {
            $results += [pscustomobject]@{ ComputerName = $target; Port = 3389; Reachable = $false }
        }
        finally {
            if ($null -ne $async) {
                $async.AsyncWaitHandle.Close()
            }
            $client.Close()
        }
    }
    $results | Format-Table -AutoSize
}

function Export-UpdateHistory {
    $sessions = @(Get-OpenManagedSessions)
    if ($sessions.Count -eq 0) {
        Write-Warning 'Connect to hosts first.'
        return
    }

    $dateText = Read-Host 'Enter the first date to include (yyyy-MM-dd)'
    $since = [datetime]::MinValue
    $parsed = [datetime]::TryParseExact(
        $dateText,
        'yyyy-MM-dd',
        [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::AssumeLocal,
        [ref]$since
    )
    if (-not $parsed) {
        Write-Warning 'Enter a valid date in yyyy-MM-dd format.'
        return
    }

    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.SaveFileDialog
    $dialog.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
    $dialog.Filter = 'CSV files (*.csv)|*.csv'
    $dialog.DefaultExt = 'csv'
    $dialog.FileName = 'windows-update-history.csv'
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
        Write-Warning 'Export cancelled.'
        return
    }

    $results = @()
    foreach ($session in $sessions) {
        try {
            $sessionResults = @(Invoke-Command -Session $session -ScriptBlock {
                param($StartDate)
                Import-Module PSWindowsUpdate -ErrorAction Stop
                Get-WUHistory -ErrorAction Stop |
                    Where-Object { $_.Date -ge $StartDate } |
                    ForEach-Object {
                        [pscustomobject]@{
                            ComputerName = $env:COMPUTERNAME
                            Date = $_.Date
                            Result = $_.Result
                            Title = $_.Title
                            KB = $_.KB
                        }
                    }
            } -ArgumentList $since -ErrorAction Stop)
            if ($sessionResults.Count -gt 0) {
                $results += $sessionResults
            }
        }
        catch {
            Write-Warning ("Could not retrieve update history from {0}: {1}" -f $session.ComputerName, $_.Exception.Message)
        }
    }

    if ($results.Count -eq 0) {
        Write-Warning 'No update history rows were returned; no report was written.'
        return
    }
    $results | Export-Csv -LiteralPath $dialog.FileName -NoTypeInformation -Encoding UTF8
    Write-Host ("CSV report saved to {0}" -f $dialog.FileName) -ForegroundColor Green
}

function Set-MonitoringMaintenance {
    param([ValidateSet('Enable', 'Disable')][string]$Mode)

    $targets = @(Get-SelectedTargets)
    if ($targets.Count -eq 0) {
        Write-Warning 'Load a valid target list first.'
        return
    }

    $apiUrl = $env:ZABBIX_API_URL
    $groupName = $env:ZABBIX_MAINTENANCE_GROUP
    if ([string]::IsNullOrWhiteSpace($apiUrl) -or [string]::IsNullOrWhiteSpace($groupName)) {
        Write-Warning 'Set ZABBIX_API_URL and ZABBIX_MAINTENANCE_GROUP in the local environment first.'
        return
    }
    try {
        $uri = [uri]$apiUrl
        if (-not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or
            -not [string]::IsNullOrWhiteSpace($uri.UserInfo) -or
            -not [string]::IsNullOrWhiteSpace($uri.Query) -or
            -not [string]::IsNullOrWhiteSpace($uri.Fragment)) {
            throw 'The monitoring API URL must be an absolute HTTPS URL without embedded credentials or query data.'
        }
    }
    catch {
        Write-Warning $_.Exception.Message
        return
    }

    $expectedText = 'MAINTENANCE'
    Write-Host 'Target hosts:'
    $targets | ForEach-Object { Write-Host ("  {0}" -f $_) }
    if (-not (Confirm-Action -Action ("{0} maintenance for {1} host(s) in the configured monitoring group?" -f $Mode, $targets.Count) -ExpectedText $expectedText)) {
        Write-Host 'No change made.'
        return
    }

    try {
        Import-Module PSZabbix -ErrorAction Stop
        $credential = Get-Credential -Message 'Enter the monitoring API account credential.'
        if ($null -eq $credential) {
            Write-Warning 'Monitoring change cancelled.'
            return
        }
        New-ZbxApiSession $uri.AbsoluteUri $credential | Out-Null
        $group = Get-ZbxHostGroup $groupName -ErrorAction Stop
        if ($null -eq $group) {
            throw 'The configured monitoring group was not found.'
        }

        foreach ($target in $targets) {
            try {
                $hostObject = Get-ZbxHost $target -ErrorAction Stop
                if ($null -eq $hostObject) {
                    Write-Warning ("Monitoring host was not found: {0}" -f $target)
                    continue
                }
                if ($Mode -eq 'Enable') {
                    $hostObject | Add-ZbxHostGroupMembership $group -ErrorAction Stop | Out-Null
                }
                else {
                    $hostObject | Remove-ZbxHostGroupMembership $group -ErrorAction Stop | Out-Null
                }
                Write-Host ("{0} maintenance membership: {1}" -f $Mode, $target) -ForegroundColor Green
            }
            catch {
                Write-Warning ("Monitoring change failed for {0}: {1}" -f $target, $_.Exception.Message)
            }
        }
    }
    catch {
        Write-Warning ("Monitoring integration failed: {0}" -f $_.Exception.Message)
    }
}

function Show-Menu {
    while (-not $script:ExitRequested) {
        Write-Host ''
        Write-Host 'Remote Windows Update - controlled portfolio edition' -ForegroundColor Cyan
        Write-Host ' 1  Load or reload target CSV'
        Write-Host ' 2  Connect to loaded targets'
        Write-Host " 3  Show this script's open sessions"
        Write-Host ' 4  Request update detection on connected hosts'
        Write-Host ' 5  Show latest Windows Update event for one host'
        Write-Host ' 6  Start the configured update task on one host'
        Write-Host ' 7  Read update-log line counts on connected hosts'
        Write-Host ' 8  Check C: free space on connected hosts'
        Write-Host ' 9  Test TCP 3389 for loaded targets'
        Write-Host '10  Export update history to CSV'
        Write-Host '11  Enable monitoring maintenance'
        Write-Host '12  Disable monitoring maintenance'
        Write-Host '13  Disconnect sessions opened by this script'
        Write-Host ' 0  Exit'
        $choice = Read-Host 'Choose an action'

        Clear-Host

        try {
            switch ($choice) {
                '1' { Select-TargetList }
                '2' { Connect-ManagedSessions }
                '3' { Show-ManagedSessions }
                '4' { Invoke-UpdateDetection }
                '5' { Show-LatestUpdateEvent }
                '6' { Start-UpdateTaskOnOneHost }
                '7' { Show-UpdateLogSummary }
                '8' { Show-FreeSpace }
                '9' { Test-RdpPort }
                '10' { Export-UpdateHistory }
                '11' { Set-MonitoringMaintenance -Mode Enable }
                '12' { Set-MonitoringMaintenance -Mode Disable }
                '13' { Disconnect-ManagedSessions }
                '0' { $script:ExitRequested = $true }
                default { Write-Warning 'Choose one of the listed menu numbers.' }
            }
        }
        catch {
            Write-Warning ('Action failed: {0}' -f $_.Exception.Message)
        }
    }
}

try {
    if (-not [string]::IsNullOrWhiteSpace($ComputerListPath)) {
        Select-TargetList
    }
    Show-Menu
}
finally {
    Disconnect-ManagedSessions
}
