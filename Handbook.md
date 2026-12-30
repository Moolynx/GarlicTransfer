# Handbook

Everything there is to know about GarlicTransfer, in one place: what is planned, how it looks, which words it uses, how it works and how it is made. What changed in each version is in the [Changelog](CHANGELOG.md).

## Where It Stands

### Next Version

Collected so far. Nothing here is built yet. The first four keep up with GarlicTransfer 0.4.37.

- [ ] **Console settings stop an upload.** If the PS5 asks for console settings, the upload ends on both connections and nothing is answered. The window says to select only Saved Data and to start again. Until now, the app answers with blank values.
- [ ] **A page for Priority.** In Settings, GarlicSaves: the plan, the days left, the day it ends or renews, and whether it has cloud backups. **Get Priority** or **Renew Priority** opens the plans page of GarlicSaves. GarlicSaves gives the longer plans one name, so the days left come from the end date, never from the name.
- [ ] **New limits of the free queue.** Free accounts get a number of transfer keys in 12 hours. When they are used up, the app says so in the words of GarlicSaves and does not try again. The words about free saves per day go, and the free queue counts as full at 500.
- [ ] **A full free queue does not stop the PS5.** Transfer keys have an allowance of their own. Import from PS5 and Upload to PS5 without edits only stop when the free queue is closed.
- [ ] **Cloud space left.** In Settings, GarlicSaves: what is left of the 25 GB, how many percent are used, and a bar, such as **18.8 GB left** and **25% of 25 GB used**. From 80% on, the bar and the number turn orange, with a triangle. A full cloud says **No space left** and stays orange, because red is for deleting. GarlicSaves is not known to send this number, so the app counts the sizes of all backups in the account, also those it does not list.
- [ ] **Days and cloud space in PS5 Status.** The GarlicSaves line also shows the days left and how full the cloud is, such as **28 days left, cloud 25% used**. Tapping it opens Settings, GarlicSaves. Without Priority or cloud backups, that part is left out.
- [ ] **Sign Out.** At the bottom of Settings, GarlicSaves, it takes the place of Sign In Again. It asks first, says that the saves stay on the iPad, and waits until no job runs. To use another account, sign out first. Signed out, or when the sign-in is not valid any more, the page is empty apart from **Sign In**.
- [ ] **Your page at GarlicSaves is on the Account line.** An arrow beside the name shows that it opens the website. The line only says **Signed in**, and the separate card goes.
- [ ] **Appearance on one page.** Mode, Theme, App Icon, Text Size and the covers are all on it. Themes are a row of colours and app icons a row of small pictures, with the name of the picked one under the title. In a narrow window, the rows go below their titles. The separate pages for Themes, App Icon and Text Size go. A plus opens Custom Theme.
- [ ] **Themes and app icons are named by colour.** Gold, Blue, Red, Teal, Purple, Green, White and Neon. What is picked now stays picked.
- [ ] **White looks light.** The only light theme (now Onion) is shown in its own colours and switches the app to Light, as Neon does with Dark.
- [ ] **Words in Appearance.** Mode, not Light or Dark. Refresh Covers with **Refresh**, not New Pictures with Refresh Cover Art. The heading in the list is Display, not Look.
- [ ] **No build number.** It goes from the About page, the log, and the names, texts, tags and files of releases. Only the version is shown, such as **1.3.0**.
- [ ] **Professional wording everywhere.** All texts of the app are checked against How It Is Written and Professional Wording.
- [ ] **Cloud right after getting Priority.** The app asks again for cloud access as soon as the plan changes, not only once a day.
- [ ] **One name for the untouched copy.** The Export menu says "PS5 Original", and the bar for selected saves says "PS5 Originals". Everywhere else it is "Original from PS5".

### Later

