[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$Payload,
    [Parameter(Mandatory=$true)][string]$Output,
    [Parameter(Mandatory=$true)][string]$Icon,
    [Parameter(Mandatory=$true)][ValidatePattern('^\d+\.\d+\.\d+\.\d+$')][string]$Version
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$csc = 'C:/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe'
$source = Join-Path $PSScriptRoot 'Installer.cs'
$zip = (Get-Item -LiteralPath $Payload).FullName
$ico = (Get-Item -LiteralPath $Icon).FullName
$exe = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
if ([IO.Path]::GetExtension($exe) -ine '.exe' -or $exe -in @($zip, $ico, $source, $csc)) {
    throw 'Output must be a separate .exe file.'
}
if ($zip.Contains(',')) { throw 'The csc resource path cannot contain a comma.' }
$versionString = ([Version]$Version).ToString(4)
if (@($versionString.Split('.') | Where-Object { [int]$_ -gt 65534 }).Count -gt 0) {
    throw 'Version components must be in the range 0..65534.'
}

# Windows PowerShell started by a PowerShell 7 runner may lack Get-FileHash.
function Get-NewClassSha256([string]$FilePath) {
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        $stream = [IO.File]::OpenRead($FilePath)
        try {
            return [BitConverter]::ToString($algorithm.ComputeHash($stream)).Replace('-', '')
        } finally {
            $stream.Dispose()
        }
    } finally {
        $algorithm.Dispose()
    }
}

$folder = [IO.Path]::GetDirectoryName($exe)
[void][IO.Directory]::CreateDirectory($folder)
$work = Join-Path $folder ('.newclass-build-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
try {
    $info = Join-Path $work 'BuildInfo.cs'
    $remove = Join-Path $work 'Uninstall.exe'
    $setup = Join-Path $work 'Setup.exe'
    $hash = Get-NewClassSha256 $zip
    $metadata = @"
using System.Reflection;
[assembly: AssemblyTitle("NewClass")]
[assembly: AssemblyProduct("NewClass")]
[assembly: AssemblyVersion("$versionString")]
[assembly: AssemblyFileVersion("$versionString")]
internal static class BuildInfo {
    internal const string Version = "$versionString";
    internal const string Hash = "$hash";
    internal const string UninstallerHash = "__HELPER_HASH__";
}
"@
    $metadata | Set-Content -LiteralPath $info -Encoding UTF8
    $common = @('/nologo', '/noconfig', '/target:winexe', '/platform:x64', '/optimize+',
        '/langversion:5', '/codepage:65001', '/utf8output', "/win32icon:$ico",
        '/r:System.dll', '/r:System.Core.dll', '/r:System.Drawing.dll',
        '/r:System.Windows.Forms.dll', '/r:System.IO.Compression.dll', '/r:Microsoft.CSharp.dll')
    # csc embeds its default asInvoker manifest. The small uninstaller needs no payload.
    & $csc @common '/define:UNINSTALLER' "/out:$remove" $source $info
    if ($LASTEXITCODE -ne 0) { throw 'Uninstaller compilation failed.' }
    $helperHash = Get-NewClassSha256 $remove
    $metadata.Replace('__HELPER_HASH__', $helperHash) | Set-Content -LiteralPath $info -Encoding UTF8
    & $csc @common "/out:$setup" "/resource:$zip,NewClass.Payload" "/resource:$remove,NewClass.Uninstaller" $source $info
    if ($LASTEXITCODE -ne 0) { throw 'Installer compilation failed.' }
    $check = Start-Process -FilePath $setup -ArgumentList '--verify' -Wait -PassThru
    if ($check.ExitCode -ne 0) { throw "Embedded payload verification failed ($($check.ExitCode))." }
    [IO.File]::Copy($setup, $exe, $true)
    $exe
} finally {
    foreach ($item in @('BuildInfo.cs', 'Uninstall.exe', 'Setup.exe')) {
        [IO.File]::Delete((Join-Path $work $item))
    }
    [IO.Directory]::Delete($work, $false)
}
