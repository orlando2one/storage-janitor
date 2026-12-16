# Storage Janitor

A PowerShell script that finds old junk on a Windows PC (temp files, crash dumps, old Recycle Bin items,
old rendered clips) and shows how much space it would free. Nothing is deleted unless you pass `-Apply`.

It never touches Documents, Desktop, Pictures, Videos or Music, and it protects Obsidian vaults, Claude
folders and any project folder with `.git`, `.claude` or `CLAUDE.md`. Optional: it writes a summary into
`Projects\PC Storage.md` in your first Obsidian vault.

## Run it

```
.\storage-janitor.ps1            # dry run: lists what would go
.\storage-janitor.ps1 -Apply     # actually cleans
Get-Help .\storage-janitor.ps1 -Full
```

If scripts are blocked: `powershell -ExecutionPolicy Bypass -File .\storage-janitor.ps1`.
