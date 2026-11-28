# W-OB-5 Chart Styles lab (lenovo-5), v2: Word applies each chart style itself, by COM, so we copy its exact chart XML.
# Run from this folder on the Windows box:  powershell -ExecutionPolicy Bypass -File style-lab.ps1
# Input (opened read-only, never written):  .\wobstyle.docx - one clustered column chart and one pie, made by our Insert > Chart.
# v4 (2026-11-28): XML only; PDF export of the chart file hung on the print box, so no ExportAsFixedFormat.
# v3: Save/SaveAs2 hang on the print box, so nothing is saved: the input is opened read-only (path + ReadOnly only), and
# each result is Word's flat-OPC dump ($d.WordOpenXML, every part) (no PDF); then Close(0).
# Writes NEW files only, into .\word-win\ :
#   progress.log                 one line after every step (watch it to see where it stands)
#   resave.xml                    the input as Word holds it, no change (save noise vs a style change)
#   style-NNN.xml                the input with ChartStyle = NNN set on every chart (201-214 column, 251-262 pie)
#   errors.txt                   anything that threw
# A name that exists is skipped, never overwritten. Word is started once and quit at the end, even on error.
$ErrorActionPreference = "Continue"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$in = Join-Path $here "wobstyle.docx"
$outDir = Join-Path $here "word-win"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$err = Join-Path $outDir "errors.txt"
$log = Join-Path $outDir "progress.log"
"" | Set-Content $err
"" | Set-Content $log
function Note($m) { Add-Content -Path $err -Value $m }
function Step($m) { Add-Content -Path $log -Value ("{0:HH:mm:ss} {1}" -f (Get-Date), $m) }
$wdExportFormatPDF = 17

# The input, opened read-only (only its path and ReadOnly; read-only open + PDF export never hung on the print box).
function OpenIn($app, $name) {
    $d = $app.Documents.Open($in, $false, $true)
    Step "$name opened"
    return $d
}
function SaveOut($d, $name) {
    # No Save/SaveAs2 (they hang on the print box): Word's flat-OPC dump of every part (XML only).
    $xml = Join-Path $outDir "$name.xml"; $pdf = Join-Path $outDir "$name.pdf"
    if (Test-Path -LiteralPath $xml) { Note "$name exists, not overwritten"; Step "$name exists, skipped"; return }
    try { [IO.File]::WriteAllText($xml, $d.WordOpenXML); Step "$name xml" } catch { Note "$name xml: $($_.Exception.Message)" }
}
function Charts($d) {
    $list = @()
    foreach ($s in $d.InlineShapes) { try { if ($s.HasChart) { $list += $s.Chart } } catch { Note "HasChart: $($_.Exception.Message)" } }
    return $list
}

Step "start"
$app = New-Object -ComObject Word.Application
$app.DisplayAlerts = 0
Step "word started"
try {
    # resave.xml came out in round 3; the PDF export hung after it, so v4 writes XML only and skips the probe.
    # One dump per style value, each from its own fresh read-only open. Column charts' gallery is 201-214 and pie
    # charts' 251-262 (Word/Excel style ids); a chart that refuses a value keeps its style and the refusal is logged.
    foreach ($v in @(201, 202, 203, 251, 252) + @(204..214) + @(253..262)) {
        $name = "style-{0:D3}" -f $v
        if (Test-Path -LiteralPath (Join-Path $outDir "$name.xml")) { Step "$name exists, skipped"; continue }
        $d = OpenIn $app $name
        try {
            $k = 0
            foreach ($c in (Charts $d)) {
                $k++
                Step "$name chart $k type=$($c.ChartType) setting"
                try { $c.ChartStyle = $v; Step "$name chart $k now $($c.ChartStyle)" } catch { Note "$name chart $k : $($_.Exception.Message)" }
            }
            SaveOut $d $name
        } catch { Note "style $v : $($_.Exception.Message)" } finally { $d.Close(0); Step "$name closed" }
    }
} catch {
    Note "run: $($_.Exception.Message)"
} finally {
    Step "quitting"
    $app.Quit(0)
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($app)
    Step "done"
}
