---
title: Make room
summary: Why a drive with free space won't shrink, and the one-click fix.
group: During the install
order: 3
---
Drag the size into the striped part of the bar and click **Make room**. hop clears what's in the way, sets the space aside for Linux, and puts your settings back.

## Why it happens

Windows can only shrink a drive down to the last file it can't move. If that file sits near the end, a drive with hundreds of GB free can still give up very little. Deleting files won't help.

The usual culprits are hibernation, the paging file (Windows' spare memory on disk) and restore points.

On hop's bar, that stuck space is **striped**. The bar says **the striped part needs Make room**.

**Got another drive with room?** hop suggests it, and that's quicker.

## What Make room does

On C:, one click:

1. Turns off hibernation and the paging file, for now.
2. Restarts the PC. Save your work first.
3. hop opens again by itself (or asks you to open it), and moves files out of the way. You can use your PC meanwhile.
4. Sets the space aside for Linux, by shrinking the drive straight away. Nothing can take it back now.
5. Turns hibernation and the paging file back on.

Your files aren't touched. The button says **Make room and restart** when a restart is needed.

On another drive there's usually less to do: hop moves files without restarting, which can take 15 minutes or more.

## After Make room

The note says how much hop set aside. Click **Install** to use it.

Changed your mind? Click **Give the free … GB back to Windows** at the bottom left, and the drive gets it back.

## Your settings come back

hop sets a safety net before it changes anything. If you close hop or never come back to it, Windows turns those settings back on by itself, about 20 minutes after it starts.

## Restore points

If restore points are what's in the way, hop shows **Delete restore points**. It asks first, because deleting them can't be undone. Windows makes new ones later.

## If it still falls short

hop says what's in the way. Then:

- **Move files again**, if Windows stopped part way. It may free more.
- **hop's shrink tool**, if Windows' own way can't do any better. See [hop's shrink tool](guides/shrink-tool/).
- **Choose another drive**, or a smaller size.

On a slow disk, Windows can stop moving files without freeing anything. After two such runs in a row, hop offers its shrink tool instead.

If an app's file is in the way, hop names it. Close that app or move the file to another drive, then click **Make room** again.

## If Windows doesn't restart

Something stopped it. After a minute, hop says so. Click **Restart now**, or **Back** to put the settings back.
