# Sign the disposable Getman runner and launcher for the manual CI smoke test.
$ErrorActionPreference = 'Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or
    $env:GITHUB_ACTIONS -ne 'true' -or $env:GITHUB_EVENT_NAME -ne 'workflow_dispatch') {
    throw 'Requires a manual run on a disposable hosted Windows VM'
}
$tool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" |
    Sort-Object FullName -Descending | Select-Object -First 1
if (!$tool) { throw 'Windows SDK required' }
$runner = (Get-Item 'build/portable/versions/1.14.0/getman.exe').FullName
$candidate = (Get-Item 'build/candidate/versions/1.15.0/getman.exe').FullName
$launcher = (Get-Item 'build/portable/GetmanLauncher.exe').FullName
$cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=Getman Pilot' `
    -CertStoreLocation Cert:\CurrentUser\My -KeyExportPolicy NonExportable `
    -HashAlgorithm SHA256 -NotAfter (Get-Date).AddHours(2)
$id = $cert.Thumbprint
try {
    $public = Export-Certificate -Cert $cert -FilePath "$env:RUNNER_TEMP/pilot.cer"
    & $tool.FullName sign /fd SHA256 /sha1 $id $runner $launcher $candidate
    if ($LASTEXITCODE) { throw 'Failed to sign the pilot runner' }
} finally {
    # Destroy the private key before trusting the self-signed test identity.
    Remove-Item "Cert:\CurrentUser\My\$id" -DeleteKey
}
try {
    # The user root store may open a confirmation dialog in session zero.
    # Match the kit's hosted Windows probe. Only the public leaf remains.
    Write-Host 'Importing the disposable test certificate on the hosted VM'
    Import-Certificate -FilePath $public.FullName -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
    Write-Host 'Checking the Authenticode chain and thumbprint'
    $signature = Get-AuthenticodeSignature -LiteralPath $runner
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $id) {
        throw "Unexpected pilot signature: $($signature.Status)"
    }
    $env:GETMAN_UPDATE_WINDOWS_CERTIFICATE = $id
    Write-Host 'Starting signed portable verification'
    python -u tool/update_pilot/rehearsal.py
    if ($LASTEXITCODE) { throw 'Portable update verification failed' }
} finally {
    if (Test-Path "Cert:\LocalMachine\Root\$id") {
        Remove-Item "Cert:\LocalMachine\Root\$id"
    }
    Remove-Item -LiteralPath $public.FullName
    Write-Host 'Removed disposable test certificate'
}
