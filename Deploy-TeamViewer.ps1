<#
  Deploy-TeamViewer.ps1 - OCS Inventory package script for TeamViewer Host
  Exit codes (for OCS): 0 = success or nothing to do, 1 = failure. Details are in the log.
#>
[CmdletBinding()]
param(
    [switch]$ForceReinstall,   # uninstall and reinstall even if the same or a newer version is present
    [switch]$DetectOnly        # report only, change nothing
)

$ErrorActionPreference = 'Stop'

$MsiPath        = Join-Path $PSScriptRoot 'TeamViewer_Host.msi'
$CustomConfigId = '65ywppg'
$AssignmentId   = '0001CoABChCcSksA9oIR7qWT5KUqIXfAEigIACAAAgAJAItJg9-vDHHH2D_UOAujkBZ-4AqGJh6C4x5AL1FHFV2mGkAmXd6g2xOn8zQVPqV0Ybc42Xmq74RdEERzpTOUdqMtL_wX5AjZfDCbjmVc9lEu3Io9_KK_TvTCpMhQHBqZxueqIAEQ-4SFhAY='
$LogFile        = Join-Path $env:SystemRoot 'Temp\TeamViewer_Deploy.log'
$MsiLog         = Join-Path $env:SystemRoot 'Temp\TeamViewer_MSI.log'

function Write-Log([string]$Message) {
    # Rotate log if it exceeds 1 MB
    if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 1MB) {
        Move-Item -Path $LogFile -Destination "$LogFile.old" -Force
    }
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message
    Add-Content -Path $LogFile -Value $line
    Write-Output $line
}

# Check both Program Files folders, even if OCS launches 32-bit PowerShell
function Get-TeamViewerInstall {
    $roots = @($env:ProgramW6432, ${env:ProgramFiles(x86)}, $env:ProgramFiles) |
        Where-Object { $_ } | Select-Object -Unique

    # Query registry once to identify Full Client vs. Host and MSI vs. EXE installs
    $regKeys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
               'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $regEntries = @(Get-ItemProperty $regKeys -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match '^TeamViewer( Host)?$' })
    $msiHostRegistered = [bool]($regEntries | Where-Object {
        $_.DisplayName -eq 'TeamViewer Host' -and $_.WindowsInstaller -eq 1
    })
    $msiFullClientRegistered = [bool]($regEntries | Where-Object {
        $_.DisplayName -eq 'TeamViewer' -and $_.WindowsInstaller -eq 1
    })
    $exeFullClientRegistered = [bool]($regEntries | Where-Object {
        $_.DisplayName -eq 'TeamViewer' -and $_.WindowsInstaller -ne 1
    })

    foreach ($root in $roots) {
        $dir = Join-Path $root 'TeamViewer'
        $exe = Join-Path $dir 'TeamViewer.exe'
        if (Test-Path $exe) {
            $info        = (Get-Item $exe).VersionInfo
            $uninstaller = Join-Path $dir 'uninstall.exe'
            # A registered MSI Host takes precedence. uninstall.exe is only a
            # legacy EXE fallback when no MSI Host registration exists.
            $isMsiInstall = $msiHostRegistered
            $isExeInstall = -not $isMsiInstall -and (Test-Path $uninstaller)
            $isFullClient = $msiFullClientRegistered -or $exeFullClientRegistered

            [pscustomobject]@{
                Directory    = $dir
                Exe          = $exe
                Version      = [version]('{0}.{1}.{2}' -f $info.FileMajorPart, $info.FileMinorPart, $info.FileBuildPart)
                Uninstaller  = $uninstaller
                IsExeInstall = $isExeInstall
                IsMsiInstall = $isMsiInstall
                IsFullClient = $isFullClient
            }
        }
    }
}

function Get-MsiVersion([string]$Path) {
    $installer = New-Object -ComObject WindowsInstaller.Installer
    $db        = $installer.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $installer, @($Path, 0))
    $view      = $db.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $db,
                   @("SELECT Value FROM Property WHERE Property='ProductVersion'"))
    $view.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $view, $null) | Out-Null
    $record    = $view.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $view, $null)
    $value     = $record.GetType().InvokeMember('StringData', 'GetProperty', $null, $record, @(1))
    $view.GetType().InvokeMember('Close', 'InvokeMethod', $null, $view, $null) | Out-Null

    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($record)
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($view)
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($db)
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($installer)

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

