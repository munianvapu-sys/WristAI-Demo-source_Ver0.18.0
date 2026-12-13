param([string]$BrowserPath = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe')
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
$reviewDir = Join-Path $projectRoot ('build\preview-check-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $reviewDir -Force | Out-Null
$profilePath = Join-Path $reviewDir 'profile'
$previewURI = ([Uri](Join-Path $projectRoot 'web-preview\index.html')).AbsoluteUri + '?checks=1'
$screenshotPath = Join-Path $reviewDir 'preview-chat.png'
$stdoutPath = Join-Path $reviewDir 'stdout.txt'
$stderrPath = Join-Path $reviewDir 'stderr.txt'
$arguments = '--headless --disable-gpu --no-first-run --no-default-browser-check --disable-background-networking --disable-sync --disable-component-update --disable-background-timer-throttling --virtual-time-budget=12000 --window-size=1440,1000 --user-data-dir="' + $profilePath + '" --screenshot="' + $screenshotPath + '" --dump-dom ' + $previewURI
$browser = Start-Process -FilePath $BrowserPath -ArgumentList $arguments -WindowStyle Hidden -PassThru -Wait -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
$html = Get-Content -Raw -Encoding UTF8 -LiteralPath $stdoutPath
if ([string]::IsNullOrWhiteSpace($html) -or !$html.Contains('data-check-result="passed"')) {
    $result = [regex]::Match([string]$html, '<pre\b[^>]*\bid="preview-check-result"[^>]*>(.*?)</pre>', 'Singleline').Groups[1].Value
    throw "Browser checks did not pass: $result. See $reviewDir"
}
$result = [regex]::Match($html, '<pre\b[^>]*\bid="preview-check-result"[^>]*>(.*?)</pre>', 'Singleline').Groups[1].Value
if ([string]::IsNullOrWhiteSpace($result)) { throw "Browser report is missing. See $reviewDir" }
Write-Output ([System.Net.WebUtility]::HtmlDecode($result))
Write-Output "Screenshot: $screenshotPath"
