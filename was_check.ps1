###############################################################################
#  IBM WAS ND — Remote Application Status Check  (Windows PowerShell)
#  Runs from YOUR Windows machine → SSHes to WAS server → wsadmin → YES / NO
#
#  Requirements: OpenSSH (built into Win10/11) or PuTTY plink on PATH
#
#  Usage:
#    .\was_check.ps1 -Host 192.168.1.10 -User wasadmin -App MyWebApp
#    .\was_check.ps1 -Host 192.168.1.10 -User wasadmin -App OrderService -Profile AppSrv02
#    .\was_check.ps1 -Host 192.168.1.10 -User wasadmin -ListApps
#
#  Optional parameters:
#    -Profile   <profile>   WAS profile name      (default: AppSrv01)
#    -WasHome   <path>      WAS install dir        (default: /opt/IBM/WebSphere/AppServer)
#    -SoapPort  <port>      wsadmin SOAP port      (default: 8880)
#    -SshKey    <path>      SSH private key file   (default: ~\.ssh\id_rsa)
#    -SshPort   <port>      SSH port               (default: 22)
#    -ListApps             List ALL deployed apps
###############################################################################

param(
    [Parameter(Mandatory=$true)]
    [string]$WasHost,

    [Parameter(Mandatory=$true)]
    [string]$User,

    [string]$App       = "",
    [string]$WasHome   = "/opt/IBM/WebSphere/AppServer",
    [string]$Profile   = "AppSrv01",
    [int]   $SoapPort  = 8880,
    [string]$SshKey    = "$HOME\.ssh\id_rsa",
    [int]   $SshPort   = 22,
    [switch]$ListApps
)

# ── Validate ──────────────────────────────────────────────────────────────────
if (-not $ListApps -and [string]::IsNullOrWhiteSpace($App)) {
    Write-Host ""
    Write-Host "ERROR: Provide -App <ApplicationName> or use -ListApps" -ForegroundColor Red
    Write-Host ""
    Write-Host "Examples:" -ForegroundColor Cyan
    Write-Host "  .\was_check.ps1 -WasHost 192.168.1.10 -User wasadmin -App MyWebApp" -ForegroundColor Gray
    Write-Host "  .\was_check.ps1 -WasHost 192.168.1.10 -User wasadmin -ListApps" -ForegroundColor Gray
    exit 1
}

$WSADMIN = "$WasHome/profiles/$Profile/bin/wsadmin.sh"

# ── Detect SSH client (OpenSSH built-in or plink) ────────────────────────────
$UseSSH   = $null -ne (Get-Command ssh   -ErrorAction SilentlyContinue)
$UsePlink = $null -ne (Get-Command plink -ErrorAction SilentlyContinue)

if (-not $UseSSH -and -not $UsePlink) {
    Write-Host "ERROR: No SSH client found. Install OpenSSH (Settings > Apps > Optional Features) or PuTTY plink." -ForegroundColor Red
    exit 1
}

