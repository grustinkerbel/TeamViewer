$MsiPath = 'C:\Windows\Temp\TeamViewer_Host.msi'
$LogDir = 'C:\Windows\Temp\TeamViewerInstallLogs'
$LogPath = Join-Path $LogDir 'TeamViewerHost-install.log'
$MsiLogPath = Join-Path $LogDir 'TeamViewerHost-msi.log'

New-Item -Path $LogDir -ItemType Directory -Force | Out-Null

function Write-Log {
    param([string]$Message)
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message" |
        Tee-Object -FilePath $LogPath -Append
}

try {
    Write-Log 'Starting TeamViewer Host installation.'

    if (-not (Test-Path -LiteralPath $MsiPath)) {
        throw "Installer not found: $MsiPath"
    }

    # Check both 64-bit and 32-bit uninstall registry locations.
    $uninstallPaths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    $installedApps = Get-ItemProperty -Path $uninstallPaths -ErrorAction SilentlyContinue
    $fullVersion = $installedApps | Where-Object {
        $_.DisplayName -match '^TeamViewer(?:\s|$)' -and
        $_.DisplayName -notmatch 'Host'
    } | Select-Object -First 1

    if ($fullVersion) {
        Write-Log "Full TeamViewer is installed ('$($fullVersion.DisplayName)'). Skipping Host installation."
        exit 0
    }

    Write-Log 'Full TeamViewer not detected. Installing TeamViewer Host.'

    $arguments = @(
        '/i'
        "`"$MsiPath`""
        '/qn'
        '/norestart'
        'REMOVE=f.DesktopShortcut'
        'CUSTOMCONFIGID=65ywppg'
        'ASSIGNMENTID=0001CoABChCbseFQ9XkR8blqcqriH0v4EigIACAAAgAJAKdbnvI5St1BcnpZ7ddcSRtIUUfjpF-OX4ybXM41106FGkBlSBecAL0IKkDfLU3JQy_jeL_9bCr8o-ToZ3QQAAFqmhoVcme_B8iQJuJRv25tRpSC9DHJkQ-Yeb6_8M3M7qYmIAEQqZKN4QQ='
        '/L*v'
        "`"$MsiLogPath`""
    )

    $process = Start-Process -FilePath 'msiexec.exe' `
        -ArgumentList $arguments -Wait -PassThru

    Write-Log "MSI installer exited with code $($process.ExitCode)."

    if ($process.ExitCode -notin @(0, 3010)) {
        throw "TeamViewer Host installation failed with exit code $($process.ExitCode). See $MsiLogPath"
    }

    if ($process.ExitCode -eq 3010) {
        Write-Log 'Installation succeeded; a restart is required.'
    } else {
        Write-Log 'Installation succeeded.'
    }
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    exit 1
}
