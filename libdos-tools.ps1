function Invoke-LibdosTool([string]$Path, [string[]]$Arguments) {
    # Windows PowerShell treats redirected native stderr as errors, even on success.
    $ErrorActionPreference = "Continue"
    $global:LASTEXITCODE = $null
    $output = @(& $Path @Arguments 2>&1 | ForEach-Object { "$_" })
    if ($null -eq $LASTEXITCODE) {
        throw "Could not start $Path`n$($output -join "`n")"
    }
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output }
}