function Invoke-SSHCommand {
    param([string]$RemoteScript)

    # Write script to a local temp file, copy via SSH, run, clean up
    $tmpLocal  = [System.IO.Path]::GetTempFileName() -replace '\\','/'
    $tmpRemote = "/tmp/_was_ps_$([System.Diagnostics.Process]::GetCurrentProcess().Id).py"

    $RemoteScript | Set-Content -Path $tmpLocal -Encoding UTF8

    if ($UseSSH) {
        $keyOpt = if (Test-Path $SshKey) { "-i `"$SshKey`"" } else { "" }
        # Copy the Jython script to the remote server
        $scpCmd = "scp -o StrictHostKeyChecking=no -P $SshPort $keyOpt `"$tmpLocal`" ${User}@${WasHost}:${tmpRemote}"
        Invoke-Expression $scpCmd 2>$null | Out-Null
        # Run wsadmin with it, then delete
        $runCmd = "ssh -o StrictHostKeyChecking=no -p $SshPort $keyOpt ${User}@${WasHost} `"$WSADMIN -lang jython -conntype SOAP -host localhost -port $SoapPort -f $tmpRemote 2>/dev/null; rm -f $tmpRemote`""
        $output = Invoke-Expression $runCmd 2>$null
    } else {
        # plink (PuTTY)
        $keyOpt = if (Test-Path $SshKey) { "-i `"$SshKey`"" } else { "" }
        $scpCmd = "pscp -P $SshPort $keyOpt `"$tmpLocal`" ${User}@${WasHost}:${tmpRemote}"
        Invoke-Expression $scpCmd 2>$null | Out-Null
        $runCmd = "plink -batch -P $SshPort $keyOpt ${User}@${WasHost} `"$WSADMIN -lang jython -conntype SOAP -host localhost -port $SoapPort -f $tmpRemote 2>/dev/null; rm -f $tmpRemote`""
        $output = Invoke-Expression $runCmd 2>$null
    }

    Remove-Item $tmpLocal -Force -ErrorAction SilentlyContinue
    return $output
}

# ── Test SSH connectivity ─────────────────────────────────────────────────────
Write-Host ""
Write-Host "Connecting to $WasHost as $User..." -ForegroundColor Cyan
try {
    if ($UseSSH) {
        $keyOpt = if (Test-Path $SshKey) { "-i `"$SshKey`"" } else { "" }
        $testOut = Invoke-Expression "ssh -o StrictHostKeyChecking=no -o BatchMode=yes -p $SshPort $keyOpt ${User}@${WasHost} echo OK 2>&1"
    } else {
        $keyOpt = if (Test-Path $SshKey) { "-i `"$SshKey`"" } else { "" }
        $testOut = Invoke-Expression "plink -batch -P $SshPort $keyOpt ${User}@${WasHost} echo OK 2>&1"
    }
    if ($testOut -notmatch "OK") { throw "SSH test failed" }
    Write-Host "✔ SSH connection OK" -ForegroundColor Green
} catch {
    Write-Host "ERROR: Cannot SSH into $WasHost. Check host/user/key." -ForegroundColor Red
    exit 1
}

###############################################################################
# MODE 1 — List ALL applications
###############################################################################
if ($ListApps) {
    Write-Host "Fetching all deployed applications from WAS..." -ForegroundColor Cyan

    $jython = @'
import sys
try:
    apps = AdminControl.queryNames('type=Application,*')
    if not apps:
        print 'NO_APPS'
        sys.exit(0)
    for mbean in str(apps).split('\n'):
        mbean = mbean.strip()
        if not mbean:
            continue
        try:
            name  = AdminControl.getAttribute(mbean, 'name')
            state = AdminControl.getAttribute(mbean, 'state')
            answer = 'YES' if str(state).upper() == 'STARTED' else 'NO'
            print 'APP|' + str(name) + '|' + str(state) + '|' + answer
        except:
            pass
except Exception, e:
    print 'ERROR:' + str(e)
    sys.exit(1)
'@

    $raw = Invoke-SSHCommand -RemoteScript $jython

    Write-Host ""
    Write-Host "+--------------------------------------------------------------------+" -ForegroundColor Cyan
    Write-Host "|   IBM WAS -- All Deployed Applications                             |" -ForegroundColor Cyan
    Write-Host "|   Server: $($WasHost.PadRight(56))|" -ForegroundColor Cyan
    Write-Host "+-----------------------------------+-----------+--------------+" -ForegroundColor Cyan
    Write-Host ("  {0,-33}  {1,-9}  {2,-12}" -f "APPLICATION NAME", "STATE", "RUNNING?") -ForegroundColor Cyan
    Write-Host "+-----------------------------------+-----------+--------------+" -ForegroundColor Cyan

    $found = $false
    foreach ($line in $raw -split "`n") {
        if ($line -notmatch '^APP\|') { continue }
        $found = $true
        $parts  = $line.Trim() -split '\|'
        $name   = $parts[1].Trim()
        $state  = $parts[2].Trim()
        $answer = $parts[3].Trim()

        if ($answer -eq "YES") {
            Write-Host ("  {0,-33}  {1,-9}  {2,-12}" -f $name, $state, "$answer  [OK]") -ForegroundColor Green
        } else {
            Write-Host ("  {0,-33}  {1,-9}  {2,-12}" -f $name, $state, "$answer  [DOWN]") -ForegroundColor Red
        }
    }

    if (-not $found) {
        Write-Host "  No applications found (or wsadmin could not connect)" -ForegroundColor Yellow
    }

    Write-Host "+-----------------------------------+-----------+--------------+" -ForegroundColor Cyan
    Write-Host ""
    exit 0
}

###############################################################################
# MODE 2 — Check ONE specific application
###############################################################################
Write-Host "Checking application: $App" -ForegroundColor Cyan

$jython = @"
import sys
app_name = '$App'
try:
    mbean = AdminControl.queryNames('type=Application,name=' + app_name + ',*')
    if not mbean:
        print 'STATUS:NOT_FOUND'
        sys.exit(1)
    state = AdminControl.getAttribute(mbean, 'state')
    print 'STATUS:' + str(state)
    if str(state).upper() == 'STARTED':
        sys.exit(0)
    else:
        sys.exit(1)
except Exception, e:
    print 'STATUS:ERROR:' + str(e)
    sys.exit(1)
"@

$raw = Invoke-SSHCommand -RemoteScript $jython
$statusLine = ($raw -split "`n" | Where-Object { $_ -match '^STATUS:' } | Select-Object -Last 1)

Write-Host ""
Write-Host "+------------------------------------------------------+" -ForegroundColor Cyan
Write-Host "|        IBM WAS -- Application Status Check           |" -ForegroundColor Cyan
Write-Host "+------------------------------------------------------+" -ForegroundColor Cyan
Write-Host ("|  Server      : {0,-37}|" -f $WasHost)   -ForegroundColor Cyan
Write-Host ("|  Profile     : {0,-37}|" -f $Profile)   -ForegroundColor Cyan
Write-Host ("|  Application : {0,-37}|" -f $App)       -ForegroundColor Cyan
Write-Host "+------------------------------------------------------+" -ForegroundColor Cyan

if ($statusLine -match "STATUS:STARTED") {
    Write-Host "|  Status      :  YES  [OK]  Application is RUNNING   |" -ForegroundColor Green
    $result = "YES"
} elseif ($statusLine -match "STATUS:NOT_FOUND") {
    Write-Host "|  Status      :  NOT_FOUND  App not deployed on server|" -ForegroundColor Yellow
    $result = "NOT_FOUND"
} elseif ($statusLine -match "STATUS:ERROR") {
    Write-Host "|  Status      :  ERROR  Check wsadmin/SOAP connection |" -ForegroundColor Red
    $result = "ERROR"
} else {
    Write-Host "|  Status      :  NO   [DOWN]  Application is STOPPED  |" -ForegroundColor Red
    $result = "NO"
}

Write-Host ("|  Time        : {0,-37}|" -f (Get-Date -Format "HH:mm:ss  dd-MM-yyyy")) -ForegroundColor Cyan
Write-Host "+------------------------------------------------------+" -ForegroundColor Cyan
Write-Host ""

# Plain output (for use in other scripts / Task Scheduler)
Write-Output $result

# Exit code: 0 = RUNNING, 1 = STOPPED/ERROR
exit $(if ($result -eq "YES") { 0 } else { 1 })
