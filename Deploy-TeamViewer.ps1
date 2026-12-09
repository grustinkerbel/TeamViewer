<#
  Deploy-TeamViewer.ps1 - OCS Inventory package script for TeamViewer Host
  Exit codes (for OCS): 0 = success or nothing to do, 1 = failure. Details are in the log.
#>
[CmdletBinding()]
param(
    [switch]$ForceReinstall,   # reinstall even if the same or a newer version is present
    [switch]$DetectOnly        # report only, change nothing
)

$ErrorActionPreference = 'Stop'

$MsiPath        = Join-Path $PSScriptRoot 'TeamViewer_Host.msi'
$CustomConfigId = '65ywppg'
$AssignmentId   = '0001CoABChCcSksA9oIR7qWT5KUqIXfAEigIACAAAgAJAItJg9-vDHHH2D_UOAujkBZ-4AqGJh6C4x5AL1FHFV2mGkAmXd6g2xOn8zQVPqV0Ybc42Xmq74RdEERzpTOUdqMtL_wX5AjZfDCbjmVc9lEu3Io9_KK_TvTCpMhQHBqZxueqIAEQ-4SFhAY='
$LogFile        = Join-Path $env:SystemRoot 'Temp\TeamViewer_Deploy.log'
$MsiLog         = Join-Path $env:SystemRoot 'Temp\TeamViewer_MSI.log'

function Write-Log([string]$Message) {
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message
    Add-Content -Path $LogFile -Value $line
    Write-Host $line   # Write-Host so log lines never mix into function return values
}

# Check both Program Files folders, even if OCS launches 32-bit PowerShell
function Get-TeamViewerInstall {
    $roots = @($env:ProgramW6432, ${env:ProgramFiles(x86)}, $env:ProgramFiles) |
        Where-Object { $_ } | Select-Object -Unique
    foreach ($root in $roots) {
        $dir = Join-Path $root 'TeamViewer'
        $exe = Join-Path $dir 'TeamViewer.exe'
        if (Test-Path $exe) {
            $info = (Get-Item $exe).VersionInfo
            [pscustomobject]@{
                Directory   = $dir
                Exe         = $exe
                Version     = [version]('{0}.{1}.{2}' -f $info.FileMajorPart, $info.FileMinorPart, $info.FileBuildPart)
                Uninstaller = Join-Path $dir 'uninstall.exe'
            }
        }
    }
}

function Get-MsiVersion([string]$Path) {
    $installer = New-Object -ComObject WindowsInstaller.Installer
    $db   = $installer.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $installer, @($Path, 0))
    $view = $db.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $db,
              @("SELECT Value FROM Property WHERE Property='ProductVersion'"))
    $view.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $view, $null) | Out-Null
    $record = $view.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $view, $null)
    $value  = $record.GetType().InvokeMember('StringData', 'GetProperty', $null, $record, @(1))
    $view.GetType().InvokeMember('Close', 'InvokeMethod', $null, $view, $null) | Out-Null
    $v = [version]$value
    [version]('{0}.{1}.{2}' -f $v.Major, $v.Minor, $v.Build)
}

# Run a process with a timeout so a hung installer cannot stall the OCS agent
function Invoke-Process([string]$File, [string]$Arguments, [int]$TimeoutSec = 600) {
    $p = Start-Process -FilePath $File -ArgumentList $Arguments -PassThru -WindowStyle Hidden
    $null = $p.Handle   # required for ExitCode to be populated
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        $p.Kill()
        throw "Timed out after $TimeoutSec seconds: $File"
    }
    $p.ExitCode
}

# Windows Installer exit codes, used to make the log readable
$MsiMessages = @{
    0    = 'Success'
    1602 = 'User cancelled'
    1603 = 'Fatal error during installation (see the MSI log, a few lines above "Return value 3")'
    1605 = 'Product is not installed'
    1618 = 'Another installation is already in progress'
    1619 = 'Package could not be opened'
    1620 = 'Package is invalid'
    1625 = 'Blocked by system policy'
    1638 = 'Another version of this product is already installed'
    1641 = 'Success, restart initiated'
    3010 = 'Success, restart required'
}
function Get-MsiMessage([int]$Code) {
    if ($MsiMessages.ContainsKey($Code)) { $MsiMessages[$Code] } else { 'Unknown Windows Installer code' }
}

# msiexec wrapper: retries when another install is running (1618), for example a Windows Update
function Invoke-Msiexec([string]$Arguments, [int]$TimeoutSec = 600) {
    $maxAttempts = 5
    $code = 0
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        $code = Invoke-Process 'msiexec.exe' $Arguments $TimeoutSec
        if ($code -ne 1618) { return $code }
        Write-Log "msiexec returned 1618 (another installation in progress), attempt $attempt of $maxAttempts"
        if ($attempt -lt $maxAttempts) { Start-Sleep -Seconds 60 }
    }
    return $code
}

