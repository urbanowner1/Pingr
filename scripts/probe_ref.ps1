param([string[]]$Refs)
$key = 'sb_publishable_MkbvQD8AuDeGdHaMRkj32w_qUkLaYkM'
foreach ($ref in $Refs) {
  $ref = $ref.Trim()
  $doh = ''
  try {
    $d = Invoke-RestMethod -Uri "https://dns.google/resolve?name=$ref.supabase.co&type=A" -TimeoutSec 15
    $doh = "doh=$($d.Status)"
  } catch { $doh = "doh=err" }
  $ips = ''
  try {
    $ips = (Resolve-DnsName "$ref.supabase.co" -Type A -ErrorAction Stop | Where-Object { $_.IPAddress } | Select-Object -ExpandProperty IPAddress) -join ','
  } catch { $ips = 'none' }
  $auth = ''
  try {
    $r = Invoke-WebRequest -Uri "https://$ref.supabase.co/auth/v1/settings" -Headers @{ apikey = $key } -UseBasicParsing -TimeoutSec 20
    $auth = "auth=$($r.StatusCode)"
  } catch {
    $c = $null; try { $c = $_.Exception.Response.StatusCode.value__ } catch {}
    $auth = "auth=$c"
  }
  "$ref len=$($ref.Length) $doh ips=$ips $auth"
}
