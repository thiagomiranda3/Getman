# Sign the disposable Getman runner and launcher for the manual CI smoke test.
$ErrorActionPreference = 'Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or
    $env:GITHUB_ACTIONS -ne 'true' -or $env:GITHUB_EVENT_NAME -ne 'workflow_dispatch') {
    throw 'Requires a manual run on a disposable hosted Windows VM'
}
$tool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" |
    Sort-Object FullName -Descending | Select-Object -First 1
if (!$tool) { throw 'Windows SDK required' }
$runner = (Get-Item 'build/portable/versions/1.0.0/getman.exe').FullName
$launcher = (Get-Item 'build/portable/GetmanLauncher.exe').FullName
$cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=Getman Pilot' `
    -CertStoreLocation Cert:\CurrentUser\My -KeyExportPolicy NonExportable `
    -HashAlgorithm SHA256 -NotAfter (Get-Date).AddHours(2)
$id = $cert.Thumbprint
try {
    $public = Export-Certificate -Cert $cert -FilePath "$env:RUNNER_TEMP/pilot.cer"
    & $tool.FullName sign /fd SHA256 /sha1 $id $runner $launcher
    if ($LASTEXITCODE) { throw 'Failed to sign the pilot runner' }
} finally {
    # Destroy the private key before trusting the self-signed test identity.
    Remove-Item "Cert:\CurrentUser\My\$id" -DeleteKey
}
try {
    # Authenticode requires a trusted chain. Only the disposable VM gets
    # the public certificate. Remove it immediately after the launch test.
    Import-Certificate -FilePath $public.FullName -CertStoreLocation Cert:\CurrentUser\Root | Out-Null
    $signature = Get-AuthenticodeSignature -LiteralPath $runner
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $id) {
        throw "Unexpected pilot signature: $($signature.Status)"
    }
    $env:GETMAN_UPDATE_WINDOWS_CERTIFICATE = $id
    python tool/update_pilot/rehearsal.py
    if ($LASTEXITCODE) { throw 'Portable update verification failed' }
} finally {
    if (Test-Path "Cert:\CurrentUser\Root\$id") { Remove-Item "Cert:\CurrentUser\Root\$id" }
}
