# Remote Windows Update Toolkit

This is a sanitized portfolio rework of an interactive PowerShell tool for coordinating Windows Update work across a small, CSV-selected group of Windows Server hosts. It uses WinRM for endpoint operations and can optionally update host membership in a monitoring maintenance group.

The update installation is delegated to a scheduled task that must already exist on each target. This script does not install updates by running arbitrary commands.

## Safety scope

This edition narrows several high-impact behaviors:

- It does not change PowerShell's execution policy.
- It prompts for WinRM and monitoring credentials instead of embedding account credentials.
- It keeps only the PowerShell sessions it creates and disconnects only those sessions.
- It starts the update task on one selected host per confirmation.
- It does not restart servers or delete update logs/cache files.
- It validates the CSV, requires fully qualified host names, removes duplicate entries, and limits each run to 20 targets by default.
- It requires an HTTPS monitoring API URL and rejects URLs containing embedded credentials, query data, or fragments.

This remains an administrative prototype. Use a disposable lab first and review every target and scheduled task before running it.

## Requirements

- Windows PowerShell 5.1 in an interactive Windows session; the CSV and report dialogs use Windows Forms.
- WinRM enabled and reachable on each target.
- An account authorized for the exact remoting operations being used.
- The Windows Update utilities and configured scheduled task available on each target.
- The PSWindowsUpdate module on targets when exporting update history.
- The PSZabbix module and an HTTPS monitoring API endpoint only when using menu choices 11 or 12.

The prototype was designed around Windows Server 2012, 2016, and 2019 era update tooling. Validate support and command behavior in the environment where you intend to use it.

## Target CSV

The script expects a ComputerName column containing fully qualified host names. The file servers.example.csv contains reserved example names only.

~~~csv
ComputerName
server01.example.invalid
server02.example.invalid
~~~

Keep any real inventory in a local servers.csv file. That filename is excluded by .gitignore; do not commit live endpoint lists. The default report filename is excluded too.

The default limit is 20 targets. Set a lower limit when you only need a small test group. The script refuses a list that exceeds the configured limit.

## Configuration

The task name and log path can be supplied as parameters or overridden through environment variables:

~~~powershell
$env:WINDOWS_UPDATE_TASK_NAME = 'WindowsUpdateInstall'
$env:WINDOWS_UPDATE_LOG_PATH = 'C:\ProgramData\WindowsUpdate\Update.log'
.\RemoteWindowsUpdate.ps1 -ComputerListPath .\servers.example.csv
~~~

For monitoring maintenance, set the API URL and group name locally. The script prompts for the monitoring credential when that feature is selected:

~~~powershell
$env:ZABBIX_API_URL = 'https://monitoring.example.invalid/api_jsonrpc.php'
$env:ZABBIX_MAINTENANCE_GROUP = 'Maintenance'
~~~

Replace example values with your lab configuration. Do not store passwords, tokens, or real endpoint names in this repository.

## Menu

| Choice | Operation | Scope |
|---|---|---|
| 1 | Load or reload target CSV | Validates and displays the selected host list. |
| 2 | Connect | Creates WinRM sessions for the loaded targets using an interactive credential prompt. |
| 3 | Show sessions | Lists only sessions created by this script. |
| 4 | Request update detection | Runs the supported Windows Update scan utility on connected hosts. |
| 5 | Show latest update event | Reads the latest Windows Update client event from one selected host. |
| 6 | Start update task | Starts the configured scheduled task on one selected host after the operator types START. |
| 7 | Read update log | Counts matching status lines on connected hosts; this is a rough progress indicator. |
| 8 | Check C: free space | Reports free space and flags less than 10 GB. |
| 9 | Test RDP port | Checks TCP port 3389 from the computer running this script to each loaded host. |
| 10 | Export update history | Collects history since a date and writes a structured CSV selected by the operator. |
| 11–12 | Monitoring maintenance | Adds/removes loaded hosts from the configured group after the operator types MAINTENANCE. |
| 13 | Disconnect | Closes only sessions created by this script. |
| 0 | Exit | Disconnects this script's sessions and exits. |

## Suggested lab workflow

1. Make a local copy of servers.example.csv named servers.csv and replace the example names with lab hosts.
2. Connect with choice 2, then inspect the list with 3.
3. Use 4, 5, 7, and 8 to inspect update state before making a change.
4. Confirm the scheduled task and maintenance window on one test host.
5. Use 6 only for that selected host, then verify progress with 7.
6. Export a report with 10 if needed, and disconnect with 13.

## Limitations

- The scheduled task, its permissions, and its update policy are outside this script's control.
- Update-log counts are based on matching text, not a verified task result.
- Update detection requests a scan; it does not wait for scan completion.
- The RDP check tests connectivity from the operator's computer, not from another server.
- Monitoring commands depend on the installed PSZabbix module and should be validated against its version.
- The script does not discover cluster membership and deliberately contains no restart or cache-deletion operation.
- Remote command errors are reported per host, but an interrupted run may still leave a partial result.

## Portfolio note

This folder contains a new, sanitized implementation and a synthetic CSV. Do not add the original environment-specific script or its live inventory. Review the full Git history and all files before making a repository public.
