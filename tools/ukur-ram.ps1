# Mengukur RAM Rusdi Deck, termasuk jendelanya kalau terbuka, lalu membandingkan totalnya dengan batas.
param([int]$Detik = 15, [double]$BatasMB = 200, [string]$Kondisi = 'diam')
$puncak = 0; $total = $null
for ($i = 0; $i -lt $Detik; $i++) {
    $proses = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter "Name = 'rusdi-deck' OR Name = 'rusdi-editor'"
    if (-not $proses) { throw 'Rusdi Deck tidak jalan' }
    # WorkingSetPrivate adalah angka yang ditampilkan Task Manager.
    $jumlah = ($proses | Measure-Object WorkingSetPrivate -Sum).Sum / 1MB
    if ($jumlah -gt $puncak) { $puncak = $jumlah; $total = $proses }
    Start-Sleep 1
}
$total | ForEach-Object {
    [pscustomobject]@{
        Proses         = $_.Name
        TaskManager_MB = [math]::Round($_.WorkingSetPrivate / 1MB, 1)
        WorkingSet_MB  = [math]::Round($_.WorkingSet / 1MB, 1)
        Thread         = $_.ThreadCount
    }
} | Format-Table -AutoSize
$lolos = $puncak -lt $BatasMB
"{0}: puncak {1:N1} MB dari batas {2} MB, {3}" -f $Kondisi, $puncak, $BatasMB, $(if ($lolos) { 'lolos' } else { 'TIDAK lolos' })
if (-not $lolos) { exit 1 }
