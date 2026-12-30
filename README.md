# Stale File Cleaner

Clears old files from your personal folders (Downloads, Desktop and any others you pick) with a simple keyboard menu. Nothing to install.

## Run it

**Linux** (terminal):

```bash
curl -fsSL https://raw.githubusercontent.com/DabideBoi/stale-file-cleaner/main/clean.sh | bash
```

**Windows** (PowerShell):

```powershell
irm https://raw.githubusercontent.com/DabideBoi/stale-file-cleaner/main/clean.ps1 | iex
```

## Use it

1. Press a number to switch a folder on or off. Press `A` to add another folder.
2. Press `T` to choose the age: days, weeks or months (1 month = 30 days).
3. Press `S` to scan. You see every stale item and its size before anything is removed.
4. Press `T` to move them all to the Trash or Recycle Bin, `D` to delete them forever, or `0` to go back.

## What counts as stale

- A file is stale when it was not opened, changed or added within the time you chose.
- A folder inside Downloads, Desktop and so on is treated as one item. It is stale only when everything in it is stale, so it is never left half empty.

## What it never touches

- Your home folder as a whole, hidden folders and system folders.
- Hidden files and app shortcuts at the top of a folder.
- Anything it cannot fully read.

On Windows, if something is too big for the Recycle Bin, Windows asks before deleting it for good.

If a folder syncs to the cloud (OneDrive, Dropbox), removing files here removes them there too.

## Test it

`./test.sh` on Linux, `powershell -ExecutionPolicy Bypass -File test.ps1` on Windows. Both work only in a temporary folder. The Windows test leaves two tiny items in the Recycle Bin.