- One app for iPad and Mac. It starts with a plan and drawings. Running the iPad app on the Mac is another way to get there.
- Keeping up with new versions of [GarlicTransfer](https://github.com/earthonion/GarlicTransfer).

### Only Tested with a Pretend PS5

These parts passed their tests on a simulated iPad with a pretend PS5 and a pretend GarlicSaves. They still have to prove themselves on real ones.

- Two games in one upload. Start with small games, and keep the copies on the iPad until both load.
- Signing saves of another account or region as part of the upload.
- Shared saves for a game without a save of one's own, or from another region.
- Cloud backups: how long iPadOS goes on sending, and whether a finished backup can be deleted.
- Whether the 25 GB of the cloud are for all backups together. GarlicTransfer describes it that way.
- The sizes of shared saves. Without an answer from GarlicSaves, no size is shown.
- Whether GarlicTransfer is listed only once under Data Transfer.

Not tested at all yet:

- **Who Is It For?** in the upload window, with several accounts.
- Uploading a save that says **Owner unknown**.
- Stopping between the two jobs of a region change.

## The Main Ideas

1. **One way for each thing.** The same job looks the same and has the same name everywhere.
2. **Say what happens, nothing more.** Plain words, no small talk, no technical terms outside the log.
3. **Nothing is lost by surprise.** Before something is replaced or deleted, the app says what goes and what stays.
4. **Few menus.** What is used every day is a button. The rest is in one menu, sorted by how often it is needed.
5. **Quiet by default.** The app does little by itself, to save battery, data and room.

## What Was Decided

**Uploads and Backups**

- They are always for a whole game, because the PS5 takes the saves of a game as a whole.
- An upload follows the ticks. Ticked saves go up with their edits, the others go along unchanged.
- Backups on the iPad are normal files, not ZIPs. They share their room with the saves, so only edited files take any. ZIP backups of old versions do not have to be supported.
- **Backup / Restore** is only in **Manage**.

**Cloud**

- Nothing is sent by itself. The app asks each time whether the original or the edits go to the cloud.
- A cloud backup comes back as a version of its own and replaces nothing.
- The files are the same as in GarlicTransfer for Mac and PC.
- While edits are encrypted for it, the window says that the app has to stay open until the upload starts. If iPadOS does not take over the upload, the app sends it itself and says to keep it open.

**Import from Community**

- It is under **Get Saves**. Games are found by their name.
- A shared save goes as a whole, without picking parts.
- **Prepare for My PS5** is the main button, **Import** the second.
- Without a copy of one's own save, a warning is enough. **Download My Save** is beside it.
- There is no voting on shared saves.

**Other Accounts and Regions**

- Saves are signed as part of **Upload to PS5**, not when they are imported.

**Priority**

- There is no advertising. Priority has its page in Settings, and one link where a free account cannot go on.
- The app shows no prices, because GarlicSaves changes them. They are on its plans page.

**The App Itself**

- PS5 saves only, no PS4.
- iPad only for now. No iPhone version and no translations.
- Credits are in the README and in [Work by Others](THIRD_PARTY_NOTICES.md), not in the code.

## Words

One name for each thing. If a word is not here, look for the closest one before making up a new one.

### How It Is Written

- **Professional, like the settings of the iPad.** Nothing playful, childish or chatty. The app, the PS5 and the saves are not people: they do not wait, know or do things "by themselves".
- Say what happens and what it means for the person. Leave out everything else.
- Short sentences and everyday words. No small talk, no jokes, no exclamation marks.
- Titles, buttons and questions have capitals, like a headline: **Who Is It For?**
- Sentences and status words only start with a capital: **Edited, 2 files**
- Speak to the reader: **your PS5**, **your saves**.
- A problem says what happened and what to do next.
- If something stays, say so: **Your original stays unchanged.**
- Counting is done properly: **1 save**, **2 saves**, never "save(s)".
- The app is called **GarlicTransfer**, without the name of a device.
- The device is named by the system, so the same text can say **this iPad** or **this Mac**.

### Professional Wording

| Say | Not |
|---|---|
| Automatically, Automatic renewal | By itself |
| No automatic renewal | Does not renew by itself |
| The account of these saves is unknown | Nobody knows whose saves these are |
| No shared saves for this game | Nobody has shared a save for this game yet |
| This save is too large | This save has grown too big |
| No longer exists | Is gone |

### Saves Coming and Going

**Import** is always towards the app. **Upload** is always towards the PS5.

| Say | Not |
|---|---|
| Import from PS5 | Get from PS5 |
| Import from Files, Import from Cloud | |
| Import from Community | Import from the Community |
| Imported from PS5 | Came back from your PS5 |
| Upload to PS5 | Send to PS5 |
| Uploaded to PS5 | Sent to your PS5, On its way |
| Back Up to Cloud | Upload to Cloud |
| Disconnect from PS5 | Finish |

### Jobs

| Say | For |
|---|---|
| Decrypt | Opening a save, so its files can be seen |
| Encrypt | Closing it again. It is signed for an account at the same time |
| Re-sign | Signing an encrypted save for another account, without opening it. Written with a hyphen |
| Change Region | Moving a save to the version of the game from another region |
| Backup / Restore | Keeping a whole game, and going back to it |
| Prepare for My PS5 | Getting a shared save ready and going on to the upload |
| Stop | Ending a job. The bar adds which one, such as Stop Decrypting |
| Hide | Closing the window while the job goes on |
| Export | Taking a file out of the app |

While it runs: **Decrypting**, **Encrypting**, **Re-signing**. For somebody: **Encrypting for Alex**, **Re-signing for Alex**.

### Steps

The four steps at GarlicSaves always have these names:

1. Uploading to GarlicSaves
2. Processing on GarlicSaves
3. Downloading from GarlicSaves
4. Checking the download

If the last one goes wrong: **The download could not be used**.

| Say | Not |
|---|---|
| Preparing | Getting it ready |
| Checking your saves | Having a look |
| Loading cover art | |

### How a Save Is Doing

| Word | Means |
|---|---|
| Encrypted | The way it came from the PS5 |
| Decrypted | It was opened and nothing in it has changed |
| Edited, 2 files | Files in it have changed |
| Not on your PS5 yet | It is new in the app |
| Ready to upload | It is encrypted again |
| Uploaded to PS5 | Done |

In the upload window: **Edited**, **Original**, **Unchanged**, **Uploaded before**, **Shared**.

### Where a Save Is From

| Word | Means |
|---|---|
| From Files | Imported from the Files app |
| From Cloud | From a cloud backup |
| From Community | Shared by somebody else |
| From another account | It belongs to another PSN account |
| Owner unknown | The file does not say whose it is |
| Original from PS5 | The untouched copy, without edits |
| Earlier Copies | Older versions of the same game |
| PS5 Backup | A save the PS5 made by itself |

### Accounts

- The question is always **Who Is It For?**
- The line that shows the account a save goes to is called **Account**.

### Deleting

- **Delete** is for saves, files and backups. **Clear** empties a list, such as **Clear Log**.
- **Is deleted permanently**, not "gone for good".
- Always say what stays: **Nothing on your PS5 is touched.**
- **Remove** takes a line off a list. The save itself stays.
- **Undo Changes** brings a file back. **Put Back** does the same for a deleted one.

### Finding the PS5

| Say | Not |
|---|---|
| Check My PS5 | Look at My PS5 |
| Search Again | Look Again |
| Search This Address | Look There |

### Sizes, Speed and Time

One line everywhere, always in this order:

```text
760 MB of 2.0 GB, 3.4 MB/s, about 6 minutes left
```

- Time left is rounded and starts with **about**.
- An amount that is not known is left out, not guessed.

## Look

The colours, corners and button heights are in the code in [`App/Rules.swift`](App/Rules.swift), and every page takes them from there.

### Colours

A colour always has a meaning. Nothing is coloured only to look nice.

| Colour | Means | Dark | Light |
|---|---|---|---|
| Gold | The main button, and what is picked, edited or shared | `#E6BE63` | `#8F6300` |
| Orange | Needs your attention, also in the log | `#FFB04D` | `#A34F00` |
| Red | Deletes or loses something, Stop, Disconnect from PS5, points below zero | `#FF6961` | `#C0281E` |
| Green | Done | `#5BD67A` | `#1D7A36` |

- Red buttons are `#B0453B` with white words.
- Gold is the accent of the standard theme, Golden Garlic. Another theme brings its own accent, which then takes the place of gold. Orange, red and green stay the same in every theme.
- Light pages use the darker colours, because small words in the bright ones are hard to read there.
- Words on a filled button are black or white, whichever is easier to read.
- Colour is never the only sign. A check mark, a triangle or a word says the same.

#### Themes

| Theme | Page | Cards | Accent |
|---|---|---|---|
| Golden Garlic (standard) | `#131417` | `#1B1D21` | `#E6BE63` |
| Garlic Classic | `#0B0F14` | `#161D27` | `#4A90D9` |
| Spicy Garlic | `#0A1117` | `#16242E` | `#AD5260` |
| Chill Onion | `#101316` | `#1B2328` | `#64D2E0` |
| Evil Onion | `#17101E` | `#281B34` | `#C28AFF` |
| Green Onion | `#101811` | `#18291D` | `#8ADE72` |
| Onion (light) | `#FAFAFA` | `#F0F3F7` | `#246CA8` |
| Neon Green | `#000000` | `#101410` | `#39FF14` |

### Sizes

| Corners | Size |
|---|---|
| Covers and small fields | 9 |
| Rows and answers | 14 |
| Cards and windows | 22 |
| Buttons | Always fully round |

| Button height | Size |
|---|---|
| Inside a row | 36 |
| Normal | 46 |
| Main button of a window | 50 |

Everything that can be tapped is at least about 44 high, even when it looks smaller.

### Buttons

- **Filled in gold:** the one step the window is about. There is only one.
- **Soft:** other steps, such as Hide.
- **Words only:** small steps, such as Later or Change.
- **Red:** see Colours.
- The main button is at the bottom right and takes the room that is left. Stop or Cancel is on its left.
- A button that cannot be used yet is grey, and a line nearby says why.

## Windows

| Window | Size |
|---|---|
| All windows | 580 × 600 |
| Pick Your Games, Backup / Restore, Upload to PS5 | 860 × 760 |

- The title is at the top left and the X at the top right.
- Closing a window never stops a job. The bar at the bottom brings it back.
- Notes that should be read first have an orange triangle and stand above the buttons.
- iPadOS 17 chooses the size of a window by itself. The sizes above need iPadOS 18 or newer.

### Questions

- Questions are always asked in the app's own window, never in one of the system.
- **One answer:** two buttons side by side, Cancel and what it does. The explanation is text above them. The button is red when something is deleted or lost, and gold otherwise.
- **Several answers:** one row for each, with a line below it that says what it does. Cancel is at the bottom.
- The button has the name of the action, such as Delete or Restore. It never says Yes.
- **Only to know:** a single OK.

### Long Jobs

- A job shows its steps in a window with a red **Stop** and **Hide**.
- Stop deletes only what is unfinished. The window says so.
- The bar at the bottom shows what runs, how far it is, and Stop with the name of the job.
- Every transfer has the same line in its window, in the bar and in Activity: size, speed and time left.

### Steps and Details

Every window that lists steps uses the same signs:

| Sign | Means |
|---|---|
| Green check mark | Done |
| Gold dot | Running now |
| Grey dot | Still to come |
| Orange triangle | Something went wrong |

- The running step is a dot, not a spinner. A small spinner is only for short checks.
- **Details** opens a list in plain words, with how long each step took.
- Technical lines are only in Copy Log, Share Log and the log page.

## Pages

### Lists

- The list of games only shows games. The saves and their files are on the page of the game.
- The page of a game has two panels: saves on the left, files on the right. In a narrow window, one comes after the other.
- **Dates open and close with a tap.** The newest is open, and several can be open at once. A closed date shows where it is from, how many saves it has and what is edited. A search opens every date with a match.
- **Long lists of the same kind are a tree.** Tapping one opens it and closes the other. One is picked, and one set of buttons is at the bottom, such as in Import from Cloud.
- Ticking a save ticks all its files. Selecting a closed date takes all its saves.
- Deleting is always the last line of a menu, in red and set apart.

### Activity and Log

- Activity hangs below the clock at the top and lists what is running, waiting and finished.
- The log is a full page in plain words, with the technical details below. Its titles sort it.

### Everybody Can Use It

- Every symbol button has a name for VoiceOver. Pictures that only decorate are skipped.
- A row is read as one sentence, not as five pieces.
- Whatever opens and closes says whether it is open or closed.
- The text size can be changed, and rows grow with it.
- Every page also works in half a screen.

## How It Works

### The Way of a Save

1. **Import from PS5.** The iPad connects to the PS5 on the same network. You pick games, and their saves are copied. Nothing on the PS5 is changed.
2. **Decrypt.** GarlicSaves opens the save. The untouched copy stays in the app.
3. **Edit.** The files can be changed in the app or in the Files app.
4. **Upload to PS5.** Edited saves are encrypted first. Then the PS5 takes them over through Data Transfer.

The PS5 always takes the saves of a game as a whole. This is why uploads and backups are for a whole game too. Saves you did not tick go along unchanged.

### Signing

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

### Backups

- **On the iPad:** a backup covers all saves of a game. Only edited files take extra room, because the untouched copies are kept anyway. The app keeps the last 10 of each game, as normal files in the Files app.
- **In the cloud:** a copy of a whole game on GarlicSaves. It comes back as a version of its own and replaces nothing. GarlicTransfer for Mac and PC reads the same backups.
- Nothing is backed up to the cloud by itself, and the app asks before it uses mobile data.

### Battery, Data and Room

- In Low Power Mode, the app does not search for the PS5 by itself.
- Covers are asked for once and then stay on the iPad. A missing one is tried again after an hour, then once a day.
- Temporary files are deleted after each job, when the app goes to the background and when it starts.
- The free space is checked before a download.
- Cloud backups go on while the iPad is locked, because iPadOS does the sending.

### Privacy

- Keys and sign-ins are only in the Keychain of the iPad.
- Keys, passwords, names, accounts and addresses are taken out before a line goes into the log.
- **Privacy Mode** hides names and accounts on the screen.
- The tests only use made-up saves, names and accounts. Real ones never belong in this project.

### Limits

| What | Limit |
|---|---|
| One upload to the PS5 | 4 GB |
| One save at GarlicSaves | 11 GB |
| One cloud backup | 25 GB |
| One shared save | 2,000 files and 2 GB |
| Backups on the iPad | The last 10 of each game |

- The PS5 needs about 30 seconds to find the app and about 15 to list its saves. That is its own delay.
- GarlicSaves tells apps about shared saves for one game at a time. The app remembers the answers for a day.

## Making It

### The Folders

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

### From an Idea to a Version

1. Ideas are collected in the list under **Next Version**.
2. What changes on the screen is drawn first. Every version gets a new canvas.
3. When the list is agreed, it is built in one go.
4. Only what a change touches is tested, with one short test for each part.
5. The version is released, and the list starts empty again.

### Making a Release

1. Raise `MARKETING_VERSION` in `project.yml`. A version is only released once, so the version alone says which one it is. iPadOS and Feather still need a build number inside the app. It is 605 plus the number of the **App** run, and it is never shown.
2. Add the version to the [Changelog](CHANGELOG.md), with the GarlicTransfer version it is based on.
3. Run **App** under Actions. It runs the tests and makes the IPA.
4. Run **Publish** with the number of that run. It makes the release and updates the source for Feather. Releases are only made this way.
5. Open the source and check the version and the size.

### Good to Know

- This project only gets finished versions. Trying things out and tap tests belong in [GarlicTransfer Tests](https://github.com/Moolynx/GarlicTransfer-Tests), where the tools are explained.
- `rules_check.py` there finds colours, corners, buttons, questions and words that do not keep to this handbook. Run it in the folder of the app.
- The simulators on GitHub are slow. A tap test that runs out of time there is not a bug yet, so run it again.
- Texts take the name of the device from `Here.device`. The tests of GarlicCore run on a Mac, so they must not expect the word iPad.
- The app has its own version numbers.
- Learn from other apps, but build it in its own way.
- Nothing in the app is made for one single game.

## Keeping This File

- Every new idea, rule, word or decision goes in here, and what is no longer true comes out.
- When a version is released, its list moves to the Changelog.
- This page is public. No names, accounts, IDs, addresses or real saves.
