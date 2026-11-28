# W-OB-5 Chart Styles lab 3 (lenovo-5): where each kind's Chart Styles gallery starts.
# Lab 2 showed Word takes any value 201-360 on any chart, so the values alone do not name a kind's gallery.
# Here Word inserts one chart of each kind itself with Style -1 (its default), and we log the ChartStyle it got:
# that is Style 1 of the kind's gallery. Same v4 rules: the input is opened read-only, nothing is saved or exported,
# Close(0) then Quit(0). Only progress.log and errors.txt are written, into .\word-win\.
# Run from this folder on the Windows box:  powershell -ExecutionPolicy Bypass -File gallery-lab.ps1
$ErrorActionPreference = "Continue"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$in = Join-Path $here "wobstyle2.docx"
$outDir = Join-Path $here "word-win"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$err = Join-Path $outDir "errors.txt"; $log = Join-Path $outDir "progress.log"
"" | Set-Content $err; "" | Set-Content $log
function Note($m) { Add-Content -Path $err -Value $m }
function Step($m) { Add-Content -Path $log -Value ("{0:HH:mm:ss} {1}" -f (Get-Date), $m) }
# XlChartType values.
$kinds = [ordered]@{ column = 51; bar = 57; line = 4; lineMarkers = 65; pie = 5; area = 1; scatter = -4169;
                     scatterLines = 74; doughnut = -4120; radar = -4151; radarMarkers = 81; stackedColumn = 52 }
Step "start"
$app = New-Object -ComObject Word.Application
$app.DisplayAlerts = 0
Step "word started"
try {
    $d = $app.Documents.Open($in, $false, $true)
    Step "opened"
    foreach ($k in $kinds.Keys) {
        try {
            $r = $d.Content; $r.Collapse(0)
            Step "$k adding"
            $s = $d.InlineShapes.AddChart2(-1, $kinds[$k], $r)
            $c = $s.Chart
            Step "$k type=$($c.ChartType) default style $($c.ChartStyle)"
            try { $c.ChartData.Workbook.Application.Quit() } catch { }
        } catch { Note "$k : $($_.Exception.Message)"; Step "$k failed" }
    }
    $d.Close(0)
    Step "closed"
} catch { Note "run: $($_.Exception.Message)" }
finally { $app.Quit(0); Step "quit" }