function Uninstall-TeamViewer($Install) {
    Get-Service -Name 'TeamViewer' -ErrorAction SilentlyContinue | Stop-Service -Force -ErrorAction SilentlyContinue
    Get-Process -Name 'TeamViewer*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

    if ($Install.IsExeInstall) {
        Write-Log "Uninstalling EXE install with $($Install.Uninstaller)"
        $code = Invoke-Process $Install.Uninstaller '/S'
        Write-Log "uninstall.exe exit code: $code"
        # uninstall.exe can return before it has finished
        $deadline = (Get-Date).AddMinutes(3)
        while ((Test-Path $Install.Exe) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 5 }
    }
    else {
        $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $products = Get-ItemProperty $keys -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -match '^TeamViewer( Host)?$' -and $_.WindowsInstaller -eq 1 } |
            Sort-Object PSChildName -Unique
        foreach ($product in $products) {
            Write-Log "Uninstalling MSI product $($product.PSChildName)"
            $code = Invoke-Process 'msiexec.exe' "/x $($product.PSChildName) /qn /norestart"
            Write-Log "msiexec uninstall exit code: $code"
        }
    }

    if (Test-Path $Install.Exe) { throw "Uninstall failed, $($Install.Exe) is still present" }
}

try {
    Write-Log "----- Start on $env:COMPUTERNAME -----"

    # 1. Detect existing installations and service state
    $installs = @(Get-TeamViewerInstall)
    if ($installs.Count -eq 0) { Write-Log 'No existing installation found' }
    foreach ($i in $installs) {
        $type = if ($i.IsFullClient) { 'Full Client' } else { 'Host' }
        $pkg  = if ($i.IsExeInstall) { 'EXE' } else { 'MSI' }
        Write-Log "Found $type ($pkg) version $($i.Version) in $($i.Directory)"
    }

    $service = Get-Service -Name 'TeamViewer' -ErrorAction SilentlyContinue
    if ($service) { Write-Log "Service status: $($service.Status)" }
    else          { Write-Log 'Service not installed' }

    if ($DetectOnly) { exit 0 }

    if (-not (Test-Path $MsiPath)) { throw "MSI not found: $MsiPath" }
    $newVersion = Get-MsiVersion $MsiPath
    Write-Log "Packaged MSI version: $newVersion"

    # 2. Check if an up-to-date MSI Host is already installed
    $validCurrent = @($installs | Where-Object {
        $_.Version -ge $newVersion -and $_.IsMsiInstall -and -not $_.IsFullClient
    })
    if ($validCurrent.Count -gt 0 -and -not $ForceReinstall) {
        Write-Log 'Same or newer MSI Host version already installed, nothing to do'
        exit 0
    }

    # 3. Uninstall ONLY if forced, an EXE install is present, or Full Client is installed
    #    Existing MSI Host installs will be upgraded in-place to preserve TeamViewer ID
    $isInPlaceUpgrade = $false
    foreach ($i in $installs) {
        if ($ForceReinstall -or $i.IsExeInstall -or $i.IsFullClient) {
            Uninstall-TeamViewer $i
        }
        else {
            Write-Log "Preserving existing MSI Host v$($i.Version) for in-place upgrade"
            $isInPlaceUpgrade = $true
        }
    }

    # 4. Install or upgrade TeamViewer Host
    Write-Log 'Installing TeamViewer Host'
    $msiArgs = "/i `"$MsiPath`" /qn /norestart REMOVE=f.DesktopShortcut CUSTOMCONFIGID=$CustomConfigId /l*v `"$MsiLog`""
    $msiCode = Invoke-Process 'msiexec.exe' $msiArgs
    Write-Log "msiexec exit code: $msiCode"
    # 3010 and 1641 mean success with a reboot pending
    if ($msiCode -notin 0, 3010, 1641) { throw "MSI install failed with exit code $msiCode" }
    if ($msiCode -ne 0) { Write-Log 'Install succeeded, reboot pending' }

    # 5. Wait for the service to start
    $deadline = (Get-Date).AddMinutes(2)
    do {
        Start-Sleep -Seconds 5
        $service = Get-Service -Name 'TeamViewer' -ErrorAction SilentlyContinue
    } until (($service -and $service.Status -eq 'Running') -or (Get-Date) -gt $deadline)
    if (-not $service -or $service.Status -ne 'Running') { throw 'TeamViewer service did not start' }
    Start-Sleep -Seconds 5

    # 6. Assign device (uses --reassign on in-place upgrades to cleanly refresh policy/alias)
    $installed = @(Get-TeamViewerInstall) | Select-Object -First 1
    if (-not $installed) { throw 'TeamViewer.exe not found after install' }
    Write-Log "Installed version $($installed.Version), assigning device"

    $assignArgs = "assignment --id $AssignmentId --device-alias `"$env:COMPUTERNAME`" --retries 5 --timeout 120"
    if ($isInPlaceUpgrade) { $assignArgs += ' --reassign' }

    $assignCode = Invoke-Process $installed.Exe $assignArgs 180
    Write-Log "Assignment exit code: $assignCode"
    if ($assignCode -ne 0) { throw "Assignment failed with exit code $assignCode" }

    Write-Log 'Deployment complete'
    exit 0
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    exit 1
}
