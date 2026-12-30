# Self-check for clean.ps1. Works only in a temporary folder.
$Result = @{ Fails = 0; Ran = $false }

$StaleCleanerTest = {
    function Ok($name, $cond) {
        if ($cond) { Write-Host "ok    $name" } else { Write-Host "FAIL  $name"; $Result.Fails++ }
    }
    function Rejected($path) { try { $null = Test-CleanDir $path; $false } catch { $true } }
    function Listed($name) { @($S.Items | Where-Object { $_.Path -eq (Join-Path $D $name) }).Count -eq 1 }
    function Exists($name) { Test-Path -LiteralPath (Join-Path $D $name) }
    function Put($name) { [IO.File]::WriteAllText((Join-Path $D $name), 'x') }
    function Ahead($name) { (Get-Item -LiteralPath (Join-Path $D $name) -Force).LastWriteTimeUtc = [DateTime]::UtcNow.AddDays(1) }
    function Wait-Key {} # no keyboard in a test

    $win = $env:OS -eq 'Windows_NT'
    # The Windows temp folder is inside hidden AppData, which the folder check refuses.
    $base = if ($win) { $HOME } else { [IO.Path]::GetTempPath() }
    $T = Join-Path $base ('cleaner-test-' + [guid]::NewGuid().ToString('N'))
    $saved = $env:USERPROFILE, $env:ProgramData
    try {
        $me = Join-Path $T 'home'
        $D = Join-Path $me 'Downloads'
        $outside = Join-Path $T 'outside'
        $env:USERPROFILE = $me
        $env:ProgramData = Join-Path $T 'progdata'
        foreach ($dir in $D, "$D/old dir/sub", "$D/old [x]", "$D/mixed", "$D/linked", "$me/.config", "$me/AppData/x", "$me-other", "$env:ProgramData/x", $outside) {
            $null = New-Item -ItemType Directory -Force -Path $dir
        }
        foreach ($f in 'old.zip', 'report [1].txt', 'old dir/sub/a', 'old [x]/a', 'mixed/old', '.hidden', 'app.lnk', 'site.URL', 'new.zip', 'mixed/new', 'born.txt', 'later.txt') { Put $f }
        [IO.File]::WriteAllText("$outside/keep", 'x')
        $hidden = Get-Item -LiteralPath (Join-Path $D '.hidden') -Force
        $hidden.Attributes = $hidden.Attributes -bor [IO.FileAttributes]::Hidden
        $linkType = if ($win) { 'Junction' } else { 'SymbolicLink' }
        $null = New-Item -ItemType $linkType -Path (Join-Path $D 'link') -Target $outside
        $null = New-Item -ItemType $linkType -Path (Join-Path $D 'linked/inner') -Target $outside
        Ahead 'new.zip'; Ahead 'mixed/new'
        # Old write time, new creation time. Some systems cannot set the creation time.
        $born = Get-Item -LiteralPath (Join-Path $D 'born.txt')
        $born.CreationTimeUtc = [DateTime]::UtcNow.AddDays(1)
        $born.LastWriteTimeUtc = [DateTime]::UtcNow.AddDays(-400)
        $born.Refresh()
        $canBorn = $born.CreationTimeUtc -gt [DateTime]::UtcNow

        Ok 'months' ((Set-Age '2 months') -and $S.Age -ceq '2 months' -and $S.Minutes -eq 86400)
        Ok 'weeks, singular' ((Set-Age '1W') -and $S.Age -ceq '1 week' -and $S.Minutes -eq 10080)
        Ok 'leading zero' ((Set-Age '08d') -and $S.Minutes -eq 11520)
        foreach ($bad in '', '0d', '5', '-3d', '5y', '1d;ls', "1d`n", '12345d') { Ok "rejects age '$bad'" (-not (Set-Age $bad)) }

        Ok 'accepts Downloads' ((Test-CleanDir $D) -eq (Get-Item -LiteralPath $D).FullName)
        Ok 'accepts a sibling of home with a longer name' (-not (Rejected "$me-other"))
        foreach ($bad in '', $me, $T, [IO.Path]::GetPathRoot($T), "$me/.config", "$me/AppData", "$me/AppData/x",
            $env:ProgramData, "$env:ProgramData/x", "$D/link", "$me/nope", "$D/old.zip", "$D/..", 'variable:') {
            Ok "rejects folder '$bad'" (Rejected $bad)
        }

        Add-Dir Downloads $D $true
        Add-Dir Again $D $true
        Ok 'same folder is added once' ($S.Folders.Count -eq 1)
        $null = Set-Age '1d'; Invoke-Scan
        Ok 'everything just created is kept' ($S.Items.Count -eq 0)
        $S.Minutes = 0; Start-Sleep -Milliseconds 100; Invoke-Scan
        $stale = 'old.zip', 'report [1].txt', 'old dir', 'old [x]', 'linked', 'later.txt'
        foreach ($f in $stale) { Ok "stale: $f" (Listed $f) }
        $keep = 'new.zip', 'mixed', '.hidden', 'app.lnk', 'site.URL', 'link'
        if ($canBorn) { $keep += 'born.txt' } else { Write-Host 'skip  new creation time (cannot be set here)' }
        foreach ($f in $keep) { Ok "kept: $f" (-not (Listed $f)) }
        Ok 'control characters are replaced' ((Get-SafeName "a$([char]27)[31m`nb") -ceq 'a?[31m?b')
        Ok 'sizes' ((Format-Size 0) -eq '0B' -and (Format-Size 2048) -match '^2.0K$' -and (Format-Size 20MB) -eq '20M')

        Ahead 'later.txt' # used after the scan
        Invoke-Clean 'delete'
        foreach ($f in 'old.zip', 'report [1].txt', 'old dir', 'old [x]', 'linked') { Ok "deleted: $f" (-not (Exists $f)) }
        foreach ($f in $keep + 'later.txt' + 'mixed/old') { Ok "still there: $f" (Exists $f) }
        Ok 'link target untouched' (Test-Path -LiteralPath "$outside/keep")

        if (-not $win -and (id -u) -ne '0') {
            $null = New-Item -ItemType Directory -Path "$D/locked/no"
            chmod 000 "$D/locked/no"
            Ok 'unreadable inside means not stale' ($null -eq (Get-StaleSize "$D/locked"))
            chmod 700 "$D/locked/no"
        } else { Write-Host 'skip  unreadable folder (needs a non-root Linux user)' }
        if ($win) {
            $names = 'bin.txt', 'bin [dir]' | ForEach-Object { "$(Split-Path -Leaf $T) $_" }
            Put $names[0]
            $null = New-Item -ItemType Directory -Path (Join-Path $D $names[1])
            Put "$($names[1])/a"
            foreach ($n in $names) { Remove-StaleItem (Join-Path $D $n) 'trash' }
            $bin = @((New-Object -ComObject Shell.Application).Namespace(10).Items() | ForEach-Object { Split-Path -Leaf $_.Name })
            foreach ($n in $names) { Ok "in the Recycle Bin: $n" (-not (Exists $n) -and ($bin -contains $n -or $bin -contains [IO.Path]::GetFileNameWithoutExtension($n))) }
        } else { Write-Host 'skip  Recycle Bin (needs Windows)' }
        $Result.Ran = $true
    } catch {
        Write-Host "FAIL  $_ $($_.ScriptStackTrace)"
    } finally {
        $env:USERPROFILE, $env:ProgramData = $saved
        # Links first, so that cleanup never walks through one.
        foreach ($l in "$D/link", "$D/linked/inner") { if (Test-Path -LiteralPath $l) { (Get-Item -LiteralPath $l -Force).Delete() } }
        Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
    }
}

& (Join-Path $PSScriptRoot 'clean.ps1')
if (-not $Result.Ran -or $Result.Fails) { Write-Host "`n$($Result.Fails) failed."; exit 1 }
Write-Host "`nAll passed."
