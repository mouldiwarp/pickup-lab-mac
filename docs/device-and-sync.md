# Device and sync

## How syncing works

1. Pickup Lab asks the analyser for its file list (`GET /serverFiles`). The list gives each file's name and exact size.
2. A file is **skipped without downloading** if the library already has a file with the same name and size.
3. Anything else is downloaded (`GET /<name>.txt`), one file at a time, and its SHA-256 hash is checked:
   - **Known hash:** already in the library, nothing changes.
   - **New file:** saved untouched to `raw/`, parsed, and added to the library.
   - **Same name, different contents** (a re-measurement): saved as a **new version** linked to the old one. Nothing is overwritten.
4. The result is written to the Sync Log, and a notification lists any new captures.

Syncs run when the app opens, every 10 minutes while it's open (configurable), and when you press **Sync now**. Checks that find nothing new, or find the analyser switched off, are shown in the sidebar but not added to the Sync Log.

### The status panel

The panel at the bottom of the sidebar shows:

- the analyser's address, with a green dot when the last check reached it
- the result of the last check (for example "0 new, 24 unchanged")
- when it last checked and when it will check next
- the number of captures in your library

The capture count can be higher than the number of files on the analyser. Your library keeps captures whose files you've since deleted from the device, including hidden and archived ones.

## What Pickup Lab sends to the analyser

The analyser's web interface has pages for firmware upgrades, resets and clock changes. Pickup Lab never calls them. Its device client only allows three requests, and refuses everything else in code:

| Request | Used for |
| --- | --- |
| `GET /serverFiles` | Reading the file list |
| `GET /<name>.txt` | Downloading one capture |
| `POST /delete` with one file name | Deleting a file, only from the Device Files page, after you confirm |

The analyser's login page is only checked inside the browser, so Pickup Lab sends no username or password.

Some capture names contain `#` (for example `GIBSON_BURST2_#1.txt`). The analyser only serves these when `#` is sent as-is, which standard URL libraries won't do. Pickup Lab therefore speaks plain HTTP/1.0 over a socket.

## Deleting files from the analyser

The analyser has limited storage. Once captures are safely copied, you can delete them from the **Device Files** page.

1. Open **Device Files**. Each file shows its size, its **Local backup** status and the pickup record it belongs to.
2. Select the files to delete and press **Delete from device…**.
3. The confirmation lists exactly which files will be deleted. Choose what happens to the matching library records:
   - **Hide in library** (default)
   - **Archive in library**
   - **Leave in library**
4. Confirm.

Safety checks:

- A file is only deleted if its local raw backup matches what was downloaded, **byte for byte** (SHA-256). Files without a verified backup are skipped and listed as such.
- After deleting, the app reads the file list again to confirm the files have gone.
- Every deletion is recorded in the Sync Log.
- Nothing is removed from your Mac: the raw backup, the capture and your notes all stay.

The other buttons on the page, **Hide records** and **Archive records**, only change your library. They don't touch the analyser.
