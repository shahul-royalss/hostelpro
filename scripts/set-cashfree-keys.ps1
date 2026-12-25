# Saves Cashfree's App ID and Secret Key as Supabase secrets, and puts the webhook address on the clipboard.
# Run it in your own terminal. It asks for both values, checks them with Cashfree first, and shows neither.
$ErrorActionPreference = 'Stop'
$project = 'nimxvgzscbanhtvgnjll'

function Read-Hidden([string]$label) {
  $p = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((Read-Host $label -AsSecureString))
  try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($p).Trim() } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($p) }
}

$id = Read-Hidden 'Paste the Cashfree APP ID, then press Enter'
$secret = Read-Hidden 'Paste the Cashfree SECRET KEY, then press Enter'
if ($id -notmatch '^[A-Za-z0-9_-]{8,200}$' -or $secret -notmatch '^[A-Za-z0-9_-]{16,200}$') {
  Write-Host 'One of the two does not look right. Copy it again, without spaces. Nothing was saved.' -ForegroundColor Red; exit 1
}

# A made-up order: Cashfree answers 404 when it accepts the keys, and 401 when it does not.
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$status = 0
try {
  $status = [int](Invoke-WebRequest -UseBasicParsing -TimeoutSec 25 -Uri "https://api.cashfree.com/pg/orders/AP$('0' * 22)" -Headers @{
    'x-client-id' = $id; 'x-client-secret' = $secret; 'x-api-version' = '2025-01-01' }).StatusCode
} catch [Net.WebException] { if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode } }
if ($status -eq 401) {
  Write-Host 'Cashfree did not accept these keys. Copy both from the LIVE (production) dashboard, not from Test. Nothing was saved.' -ForegroundColor Red; exit 1
}
if ($status -ne 404) {
  Write-Host "Cashfree could not check the keys now (answer $status). Try again in a minute. Nothing was saved." -ForegroundColor Red; exit 1
}
Write-Host 'Cashfree accepted the keys. Saving them...'

$file = [IO.Path]::GetTempFileName()
try {
  [IO.File]::WriteAllLines($file, [string[]]@("CASHFREE_APP_ID=$id", "CASHFREE_SECRET_KEY=$secret"))
  & npx.cmd -y supabase secrets set --env-file $file --project-ref $project --yes | Out-Null
  if ($LASTEXITCODE -ne 0) { Write-Host 'Supabase did not save them. Try again.' -ForegroundColor Red; exit 1 }
} finally { Remove-Item $file -Force }

Set-Clipboard "https://$project.supabase.co/functions/v1/pay-webhook"
Write-Host 'Saved. The webhook address is on your clipboard: paste it in Cashfree, Payment Gateway, Developers, Webhooks.' -ForegroundColor Green
