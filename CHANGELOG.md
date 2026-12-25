# Changelog

The app has its own version numbers. Each version says which [GarlicTransfer](https://github.com/earthonion/GarlicTransfer) it keeps up with.

## 0.9.0

26 December 2026, based on GarlicTransfer 0.4.31

The first version under its own name. It installs next to the older app and starts empty.

### New

- Everything behind the screens is written for this app: the connection to GarlicSaves, the work queue, storage, and packing saves for the PS5.
- A save that goes wrong no longer holds up the others.
- If GarlicSaves refuses a large save as it is, the app sends it once more as a ZIP.
- When a connection breaks at the last moment, the save shows Send Again instead of being sent twice.
- Failed saves show the reason GarlicSaves gave, with a Try Again button next to them.
- Taking one save out of the queue no longer pauses the rest.
- Uploads to the PS5 use the PS5's newest list of games. A game that has no saves on the PS5 any more can get them back.
- Encrypted saves are kept once instead of twice, so they need less room.
- Folders in the Files app have the date in their name.

### Changed

- iPad only for now.
- Custom Theme has its four colours. Theme files and other fonts are gone.
- Deleting a save in the Files app also takes it out of the app, while the untouched copy from the PS5 stays.

## Before 0.9.0

Test versions with numbers from 0.4.23 to 0.4.32, based on GarlicTransfer with the same numbers.
