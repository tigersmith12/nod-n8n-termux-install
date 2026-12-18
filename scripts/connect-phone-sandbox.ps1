# Windows helper: open a loopback-only SSH tunnel; never edits Docker or n8n.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$PhoneAddress,
    [Parameter(Mandatory=$true)][string]$SandboxAddress,
    [ValidateRange(1,65535)][int]$SshPort = 2222,
    [ValidateRange(1,65535)][int]$LocalPort = 18080,
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$User = 'root',
    [string]$IdentityFile = ''
)
$ErrorActionPreference = 'Stop'
# An IPv4 literal prevents SSH option/forward-string injection and accidental
# remote DNS resolution. It also documents the LAN-only scope of this helper.
function Assert-IPv4([string]$value, [string]$name) {
    $ip = $null
    if (-not [System.Net.IPAddress]::TryParse($value, [ref]$ip) -or
        $ip.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork -or
        $value -notmatch '^\d+\.\d+\.\d+\.\d+$') {
        throw "$name must be an IPv4 address."
    }
}
Assert-IPv4 $PhoneAddress 'PhoneAddress'
Assert-IPv4 $SandboxAddress 'SandboxAddress'
if ($PhoneAddress -eq '0.0.0.0' -or $SandboxAddress -eq '0.0.0.0') { throw 'Unspecified addresses are not allowed.' }
if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) { throw 'Windows OpenSSH client not found.' }
Write-Host 'SSH host key must already be verified and trusted. This window must stay open.'
Write-Host "PC n8n sandbox URL: http://host.docker.internal:$LocalPort"
Write-Host 'Only the Windows loopback port is opened; this script does not expose the sandbox to your network.'
$sshArgs = @('-N', '-o', 'ExitOnForwardFailure=yes', '-o', 'StrictHostKeyChecking=yes', '-o', 'ServerAliveInterval=30', '-o', 'ServerAliveCountMax=3', '-L', "127.0.0.1:${LocalPort}:${SandboxAddress}:8080", '-p', "$SshPort")
if ($IdentityFile) { $sshArgs += @('-i', $IdentityFile, '-o', 'IdentitiesOnly=yes') }
$sshArgs += "$User@$PhoneAddress"
& ssh @sshArgs
if ($LASTEXITCODE -ne 0) { throw "SSH tunnel ended with exit code $LASTEXITCODE." }
