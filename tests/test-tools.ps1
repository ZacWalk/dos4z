$ErrorActionPreference = "Stop"
. (Join-Path (Split-Path $PSScriptRoot -Parent) "libdos-tools.ps1")

$exe = (Get-Process -Id $PID).Path
foreach ($code in 0, 7) {
    $tool = Invoke-LibdosTool $exe @("-NoProfile", "-NonInteractive", "-Command",
        "[Console]::Out.WriteLine(123); [Console]::Error.WriteLine(456); exit $code")
    if ($tool.ExitCode -ne $code -or $tool.Output -notcontains "123" -or $tool.Output -notcontains "456") {
        throw "Native stdout, stderr or exit code $code was lost: $($tool | Out-String)"
    }
    if ($ErrorActionPreference -ne "Stop") { throw "The tool changed its caller's error handling" }
    Write-Host "PASS native stdout/stderr with exit code $code"
}

$missing = Join-Path ([IO.Path]::GetTempPath()) "$([Guid]::NewGuid()).exe"
$failedToStart = $false
try {
    $null = Invoke-LibdosTool $missing @()
} catch [System.Management.Automation.CommandNotFoundException] {
    $failedToStart = $true
}
if (-not $failedToStart) { throw "A tool that could not start appeared to succeed" }
Write-Host "PASS missing native executable"