function Uninstall-TeamViewer($Install) {
    Get-Service -Name 'TeamViewer' -ErrorAction SilentlyContinue | Stop-Service -Force -ErrorAction SilentlyContinue
    Get-Process -Name 'TeamViewer*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

    if (Test-Path $Install.Uninstaller) {
        Write-Log "Uninstalling with $($Install.Uninstaller)"
        $code = Invoke-Process $Install.Uninstaller '/S'
        Write-Log "uninstall.exe exit code: $code"
        # uninstall.exe can return before it has finished
        $deadline = (Get-Date).AddMinutes(3)
        while ((Test-Path $Install.Exe) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 5 }
    }
    else {
        # MSI installs may have no uninstall.exe, so fall back to msiexec
        $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $products = Get-ItemProperty $keys -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -match '^TeamViewer( Host)?$' -and $_.WindowsInstaller -eq 1 } |
            Sort-Object PSChildName -Unique
        foreach ($product in $products) {
            Write-Log "Uninstalling MSI product $($product.PSChildName)"
            $code = Invoke-Msiexec "/x $($product.PSChildName) /qn /norestart"
            Write-Log "msiexec uninstall exit code: $code ($(Get-MsiMessage $code))"
            # 0, 3010, 1641 = removed. 1605 = already gone. Anything else is caught by the check below.
        }
    }

    if (Test-Path $Install.Exe) { throw "Uninstall failed, $($Install.Exe) is still present" }
}

try {
    Write-Log "----- Start on $env:COMPUTERNAME -----"

    # 1-3: detect, report version, check service
    $installs = @(Get-TeamViewerInstall)
    if ($installs.Count -eq 0) { Write-Log 'No existing installation found' }
    foreach ($i in $installs) { Write-Log "Found version $($i.Version) in $($i.Directory)" }

    $service = Get-Service -Name 'TeamViewer' -ErrorAction SilentlyContinue
    if ($service) { Write-Log "Service status: $($service.Status)" }
    else          { Write-Log 'Service not installed' }

    if ($DetectOnly) { exit 0 }

    if (-not (Test-Path $MsiPath)) { throw "MSI not found: $MsiPath" }
    $newVersion = Get-MsiVersion $MsiPath
    Write-Log "Packaged MSI version: $newVersion"

    $current = @($installs | Where-Object { $_.Version -ge $newVersion })
    if ($current.Count -gt 0 -and -not $ForceReinstall) {
        Write-Log 'Same or newer version already installed, nothing to do'
        exit 0
    }

    # 4: uninstall older (or all, with -ForceReinstall)
    foreach ($i in $installs) { Uninstall-TeamViewer $i }

    # Install
    Write-Log 'Installing TeamViewer Host'
    $msiArgs = "/i `"$MsiPath`" /qn /norestart ADDLOCAL=ALL REMOVE=f.DesktopShortcut CUSTOMCONFIGID=$CustomConfigId /l*v `"$MsiLog`""
    $msiCode = Invoke-Msiexec $msiArgs
    Write-Log "msiexec exit code: $msiCode ($(Get-MsiMessage $msiCode))"
    # 3010 and 1641 mean success with a reboot pending
    if ($msiCode -notin 0, 3010, 1641) { throw "MSI install failed with exit code $msiCode ($(Get-MsiMessage $msiCode))" }
    if ($msiCode -ne 0) { Write-Log 'Install succeeded, reboot pending' }

    # Wait for the service, then give it time to register
    $deadline = (Get-Date).AddMinutes(2)
    do {
        Start-Sleep -Seconds 5
        $service = Get-Service -Name 'TeamViewer' -ErrorAction SilentlyContinue
    } until (($service -and $service.Status -eq 'Running') -or (Get-Date) -gt $deadline)
    if (-not $service -or $service.Status -ne 'Running') { throw 'TeamViewer service did not start' }
    Start-Sleep -Seconds 30

    # Assign
    $installed = @(Get-TeamViewerInstall) | Select-Object -First 1
    if (-not $installed) { throw 'TeamViewer.exe not found after install' }
    Write-Log "Installed version $($installed.Version), assigning device"
    $assignCode = Invoke-Process $installed.Exe "assignment --id $AssignmentId --device-alias=$env:COMPUTERNAME" 180
    Write-Log "Assignment exit code: $assignCode"
    if ($assignCode -ne 0) { throw "Assignment failed with exit code $assignCode" }

    Write-Log 'Deployment complete'
    exit 0
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    exit 1
}
