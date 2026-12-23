# Saves PayU's merchant key and salt as Supabase secrets, and puts the webhook address on the clipboard.
# Run it in your own terminal. It asks for both values, checks them with PayU first, and shows neither.
$ErrorActionPreference = 'Stop'
$project = 'nimxvgzscbanhtvgnjll'

function Read-Hidden([string]$label) {
  $p = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((Read-Host $label -AsSecureString))
  try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($p).Trim() } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($p) }
}
function Get-Digest([string]$name, [string]$text) {
  -join ([Security.Cryptography.HashAlgorithm]::Create($name).ComputeHash([Text.Encoding]::UTF8.GetBytes($text)) | ForEach-Object { $_.ToString('x2') })
}

$key = Read-Hidden 'Paste the PayU merchant KEY, then press Enter'
$salt = Read-Hidden 'Paste the PayU merchant SALT, then press Enter'
if ($key -notmatch '^[A-Za-z0-9]{4,32}$' -or $salt -notmatch '^[A-Za-z0-9]{8,64}$') {
  Write-Host 'One of the two does not look right. Copy it again, without spaces. Nothing was saved.' -ForegroundColor Red; exit 1
}

# A made-up order: PayU answers "Not Found" when it accepts the key and salt.
$probe = 'PU' + '0' * 22
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$reply = Invoke-RestMethod -Method Post -TimeoutSec 25 -Uri 'https://info.payu.in/merchant/postservice.php?form=2' -Body @{
  key = $key; command = 'verify_payment'; var1 = $probe; hash = Get-Digest 'SHA512' "$key|verify_payment|$probe|$salt" }
if (-not $reply.transaction_details.$probe) {
  Write-Host 'PayU did not accept this key and salt. Check that both are the LIVE ones, and use the 32-character salt. Nothing was saved.' -ForegroundColor Red; exit 1
}
Write-Host 'PayU accepted the key and salt. Saving them...'

$file = [IO.Path]::GetTempFileName()
try {
  [IO.File]::WriteAllLines($file, [string[]]@("PAYU_MERCHANT_KEY=$key", "PAYU_MERCHANT_SALT=$salt"))
  & npx.cmd -y supabase secrets set --env-file $file --project-ref $project --yes | Out-Null
  if ($LASTEXITCODE -ne 0) { Write-Host 'Supabase did not save them. Try again.' -ForegroundColor Red; exit 1 }
} finally { Remove-Item $file -Force }

Set-Clipboard "https://$project.supabase.co/functions/v1/payu-return/$((Get-Digest 'SHA256' "webhook|$salt").Substring(0, 32))"
Write-Host 'Saved. The webhook address is on your clipboard: paste it in PayU, Settings, Webhooks.' -ForegroundColor Green
