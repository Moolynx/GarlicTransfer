# How It Works

A short tour for anybody who wants to read or change the code.

## The Way of a Save

1. **Import from PS5.** The iPad connects to the PS5 on the same network. You pick games, and their saves are copied. Nothing on the PS5 is changed.
2. **Decrypt.** GarlicSaves opens the save. The untouched copy stays in the app.
3. **Edit.** The files can be changed in the app or in the Files app.
4. **Upload to PS5.** Edited saves are encrypted first. Then the PS5 takes them over through Data Transfer.

The PS5 always takes the saves of a game as a whole. This is why uploads and backups are for a whole game too. Saves you did not tick go along unchanged.

## Signing

Every save belongs to one PSN account, and the PS5 only takes saves of the person who is signed in. **Upload to PS5** therefore signs what belongs to another account:

| The save | What happens | Jobs |
|---|---|---|
| Is yours, no edits | Nothing | 0 |
| Is yours, with edits | Encrypted | 1 |
| Another account, no edits | Re-signed | 1 |
| Another account, with edits | Encrypted for you, which also signs it | 1 |
| Another region, no edits | Decrypted, then encrypted for your version of the game | 2 |
| Another region, with edits | Encrypted for your version of the game | 1 |

The copies made for this are deleted after the upload. Your own copies stay unchanged.

## Backups

- **On the iPad:** a backup covers all saves of a game. Only edited files take extra room, because the untouched copies are kept anyway. The app keeps the last 10 of each game, as normal files in the Files app.
- **In the cloud:** a copy of a whole game on GarlicSaves. It comes back as a version of its own and replaces nothing. GarlicTransfer for Mac and PC reads the same backups.
- Nothing is backed up to the cloud by itself, and the app asks before it uses mobile data.

## Battery, Data and Room

- In Low Power Mode, the app does not search for the PS5 by itself.
- Covers are asked for once and then stay on the iPad. A missing one is tried again after an hour, then once a day.
- Temporary files are deleted after each job, when the app goes to the background and when it starts.
- The free space is checked before a download.
- Cloud backups go on while the iPad is locked, because iPadOS does the sending.

## Privacy

- Keys and sign-ins are only in the Keychain of the iPad.
- Keys, passwords, names, accounts and addresses are taken out before a line goes into the log.
- **Privacy Mode** hides names and accounts on the screen.
- The tests only use made-up saves, names and accounts. Real ones never belong in this project.

## The Folders

| Folder | What is in it |
|---|---|
| `App` | The pages and windows, in SwiftUI |
| `App/Model` | What the app knows and does |
| `App/Rules.swift` | Colours, corners and button heights |
| `Sources/GarlicCore` | Everything without a screen. It can be tested without an iPad |
| `Sources/GarlicCore/PS5Link` | The connection to the PS5 |
| `Sources/GarlicCore/Service` | The connection to GarlicSaves |
| `Sources/GarlicCore/Files` | Saves, backups and archives |
| `Sources/GarlicCore/Work` | Jobs, their steps and their words |
| `Tests` | Tests of GarlicCore, with a pretend PS5 |
| `Scripts` | The lists of games, and making the IPA |

## Working on It

- Learn from other apps, but build it in its own way.
- This project only gets finished versions. Trying things out and tap tests belong in [GarlicTransfer Tests](https://github.com/Moolynx/GarlicTransfer-Tests).
- Test what a change touches.
- New pages follow the [Design Rules](Design%20Rules.md) and the [Word List](Word%20List.md).
- Nothing in the app is made for one single game.

## Making a Release

1. Raise `MARKETING_VERSION` in `project.yml`. The build number counts up by itself.
2. Add the version to the [Changelog](../CHANGELOG.md), with the GarlicTransfer version it is based on.
3. Run **App** under Actions. It runs the tests and makes the IPA.
4. Run **Publish** with the number of that run. It makes the release and updates the source for Feather.
5. Open the source and check the version and the size.
