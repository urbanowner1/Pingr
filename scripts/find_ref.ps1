$base = 'mfibodmiwrwxbdxhgvbih'
$key = 'sb_publishable_MkbvQD8AuDeGdHaMRkj32w_qUkLaYkM'
$alphabet = 'abcdefghijklmnopqrstuvwxyz'
$chars = $base.ToCharArray()
$cands = New-Object System.Collections.Generic.List[string]
$cands.Add($base)
# одна замена символа
for ($i = 0; $i -lt $chars.Length; $i++) {
  foreach ($c in $alphabet.ToCharArray()) {
    if ($c -ne $chars[$i]) {
      $arr = $chars.Clone()
      $arr[$i] = $c
      $cands.Add(-join $arr)
    }
  }
}
# транспозиция соседних символов
for ($i = 0; $i -lt $chars.Length - 1; $i++) {
  $arr = $chars.Clone()
  $t = $arr[$i]; $arr[$i] = $arr[$i+1]; $arr[$i+1] = $t
  $cands.Add(-join $arr)
}
$unique = @($cands | Sort-Object -Unique)
Write-Output "candidates=$($unique.Count)"
$found = @()
foreach ($r in $unique) {
  try {
    $d = Invoke-RestMethod -Uri "https://dns.google/resolve?name=$r.supabase.co&type=A" -TimeoutSec 8
    if ($d.Status -eq 0) {
      $ips = (($d.Answer | Where-Object { $_.type -eq 1 } | ForEach-Object { $_.data }) -join ',')
      Write-Output "DNS OK: $r -> $ips"
      $found += $r
    }
  } catch { }
}
if ($found.Count -eq 0) { Write-Output 'no dns match' } else {
  foreach ($r in $found) {
    try {
      $x = Invoke-WebRequest -Uri "https://$r.supabase.co/auth/v1/settings" -Headers @{ apikey = $key } -UseBasicParsing -TimeoutSec 15
      Write-Output "KEY OK: $r status=$($x.StatusCode)"
    } catch {
      $c = $null; try { $c = $_.Exception.Response.StatusCode.value__ } catch {}
      Write-Output "KEY FAIL: $r status=$c"
    }
  }
}
