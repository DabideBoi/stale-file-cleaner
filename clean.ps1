# Stale File Cleaner: finds old files in your personal folders and clears them.
# Run: irm https://raw.githubusercontent.com/DabideBoi/stale-file-cleaner/main/clean.ps1 | iex
# Everything is in one block, so nothing leaks into your session and a half download runs nothing.
& {
    $S = @{ Folders = New-Object System.Collections.ArrayList; Items = @(); Total = 0; Age = '30 days'; Minutes = 30 * 1440 }
    $LINE = '      ______________________________________________________________'

    function Get-ProfileDir { if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME } }

    # True when $path is $root or inside it. The trailing separator keeps "ann" apart from "anna".
    function Test-Under($path, $root) {
        $sep = [IO.Path]::DirectorySeparatorChar
        ($path.TrimEnd($sep) + $sep).StartsWith($root.TrimEnd($sep) + $sep, [StringComparison]::OrdinalIgnoreCase)
    }

    function Test-Link($item) { $item.LinkType -eq 'SymbolicLink' -or $item.LinkType -eq 'Junction' }

    # Returns the real path of a folder we may clean, or throws why not.
    function Test-CleanDir($path) {
        $item = $null
        if ($path) { $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
        if (-not $item) { throw 'That folder does not exist.' }
        if ($item.PSProvider.Name -ne 'FileSystem') { throw 'That is not a folder on disk.' }
        if ($item -isnot [IO.DirectoryInfo]) { throw 'That folder does not exist.' }
        if (-not $item.Parent) { throw 'A whole drive is not allowed. Pick a folder inside it.' }
        $full = [IO.Path]::GetFullPath($item.FullName).TrimEnd([IO.Path]::DirectorySeparatorChar)
        # A short 8.3 name would slip past the comparisons below.
        if ($full -match '~\d') { throw 'Use the full folder name, not the short one with "~".' }
        $me = [IO.Path]::GetFullPath((Get-ProfileDir))
        if (Test-Under $me $full) { throw 'That is or contains your whole home folder. Pick a folder inside it.' }
        foreach ($root in $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:ProgramData, [IO.Path]::Combine($me, 'AppData')) {
            if ($root -and (Test-Under $full $root)) { throw 'Windows and app folders are not allowed.' }
        }
        for ($d = $item; $d.Parent; $d = $d.Parent) {
            if ($d.Name.StartsWith('.') -or ($d.Attributes -band [IO.FileAttributes]::Hidden)) {
                throw 'Hidden folders hold app settings, so they are not allowed.'
            }
            # A link could point anywhere, including the folders refused above.
            if (Test-Link $d) { throw 'That folder is, or is inside, a link. Pick the real folder.' }
        }
        $full
    }

    function Add-Dir($name, $path, $picked) {
        $full = Test-CleanDir $path
        foreach ($f in $S.Folders) { if ($f.Path -eq $full) { return } }
        $null = $S.Folders.Add([pscustomobject]@{ Name = $name; Path = $full; Picked = $picked })
    }

    # "10d", "2 weeks", "3m" -> sets Age and Minutes
    function Set-Age($text) {
        if ($text -notmatch '^ *([0-9]{1,4}) *(d|days?|w|weeks?|m|months?) *\z') { return $false }
        $n = [int]$Matches[1]
        if ($n -le 0) { return $false }
        switch ($Matches[2].Substring(0, 1)) {
            'd' { $days = $n; $unit = 'day' }
            'w' { $days = $n * 7; $unit = 'week' }
            'm' { $days = $n * 30; $unit = 'month' }
        }
        if ($n -ne 1) { $unit += 's' }
        $S.Age = "$n $unit"
        $S.Minutes = $days * 1440
        $true
    }

    # Size in bytes if nothing in it was changed, added or opened within the limit, else $null.
    # CreationTime protects new downloads that carry an old date. If part of it is unreadable, keep it.
    function Get-StaleSize($path) {
        $cut = [DateTime]::UtcNow.AddMinutes(-$S.Minutes)
        $size = [long]0
        try {
            $todo = New-Object System.Collections.Stack
            $todo.Push((Get-Item -LiteralPath $path -Force -ErrorAction Stop))
            while ($todo.Count) {
                $x = $todo.Pop()
                if ($x.CreationTimeUtc -gt $cut -or $x.LastWriteTimeUtc -gt $cut) { return $null }
                if ($x -is [IO.DirectoryInfo]) {
                    if (-not (Test-Link $x)) { foreach ($c in $x.GetFileSystemInfos()) { $todo.Push($c) } }
                } else {
                    if ($x.LastAccessTimeUtc -gt $cut) { return $null }
                    $size += $x.Length
                }
            }
        } catch { return $null }
        $size
    }

    function Get-StaleList {
        $skip = [IO.FileAttributes]'Hidden, System'
        foreach ($f in $S.Folders) {
            if (-not $f.Picked) { continue }
            foreach ($item in Get-ChildItem -LiteralPath $f.Path -Force -ErrorAction SilentlyContinue) {
                if ($item.Attributes -band $skip) { continue }
                if ($item.Name -like '*.lnk' -or $item.Name -like '*.url') { continue } # shortcuts are old but in use
                if (Test-Link $item) { continue }
                $size = Get-StaleSize $item.FullName
                if ($null -eq $size) { continue }
                [pscustomobject]@{ Path = $item.FullName; Size = $size; IsDir = $item -is [IO.DirectoryInfo] }
            }
        }
    }

    function Invoke-Scan {
        $S.Items = @(Get-StaleList | Sort-Object Size)
        $S.Total = [long]0
        foreach ($i in $S.Items) { $S.Total += $i.Size }
    }

    function Remove-StaleItem($path, $mode) {
        $isDir = (Get-Item -LiteralPath $path -Force -ErrorAction Stop) -is [IO.DirectoryInfo]
        if ($mode -eq 'delete') {
            if (-not $isDir) { [IO.File]::Delete($path); return }
            # Remove links first (only the link, not its target): .NET fails on a folder with a junction inside.
            $todo = New-Object System.Collections.Stack
            $todo.Push((Get-Item -LiteralPath $path -Force -ErrorAction Stop))
            while ($todo.Count) {
                foreach ($c in $todo.Pop().GetFileSystemInfos()) {
                    if (Test-Link $c) { $c.Delete() } elseif ($c -is [IO.DirectoryInfo]) { $todo.Push($c) }
                }
            }
            [IO.Directory]::Delete($path, $true)
            return
        }
        # Network drives have no Recycle Bin, so Windows would delete for good.
        if ($path.StartsWith('\\') -or ([IO.DriveInfo][IO.Path]::GetPathRoot($path)).DriveType -eq 'Network') {
            throw 'Network drives have no Recycle Bin.'
        }
        Add-Type -AssemblyName Microsoft.VisualBasic
        # AllDialogs, because OnlyErrorDialogs silently deletes for good what does not fit in the bin.
        if ($isDir) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($path, 'AllDialogs', 'SendToRecycleBin') }
        else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, 'AllDialogs', 'SendToRecycleBin') }
    }

    function Format-Size($bytes) {
        $n = [double]$bytes
        $u = 0
        while ($n -ge 1024 -and $u -lt 4) { $n /= 1024; $u++ }
        $fmt = if ($u -and $n -lt 10) { '{0:0.0}{1}' } else { '{0:0}{1}' }
        $fmt -f $n, ('B', 'K', 'M', 'G', 'T')[$u]
    }
    function Get-SafeName($text) { $text -replace '[\p{Cc}\p{Cf}]', '?' } # no terminal codes from file names
    function Get-ShortName($path) {
        $me = Get-ProfileDir
        if (Test-Under $path $me) { $path = '~' + $path.Substring($me.TrimEnd('\', '/').Length) }
        Get-SafeName $path
    }

    function Read-MenuKey { ([string][Console]::ReadKey($true).KeyChar).ToLower() }
    function Wait-Key { Write-Host -NoNewline "`n      Press any key to go back... "; $null = Read-MenuKey }
    function Show-Header($text) {
        Clear-Host
        Write-Host "`n$LINE`n"
        Write-Host -NoNewline -ForegroundColor Cyan '            STALE FILE CLEANER'
        Write-Host -ForegroundColor DarkGray "  $text"
        Write-Host "$LINE`n"
    }

    function Show-Menu {
        Show-Header 'Nothing is removed until you confirm'
        Write-Host "         Folders to clean (press a number to switch on or off):`n"
        for ($i = 0; $i -lt $S.Folders.Count; $i++) {
            $f = $S.Folders[$i]
            Write-Host -NoNewline "         [$($i + 1)] "
            if ($f.Picked) { Write-Host -NoNewline -ForegroundColor Green '[x]' } else { Write-Host -NoNewline '[ ]' }
            Write-Host -NoNewline (' {0,-12} ' -f (Get-SafeName $f.Name))
            Write-Host -ForegroundColor DarkGray (Get-ShortName $f.Path)
        }
        Write-Host "`n         [A] Add another folder`n$LINE`n"
        Write-Host -NoNewline '         [T] Stale after: '
        Write-Host -ForegroundColor Yellow $S.Age
        Write-Host '         [S] Scan and show what is stale'
        Write-Host "`n         [0] Exit`n$LINE`n"
        Write-Host -NoNewline '      Choose an option: '
    }

    function Read-Age {
        Show-Header 'How old is stale?'
        Write-Host "         Files not opened, changed or added in this time are stale.`n"
        Write-Host '         [1] 1 week      [2] 2 weeks     [3] 1 month'
        Write-Host "         [4] 3 months    [5] 6 months    [6] Type my own`n"
        Write-Host -NoNewline "         [0] Back`n$LINE`n`n      Choose an option: "
        switch (Read-MenuKey) {
            '1' { $null = Set-Age '1w' }
            '2' { $null = Set-Age '2w' }
            '3' { $null = Set-Age '1m' }
            '4' { $null = Set-Age '3m' }
            '5' { $null = Set-Age '6m' }
            '6' {
                Write-Host "`n"
                $a = Read-Host '      Number then d, w or m (10d = 10 days, 3w = 3 weeks, 2m = 2 months)'
                if (-not (Set-Age $a)) {
                    Write-Host -ForegroundColor Red "`n      Not understood, so it stays at $($S.Age)."
                    Wait-Key
                }
            }
        }
    }

    function Read-Folder {
        Show-Header 'Add a folder'
        if ($S.Folders.Count -ge 9) { Write-Host '      The list is full (9 folders).'; Wait-Key; return }
        $p = ([string](Read-Host '      Folder path (empty = back)')).Trim().Trim('"') # "Copy as path" adds quotes
        if (-not $p) { return }
        if ($p -match '^~($|[\\/])') { $p = (Get-ProfileDir) + $p.Substring(1) }
        try { Add-Dir (Split-Path -Leaf $p) $p $true }
        catch { Write-Host -ForegroundColor Red "`n      $($_.Exception.Message)"; Wait-Key }
    }

    function Invoke-Clean($mode) {
        $ok = 0; $bytes = [long]0; $failed = 0; $kept = 0
        Write-Host "`n"
        foreach ($i in $S.Items) {
            if (-not (Test-Path -LiteralPath $i.Path)) { continue }
            if ($null -eq (Get-StaleSize $i.Path)) { $kept++; continue } # used since the scan
            try {
                Remove-StaleItem $i.Path $mode
                $ok++; $bytes += $i.Size
            } catch {
                $failed++
                Write-Host -NoNewline -ForegroundColor Red '      Failed: '
                Write-Host (Get-ShortName $i.Path)
                Write-Host -ForegroundColor DarkGray "        $(Get-SafeName $_.Exception.Message)"
            }
        }
        if ($mode -eq 'trash') {
            Write-Host -NoNewline -ForegroundColor Green "      $ok moved to Recycle Bin ($(Format-Size $bytes))."
            Write-Host ' Empty the Recycle Bin to free the space.'
        } else {
            Write-Host -ForegroundColor Green "      $ok deleted, $(Format-Size $bytes) freed."
        }
        if ($kept) { Write-Host "      $kept kept because they were used since the scan." }
        if ($failed) { Write-Host -ForegroundColor Red "      $failed could not be removed." }
        Wait-Key
    }

    function Show-Review {
        if (-not @($S.Folders | Where-Object { $_.Picked }).Count) {
            Write-Host -ForegroundColor Yellow "`n`n      Switch on at least one folder first."
            Wait-Key; return
        }
        Show-Header 'Scanning...'
        Invoke-Scan
        Show-Header "Not used in the last $($S.Age)"
        if (-not $S.Items.Count) { Write-Host -ForegroundColor Green '      Nothing stale. All clean.'; Wait-Key; return }
        foreach ($i in $S.Items) { # biggest last, next to the prompt
            $slash = if ($i.IsDir) { [IO.Path]::DirectorySeparatorChar } else { '' }
            Write-Host ('      {0,7}  {1}{2}' -f (Format-Size $i.Size), (Get-ShortName $i.Path), $slash)
        }
        Write-Host "$LINE`n`n      Stale items: $($S.Items.Count), $(Format-Size $S.Total)`n"
        Write-Host '         [T] Move all to Recycle Bin'
        Write-Host -NoNewline '         [D] '
        Write-Host -ForegroundColor Red 'Delete all forever'
        Write-Host -NoNewline "         [0] Back, remove nothing`n`n      Choose an option: "
        while ($true) {
            switch (Read-MenuKey) {
                't' { Invoke-Clean 'trash'; return }
                'd' {
                    Write-Host "`n"
                    $word = Read-Host '      This cannot be undone. Type DELETE to continue'
                    if ($word -ceq 'DELETE') { Invoke-Clean 'delete' }
                    return
                }
                '0' { return }
            }
        }
    }

    function Start-Cleaner {
        $me = Get-ProfileDir
        if (-not $me -or -not (Test-Path -LiteralPath $me -PathType Container)) { Write-Host 'Your home folder was not found.'; return }
        try { $null = [Console]::KeyAvailable } # ISE and redirected input cannot read keys
        catch { Write-Host 'Run this in a terminal.'; return }

        $downloads = $null
        try {
            $key = Get-Item -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop
            $downloads = $key.GetValue('{374DE290-123F-4565-9164-39C4925E467B}')
        } catch { $downloads = $null }
        if ($downloads) { $downloads = [Environment]::ExpandEnvironmentVariables($downloads) }
        else { $downloads = [IO.Path]::Combine($HOME, 'Downloads') }

        $defaults = @(
            @('Downloads', $downloads, $true),
            @('Desktop', [Environment]::GetFolderPath('Desktop'), $true),
            @('Documents', [Environment]::GetFolderPath('MyDocuments'), $false),
            @('Pictures', [Environment]::GetFolderPath('MyPictures'), $false),
            @('Videos', [Environment]::GetFolderPath('MyVideos'), $false),
            @('Music', [Environment]::GetFolderPath('MyMusic'), $false))
        foreach ($d in $defaults) {
            try { Add-Dir $d[0] $d[1] $d[2] } catch { Write-Verbose "$($d[0]): $_" }
        }

        while ($true) {
            Show-Menu
            $k = Read-MenuKey
            if ($k -match '^[1-9]\z') {
                if ([int]$k -le $S.Folders.Count) { $f = $S.Folders[[int]$k - 1]; $f.Picked = -not $f.Picked }
            }
            elseif ($k -eq 'a') { Read-Folder }
            elseif ($k -eq 't') { Read-Age }
            elseif ($k -eq 's') { Show-Review }
            elseif ($k -eq '0' -or $k -eq 'q') { Write-Host "`n"; return }
        }
    }

    # test.ps1 sets this to a script block, which then runs here, next to the functions.
    if (Test-Path variable:StaleCleanerTest) { . $StaleCleanerTest } else { Start-Cleaner }
}
