param(
    [Parameter(Mandatory = $true)][string]$FlutterSdk,
    [Parameter(Mandatory = $true)][string]$Evidence
)

$ErrorActionPreference = "Stop"
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    [Console]::Error.WriteLine("Run this verifier on the selected Windows desktop host.")
    exit 78
}
$sdk = (Resolve-Path -LiteralPath $FlutterSdk).ProviderPath
$dart = Join-Path $sdk "bin\cache\dart-sdk\bin\dart.exe"
$runner = Join-Path $PSScriptRoot "verify_desktop_host.dart"
& $dart $runner "windows" $sdk $Evidence
exit $LASTEXITCODE
