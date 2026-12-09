# Remote Windows Update Toolkit

This is a sanitized portfolio rework of an interactive PowerShell tool for coordinating Windows Update work across a small, CSV-selected group of Windows Server hosts. It uses WinRM for endpoint operations and can optionally update host membership in a monitoring maintenance group.

The update installation is delegated to a scheduled task on each target. The included `PSWindowsUpdate.xml` is a required part of this toolkit and defines the task that menu choice 6 starts. The task must be imported locally on every target before using that menu choice.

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
- The included scheduled task imported on every target; see [Required scheduled task](#required-scheduled-task).
- The PSWindowsUpdate module installed on each target and available to Local System for the scheduled task and update-history export.
- The PSZabbix module and an HTTPS monitoring API endpoint only when using menu choices 11 or 12.

The prototype was designed around Windows Server 2012, 2016, and 2019 era update tooling. Validate support and command behavior in the environment where you intend to use it.

## Required scheduled task

`PSWindowsUpdate.xml` is a sanitized Task Scheduler definition and a required runtime component. Import it on every target machine using Task Scheduler's **Import Task…** action. It registers the task as `WindowsUpdateInstall` in the root of Task Scheduler Library, which matches the toolkit's default task name. The XML file in the repository does not install the task by itself.

The included task is on-demand only and has no calendar trigger. The toolkit starts it on one selected host after the operator types `START`. It runs as Local System with the highest run level, accepts all updates found by `Install-WindowsUpdate`, suppresses automatic reboot, and writes its output to `C:\ProgramData\WindowsUpdate\Update.log`.

Before importing or running it:

1. Install the `PSWindowsUpdate` module for all users, or otherwise ensure Local System can import it.
2. Import `PSWindowsUpdate.xml` on each target and confirm the task is named `WindowsUpdateInstall` in the root task library.
3. Review its Local System principal, highest run level, on-demand setting, update behavior, and log folder permissions.
4. Confirm the task works on one disposable lab host before using it on other machines.

`AcceptAll` installs all updates offered by the module without asking about each update. `IgnoreReboot` prevents the task from restarting the machine automatically; an update may still require a separately planned restart. If you change the task's log path, set `WINDOWS_UPDATE_LOG_PATH` to the same path for menu choice 7.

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

Before each selected option runs, the console is cleared. The option's output is then shown, followed by the menu again.

## Suggested lab workflow

1. Import `PSWindowsUpdate.xml` on each disposable lab target and validate the task's principal and behavior.
2. Make a local copy of `servers.example.csv` named `servers.csv` and replace the example names with lab hosts.
3. Connect with choice 2, then inspect the list with 3.
4. Use 4, 5, 7, and 8 to inspect update state before making a change.
5. Confirm the task and maintenance window on one test host.
6. Use 6 only for that selected host, then verify progress with 7.
7. Export a report with 10 if needed, and disconnect with 13.

## Limitations

- The toolkit starts the configured task but does not validate its imported command, permissions, module availability, or update policy.
- Update-log counts are based on matching text, not a verified task result.
- Update detection requests a scan; it does not wait for scan completion.
- The RDP check tests connectivity from the operator's computer, not from another server.
- Monitoring commands depend on the installed PSZabbix module and should be validated against its version.
- The script does not discover cluster membership and deliberately contains no restart or cache-deletion operation.
- Remote command errors are reported per host, but an interrupted run may still leave a partial result.

## Portfolio note

This folder contains a new, sanitized implementation, a synthetic CSV, and a sanitized on-demand task definition. Do not add the original environment-specific script, its live inventory, or the original task XML. Review the full Git history and all files before making a repository public.
